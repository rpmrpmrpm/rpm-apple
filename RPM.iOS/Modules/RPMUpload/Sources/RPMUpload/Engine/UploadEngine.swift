import Foundation
import RPMKit
import RPMMedia

/// Whether the phone can reach the network, and when that changes. `NetworkReach` is the real one.
public protocol NetworkState: Sendable {
    var now: Reach { get }
    var changes: AsyncStream<Reach> { get }
}

extension NetworkReach: NetworkState {}

/// The store has no room for the track. The run stops; `needed` is the size of the track that met it.
struct StorageFull: Error {
    let needed: Int64
}

/// Uploads one account's queue from this phone into rpm cloud, track by track, as the web importer
/// does. It reaches the server only through `cloud`, which holds that account's token, and keeps the
/// queue in `store`.
public actor UploadEngine {
    let account: String
    let cloud: any UploadCloud
    let media: any UploadMedia
    let reader: any TrackReader
    let transfers: any Transfers
    let network: any NetworkState
    let store: UploadStore
    /// Where each track's working files go while it is in progress.
    let work: URL
    /// Added to a playlist's name when the name is taken.
    let playlistLabel: String
    let now: @Sendable () -> Date
    let sleep: @Sendable (Duration) async throws -> Void
    let mint: @Sendable () -> String

    var queue: UploadQueue {
        didSet {
            tally = .of(queue)
            publish()
        }
    }
    var tally: UploadSnapshot.Tally
    /// What the account holds: the listing at the start of the run, and every track the run completes.
    var holdings = Holdings(tracks: [])
    /// Nil when it could not be read; the server then refuses a track that does not fit.
    var quota: CloudQuota? { didSet { publish() } }
    /// The covers sent in this run, by key.
    var coversDone: Set<String> = []
    /// Fingerprint reports waiting to be sent.
    var reports: [FingerprintReport] = []
    /// The canonical size of the track in progress, for a full store the server reports.
    var sizeInProgress: Int64?

    /// What the person, the system and the app have asked for. The run reads it at every checkpoint.
    var wanted: Wanted { didSet { publish() } }
    /// Whether a new track may start: the app is in the foreground, or a continued task runs.
    var permit = false
    var runTask: Task<Void, Never>?
    /// When the holdings were last read from the account's listing. See ``readHoldings()``.
    var listedAt: Date?
    /// The PUTs in flight, by an id of their own: the track's file and a tail's file can send at the
    /// same time.
    var puts: [UUID: Put] = [:]
    /// The next track, read and copied while the current one sends. See ``startAhead(after:)``.
    var ahead: Ahead?
    /// The tails that run or wait, in the order they run. See ``handOff(_:)``.
    var tails: [TailJob] = [] {
        didSet { if tails.isEmpty != oldValue.isEmpty { publish() } }
    }
    /// Sends the full batches of fingerprint reports while the tracks go on. See ``sendFullReports()``.
    var reportSending: Task<Void, Never>?
    var wakers: [UUID: CheckedContinuation<Void, Never>] = [:]
    var phase: UploadSnapshot.Phase { didSet { publish() } }
    var current: UploadSnapshot.Current? { didSet { publish() } }
    /// The size of the audio PUT in flight, nil while none is.
    var blobSize: Int64?
    /// The audio sent in this run by PUTs that finished, and the part of the one in flight.
    var sentDone: Int64 = 0
    var inFlight: Int64 = 0 { didSet { publish() } }
    var startedBefore = false
    let feed: SnapshotFeed

    public init(account: String, cloud: any UploadCloud, media: any UploadMedia, reader: any TrackReader,
                transfers: any Transfers, network: any NetworkState, store: UploadStore, work: URL,
                playlistLabel: String, now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                mint: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }) {
        self.account = account
        self.cloud = cloud
        self.media = media
        self.reader = reader
        self.transfers = transfers
        self.network = network
        self.store = store
        self.work = work
        self.playlistLabel = playlistLabel
        self.now = now
        self.sleep = sleep
        self.mint = mint
        let queue = store.load()
        let phase = Self.restingPhase(queue)
        self.queue = queue
        self.phase = phase
        self.wanted = queue.pausedByPerson ? .paused(.person) : .run
        self.tally = .of(queue)
        self.feed = SnapshotFeed(UploadSnapshot.of(tally, phase: phase, current: nil, sentBytes: 0, inFlight: 0,
                                                   quota: nil, finishing: false))
    }

    /// Every snapshot from now on, the current one first. Only the newest is kept for a slow reader.
    public nonisolated var snapshots: AsyncStream<UploadSnapshot> { feed.stream() }

    public func snapshot() -> UploadSnapshot {
        UploadSnapshot.of(tally, phase: shownPhase, current: current, sentBytes: sentDone + inFlight, inFlight: inFlight,
                          quota: quota, finishing: !tails.isEmpty)
    }

    /// A pause shows at once. The run itself stops only at its next checkpoint, after the step in progress
    /// (an export, a canonical copy or a JSON call), and `phase` says what it does until then.
    var shownPhase: UploadSnapshot.Phase {
        if case .paused(let reason) = wanted { return .paused(reason) }
        return phase
    }

    func publish() {
        feed.send(snapshot())
    }

    // ── what the person, the system and the app ask for ──

    /// Arranges the new tracks, adds them after the queue and starts.
    ///
    /// With no track waiting, the tracks start a new pick, which the screens count from
    /// (`UploadQueue.pickStart`); while tracks wait, they join the pick that is running. A track of the
    /// pick already is not added again. A track of an earlier pick is taken out of it and waits again in
    /// this one, as a new track: a song the account still holds is found as "already there", and one that
    /// was deleted from rpm cloud is uploaded again. It gets no rpm id of its earlier upload, because a
    /// copy under the track's own id counts as its own upload finishing, not as one the account held. A
    /// playlist that is queued already takes the new members and keeps what was made.
    public func add(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) {
        guard wanted != .ended else { return }
        startedBefore = true
        var next = queue
        if !hasWaiting { next.pickStart = next.tracks.count }
        var inPick = Set(next.tracks[Self.pickRange(next)].map(\.id))
        let fresh = tracks.filter { inPick.insert($0.id).inserted }
        let freshIds = Set(fresh.map(\.id))
        let earlier = next.tracks[..<next.pickStart].filter { freshIds.contains($0.id) }.count
        if earlier > 0 {
            next.tracks.removeAll { freshIds.contains($0.id) }
            next.pickStart -= earlier
        }
        next.tracks += UploadOrder.arrange(fresh)
        for playlist in playlists {
            if let index = next.playlists.firstIndex(where: { $0.sourceId == playlist.sourceId }) {
                let before = next.playlists[index]
                next.playlists[index] = QueuedPlaylist(sourceId: playlist.sourceId, name: playlist.name,
                                                       folder: playlist.folder, members: playlist.members,
                                                       playlistId: before.playlistId, entries: before.entries)
            } else {
                next.playlists.append(playlist)
            }
        }
        next.pausedByPerson = false
        queue = next
        store.save(queue)
        wanted = .run
        startRun()
    }

    /// Continues a stored queue: at launch and after sign-in.
    public func start() {
        guard wanted != .ended else { return }
        if !startedBefore {
            startedBefore = true
            clearWork()
        }
        if queue.pausedByPerson {
            wanted = .paused(.person)
            if runTask == nil { phase = .paused(.person) }
            return
        }
        startRun()
    }

    /// By the person. Kept across launches.
    public func pause() {
        guard wanted != .ended else { return }
        wanted = .paused(.person)
        queue.pausedByPerson = true
        store.save(queue)
        halt()
        if runTask == nil { phase = .paused(.person) }
    }

    /// The system ended the background time. The run starts again by itself when the app is in the
    /// foreground. Not kept across launches.
    public func systemPause() {
        guard wanted == .run else { return }
        wanted = .paused(.system)
        halt()
        if runTask == nil { phase = .paused(.system) }
    }

    public func resume() {
        guard wanted != .ended else { return }
        wanted = .run
        queue.pausedByPerson = false
        store.save(queue)
        poke()
        startRun()
    }

    /// Drops every track that has not started. What is in rpm cloud stays, and so do failed tracks and
    /// playlists that were made. The track in progress is dropped too unless its `complete` answers.
    public func stop() {
        guard wanted != .ended else { return }
        let inProgress = current?.trackId
        var next = queue
        next.tracks.removeAll { $0.state == .waiting && $0.id != inProgress }
        next.playlists.removeAll { $0.playlistId == nil }
        next.pausedByPerson = false
        next.neededBytes = nil
        queue = next
        store.save(queue)
        if runTask != nil {
            wanted = .stopped
            halt()
        } else {
            wanted = .run
            phase = Self.restingPhase(queue)
        }
    }

    /// Failed tracks of the pick that the same file may pass go back to waiting.
    public func tryAgain() {
        guard wanted != .ended else { return }
        var tracks = queue.tracks
        for index in Self.pickRange(queue) {
            if case .failed(_, false) = tracks[index].state { tracks[index].state = .waiting }
        }
        queue.tracks = tracks
        store.save(queue)
        startRun()
    }

    /// What the person picked again, from the waiting tracks: those not among `tracks` are dropped, the
    /// one in progress stays, and the rest of `tracks` is added as `add` adds it. The room a full store
    /// waited for was for a track that may be dropped now, so the run starts again and checks the room
    /// for its next track.
    public func choose(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) {
        guard wanted != .ended else { return }
        let picked = Set(tracks.map(\.id))
        let inProgress = current?.trackId
        var next = queue
        next.tracks.removeAll { $0.state == .waiting && $0.id != inProgress && !picked.contains($0.id) }
        next.neededBytes = nil
        queue = next
        store.save(queue)
        add(tracks, playlists: playlists)
    }

    /// The person closed a pick that is through: the screens count nothing until the next one. The
    /// tracks stay in the queue, so playlists still find them. Nothing happens while a track waits.
    public func endPick() {
        guard wanted != .ended, !hasWaiting, queue.pickStart != queue.tracks.count else { return }
        queue.pickStart = queue.tracks.count
        store.save(queue)
    }

    /// The tracks that wait to be uploaded, in the queue's order. "Choose what to upload" starts from
    /// them.
    public func waitingTracks() -> [QueuedTrack] {
        queue.tracks.filter { $0.state == .waiting }
    }

    /// The pick's tracks that are in rpm cloud, the newest first.
    public func doneRows() -> [UploadSnapshot.Done] {
        queue.tracks[Self.pickRange(queue)].reversed().compactMap { track in
            guard case .done(let done) = track.state else { return nil }
            return UploadSnapshot.Done(trackId: track.id, title: track.facts?.title ?? track.name,
                                       artist: track.facts?.artist, known: done.known)
        }
    }

    /// The pick's tracks that wait, in the order they are sent: the first `limit` as rows, and the count
    /// of all of them.
    public func waitingRows(limit: Int) -> UploadWaiting {
        var rows: [UploadWaiting.Row] = []
        var count = 0
        for track in queue.tracks[Self.pickRange(queue)] where track.state == .waiting {
            count += 1
            guard rows.count < limit else { continue }
            rows.append(UploadWaiting.Row(trackId: track.id, title: track.facts?.title ?? track.name,
                                          artist: track.facts?.artist, bytes: max(0, track.facts?.estimatedBytes ?? 0)))
        }
        return UploadWaiting(rows: rows, count: count)
    }

    /// The albums of the pick that are still being uploaded, for the line under them on the wall.
    public func albums() -> UploadAlbums {
        UploadAlbums(pick: Array(queue.tracks[Self.pickRange(queue)]))
    }

    /// Turned off on mobile data, it also cancels the PUT that is sending: that request was allowed to
    /// use mobile data and would send the rest of the file over it. The track waits for Wi-Fi and uses
    /// no try.
    public func setOverMobileData(_ on: Bool) {
        guard wanted != .ended else { return }
        queue.overMobileData = on
        store.save(queue)
        if !on, network.now.costsData { cancelPuts() }
        poke()
    }

    /// A quota answer from elsewhere in the app. One with room for the track that met a full store
    /// starts the run again.
    public func quotaChanged(_ quota: CloudQuota) {
        guard wanted != .ended else { return }
        self.quota = quota
        guard let needed = queue.neededBytes, Self.hasRoom(quota, for: needed) else { return }
        queue.neededBytes = nil
        store.save(queue)
        startRun()
    }

    /// True while the app is in the foreground or a continued task runs. A new track starts only then.
    public func setPermit(_ mayStartTracks: Bool) {
        guard wanted != .ended else { return }
        permit = mayStartTracks
        poke()
        if mayStartTracks, wanted == .paused(.system) {
            wanted = .run
            startRun()
        }
    }

    /// Sign-out: stops, waits for the run to end and keeps the queue. Nothing is sent afterwards.
    public func end() async {
        wanted = .ended
        halt()
        // The JSON call or wait in progress ends now too, so a sign-out does not wait for it. A `complete`
        // cut off here is found by the track's own id on the next run. A media module call runs to its end.
        // The tails, the track read ahead and the report sender are tasks of their own, so they are
        // cancelled one by one; the run waits for each before it ends.
        runTask?.cancel()
        for tail in tails { tail.task.cancel() }
        ahead?.task.cancel()
        reportSending?.cancel()
        await settled()
    }

    /// Returns when no run is going.
    func settled() async {
        while let task = runTask { await task.value }
    }

    var hasEnded: Bool { wanted == .ended }

    func track(_ id: String) -> QueuedTrack? {
        queue.tracks.first { $0.id == id }
    }

    /// Changes one track and keeps the change before anything else happens.
    func change(_ id: String, _ body: (inout QueuedTrack) -> Void) {
        guard let index = queue.tracks.firstIndex(where: { $0.id == id }) else { return }
        body(&queue.tracks[index])
        store.save(queue, changed: queue.tracks[index])
    }

    /// The tracks this queue has finished, so a second copy of their audio is found even when the listing
    /// was read before they were uploaded.
    func holdDoneTracks() {
        for case .done(let done) in queue.tracks.map(\.state)
        where !holdings.copies(of: done.sha256).contains(where: { $0.rpmId == done.rpmId }) {
            holdings.add(rpmId: done.rpmId, sha256: done.sha256, copy: done.copy, song: done.song)
        }
    }

    // ── the run ──

    var hasWaiting: Bool { queue.tracks.contains { $0.state == .waiting } }

    /// Starts a run when one is wanted, none is going and there is something to do. Otherwise the phase
    /// says why nothing happens.
    func startRun() {
        guard runTask == nil else { return }
        switch wanted {
        case .run:
            guard hasWaiting || hasPendingPlaylist else {
                phase = Self.restingPhase(queue)
                return
            }
            // Shown at once, so no snapshot taken after this still shows the last run's end. A continued
            // processing task ends at the first settled snapshot it sees.
            phase = .checking
            runTask = Task { await self.run() }
        case .paused(let reason):
            phase = .paused(reason)
        case .stopped, .ended:
            return
        }
    }

    private func run() async {
        clearWork()
        // Made before the first wait, so no change is missed.
        let changes = network.changes
        let listener = Task { [weak self] in
            for await _ in changes { await self?.networkChanged() }
        }
        sentDone = 0
        do {
            var listed = false
            repeat {
                if hasWaiting {
                    if !listed {
                        try await readHoldings()
                        listed = true
                    }
                    try await uploadWaiting()
                }
                try await playlistStep()
            } while hasWaiting
            // The upload is through when the work after its last tracks is. A pause or a stop during
            // that wait ends the run as halted, as at any other checkpoint.
            await waitForTails(fewerThan: 1)
            try haltIfWanted()
            phase = .finished
        } catch let full as StorageFull {
            queue.neededBytes = full.needed
            store.save(queue)
            phase = .storageFull
            try? await playlistStep()
        } catch {
            halted()
        }
        current = nil
        inFlight = 0
        // On every path, before the run ends. The network listener still runs, so a tail that waits for
        // the network sees it come back.
        await endLanes()
        listener.cancel()
        if wanted != .ended {
            await flushPlays()
            await sendReports()
        }
        runTask = nil
        // What was asked while the run was ending (its last sends above) is applied now, from `wanted`,
        // as if it came after the run: a stop, a pause, or a resume, an add or room in the store.
        switch wanted {
        case .stopped:
            halted()
        case .paused(let reason):
            phase = .paused(reason)
        case .run:
            if queue.neededBytes == nil, hasWaiting { startRun() }
        case .ended:
            break
        }
    }

    /// The run met `Halted`.
    private func halted() {
        switch wanted {
        case .paused(let reason):
            phase = .paused(reason)
        case .stopped:
            queue.tracks.removeAll { $0.state == .waiting }
            store.save(queue)
            wanted = .run
            phase = Self.restingPhase(queue)
        case .run, .ended:
            break
        }
    }

    /// Removes the work folders of tracks that are not in progress: those of an earlier launch that ended
    /// during a track. Called only while no track is in progress.
    private func clearWork() {
        try? FileManager.default.removeItem(at: work)
    }

    /// The account's listing, asked again after 5, 10, 20 and then every 60 seconds while it fails, and
    /// at once on a network change. Then the quota, which stays unknown when it cannot be read.
    ///
    /// A listing read less than ``listingKept`` ago is used again: a large account's listing takes many
    /// pages, and a run starts again after each pause by the system. The tracks this engine uploads are
    /// added to the holdings as they land, so within that time only a song that another device uploaded
    /// can be missed by name. Its copy by hash is still found by the server.
    private func readHoldings() async throws {
        phase = .checking
        var failures = 0
        while !listingIsFresh {
            try await checkpoint(betweenTracks: false)
            do {
                holdings = Holdings(tracks: try await cloud.ownTracks())
                listedAt = now()
            } catch {
                phase = .waiting(.listing)
                await waitForChange(upTo: Self.listingDelay(after: failures))
                failures += 1
            }
        }
        phase = .checking
        holdDoneTracks()
        coversDone = []
        try await checkpoint(betweenTracks: false)
        // A read that fails keeps the quota known before it. The run then goes on as if there is
        // room: the server refuses the track if the store is still full.
        let read = try? await cloud.quota()
        if let read { quota = read }
        if let needed = queue.neededBytes {
            if let read, !Self.hasRoom(read, for: needed) { throw StorageFull(needed: needed) }
            queue.neededBytes = nil
            store.save(queue)
        }
    }

    private func uploadWaiting() async throws {
        phase = .uploading
        while let next = queue.tracks.first(where: { $0.state == .waiting }) {
            await dropAheadUnlessWaiting()
            try await checkpoint(betweenTracks: true)
            // The queue may have changed during the wait.
            guard let track = track(next.id), track.state == .waiting else { continue }
            current = UploadSnapshot.Current(trackId: track.id, title: track.facts?.title ?? track.name,
                                             artist: track.facts?.artist, stage: .preparing, fraction: 0)
            try await uploadWithTries(track.id)
            current = nil
            try await sendPlaysWhenDue(after: track)
        }
    }

    /// How long a listing that was read is used for the runs that follow. See ``readHoldings()``.
    static let listingKept: TimeInterval = 30 * 60

    private var listingIsFresh: Bool {
        guard let listedAt else { return false }
        return now().timeIntervalSince(listedAt) < Self.listingKept
    }

    static func listingDelay(after failures: Int) -> Duration {
        let steps = [5, 10, 20]
        return .seconds(failures < steps.count ? steps[failures] : 60)
    }

    /// The tracks of the newest pick. A `pickStart` past the end (a queue file changed by hand) is read
    /// as an empty pick.
    static func pickRange(_ queue: UploadQueue) -> Range<Int> {
        min(max(0, queue.pickStart), queue.tracks.count)..<queue.tracks.count
    }

    static func hasRoom(_ quota: CloudQuota, for needed: Int64) -> Bool {
        quota.unlimited || quota.quotaBytes - quota.usedBytes >= needed
    }

    /// The phase while no run is going.
    static func restingPhase(_ queue: UploadQueue) -> UploadSnapshot.Phase {
        guard queue.tracks.contains(where: { $0.state == .waiting }) else {
            return queue.tracks.isEmpty ? .idle : .finished
        }
        if queue.pausedByPerson { return .paused(.person) }
        if queue.neededBytes != nil { return .storageFull }
        return .idle
    }
}
