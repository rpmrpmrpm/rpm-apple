import AudioToolbox
import Foundation
import Observation
import RPMKit
import os

/// Downloads albums to the phone so they play without a network.
///
/// **Playlists are downloaded by the same machinery.** A playlist is kept in the book as an album
/// under ``DownloadBook/playlistKey(_:)``, so it has a ``Standing`` and a row in ``list`` like any
/// record. See the `download` that takes a ``PlaylistSet``, and ``follow(_:)``.
///
/// **So is one song on its own**, from the song menu: it is kept as an album of one track under
/// ``DownloadBook/songKey(_:)``. See the `download` that takes a `CloudTrack`, and ``SongOffer``
/// for what the menu offers.
///
/// **A background `URLSession` does the hard parts.** The
/// system carries on with the transfers while the app is suspended or has been closed, waits
/// for a network when there is none, and picks up again on its own when one comes back. The
/// app is woken when the session has finished, and the next tracks are asked for then.
///
/// **What to fetch is derived, never remembered.** The book says which tracks are wanted and
/// which have a file; the session says which are in flight. ``pump()`` takes the difference
/// whenever it is asked, so it is correct to call from anywhere and at any time: the network
/// coming back, the app coming forward, a download finishing, the key being pressed.
///
/// **Only files this device decodes are kept.** An original is asked for only when the catalogue
/// says it decodes here (``AudioLadder/asked(_:for:found:)``), and the catalogue can be silent: an
/// E-AC-3 file in an `.m4a` with no codec text looks like AAC. So a downloaded original is checked
/// before it is kept (``DownloadedFormat``). One that does not decode here is thrown away, noted in
/// ``FoundUndecodable``, and asked for again as the AAC copy. Originals that are already on the
/// phone are checked once in each run, by ``begin(for:)``.
///
/// **Only stored objects are downloaded.** A rate the store has not made yet is signed as a
/// live encode, and a live encode that stops part way still answers 200. So the track waits
/// in ``RenditionWait`` while the store makes it, and is signed again until the store has
/// the whole object. The wait runs only while the app is running: a suspended app picks it
/// up when it comes forward.
///
/// Everything here runs on the main actor, but every `await` is a suspension point that
/// another call can enter through. That is why ``pump()`` folds overlapping calls into one
/// and why a track is claimed in `inFlight` before it is signed.
@MainActor
@Observable
public final class AlbumDownloads {
    /// What an album is, as far as this phone is concerned. An album nobody asked for has no
    /// standing at all, rather than a case for it: see ``standing(of:)``.
    public enum Standing: Sendable, Equatable {
        /// Some tracks still to come. `fraction` counts the parts of tracks that have
        /// arrived, so a ten-track album does not sit at nought for its whole first track.
        ///
        /// `preparing` is true while nothing is transferring and some of the tracks still
        /// to come are waiting for the store to make them at the chosen rate. See
        /// ``RenditionWait``.
        case downloading(have: Int, of: Int, fraction: Double, preparing: Bool)

        /// Every track has a file.
        case onPhone

        /// Some tracks failed ``mostGoes`` times and nothing is being tried for them. The
        /// key offers to try again.
        case stuck(have: Int, of: Int)
    }

    /// How many tracks are transferred at once. Enough to keep a connection busy between
    /// one finishing and the next being signed; few enough that every address is used well
    /// inside its signature's life.
    public static let atOnce = 4

    /// How many times one track is tried before its album is called stuck.
    public static let mostGoes = 3

    /// The session's name. One per app, and the same on every launch, which is how a
    /// relaunched app reconnects to transfers the system carried on with.
    public static let sessionName = "com.rpm.player.downloads"

    /// Handed over by the app delegate when the system wakes the app for this session, and
    /// called when the session has said everything it had to say. See
    /// `UIApplicationDelegate.application(_:handleEventsForBackgroundURLSession:completionHandler:)`.
    public static var wokenFor: (() -> Void)?

    public let book: DownloadBook

    /// Every album with a standing, redrawn after each change. What the screens read.
    public private(set) var shown: [String: Standing] = [:]

    /// The keys of albums that have at least one track on the phone. What decides which
    /// records are greyed on the wall while offline. A track that is on the phone for a
    /// playlist counts for its own record.
    public private(set) var onPhone: Set<String> = []

    /// Where each wanted track without a file stands, redrawn with ``shown``. What the rows of a
    /// page that is downloading read, through ``track(_:)``. A track with a file is not here.
    public private(set) var coming: [String: TrackDownload] = [:]

    /// The tracks that a downloaded record or playlist asks for, with a file or not. A song in
    /// here is looked after by that record or playlist, so its menu offers nothing of its own
    /// (``SongOffer``).
    public private(set) var bundled: Set<String> = []

    private let reach: NetworkReach
    private let sign: @Sendable (String, AudioLadder.AskedRate) async throws
        -> (url: URL, kilobits: Int, kind: StreamKind)
    private let make: @Sendable ([String], Int) async throws -> Void
    private let rate: @MainActor () -> Int

    /// The tracks whose original this device has found it cannot decode. Read for the rate each
    /// track is asked for, and written when a downloaded original turns out to be one of them.
    private let found: FoundUndecodable

    /// Tracks with a transfer in the session, or being signed for one.
    private var inFlight: Set<String> = []

    /// How far each transfer has got, as a fraction of the track.
    private var partial: [String: Double] = [:]

    /// Failed goes per track. In memory only: a relaunch is a fresh three goes, which is
    /// what somebody who closed the app and opened it again expects.
    private var goes: [String: Int] = [:]

    /// Tracks the store is still making at the chosen rate. In memory only, like ``goes``:
    /// after a relaunch the first sign finds out again.
    private var making = RenditionWait()

    /// The next pump for tracks in ``making``. One at a time; each pass replaces it.
    private var wake: Task<Void, Never>?

    private var pumping = false
    private var pumpAgain = false

    private let relay: Relay
    private let session: URLSession

    private static let log = Logger(subsystem: "com.rpm.player", category: "downloads")

    /// - Parameters:
    ///   - sign: a signed address for one of this account's own tracks at a rate, the rate it
    ///     is actually served at, and whether it is a stored object or a live encode.
    ///   - make: asks the store to make these tracks at a rate. Used when a sign answers with
    ///     a live encode, which a download never takes.
    ///   - rate: the rate setting, read at the start of each pass. Each track is asked for at
    ///     ``AudioLadder/asked(_:for:found:)`` of it.
    ///   - found: the tracks whose original this device cannot decode. The app uses the shared
    ///     list, which the player writes to as well.
    public init(book: DownloadBook, reach: NetworkReach,
                sign: @escaping @Sendable (String, AudioLadder.AskedRate) async throws
                    -> (url: URL, kilobits: Int, kind: StreamKind),
                make: @escaping @Sendable ([String], Int) async throws -> Void,
                rate: @escaping @MainActor () -> Int,
                found: FoundUndecodable = .shared) {
        self.book = book
        self.reach = reach
        self.sign = sign
        self.make = make
        self.rate = rate
        self.found = found

        let relay = Relay(book: book, found: found)
        self.relay = relay

        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionName)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: relay, delegateQueue: queue)

        relay.owner = self
        redraw()
    }

    /// Picks up the transfers the system carried on with while the app was away, then asks
    /// for whatever is still missing. Called at launch and after each sign-in.
    ///
    /// - Parameter account: the user id of the account signed in now. The downloads of any
    ///   other account are removed first (see ``DownloadBook/belong(to:)``), so this is the only
    ///   way to start them.
    public func begin(for account: String) async {
        if book.belong(to: account) {
            // The previous account's transfers in this run. Those the system still holds are
            // cancelled below, because none of their tracks is wanted now.
            inFlight = []
            partial = [:]
            making.forgetAll()
            wake?.cancel()
            wake = nil
        }
        // A fresh three goes for each track, as after a relaunch. Signing fails while the account
        // is signed out, and those failures say nothing about the track.
        goes = [:]

        let tasks = await session.allTasks
        for task in tasks {
            guard let said = Relay.read(task.taskDescription) else { task.cancel(); continue }

            // A transfer for a track nobody wants any more: an album removed while the app
            // was closed and the system was still fetching it.
            guard book.isWanted(said.rpmId) else { task.cancel(); continue }
            inFlight.insert(said.rpmId)
        }
        await dropOriginalsThatDoNotDecode()
        redraw()
        await pump()
    }

    /// Throws away the downloaded originals that this device cannot decode, so the next pass asks
    /// for their AAC copy. It covers files that are on the phone without having passed the check
    /// in ``Relay``.
    ///
    /// Only files in an MPEG-4 container are opened: that is the one container ``PlaysHere``
    /// lets through that can hold AC-3 or E-AC-3. The files are read away from the main actor.
    func dropOriginalsThatDoNotDecode() async {
        var files: [String: URL] = [:]
        for track in book.albums.flatMap(\.tracks) where DownloadedFormat.mayHoldDolby(track) {
            guard let copy = book.held(track.rpmId), copy.kilobits == AudioLadder.original
            else { continue }
            files[track.rpmId] = copy.file
        }
        guard !files.isEmpty else { return }

        let originals = files
        let refused: [String] = await Task.detached(priority: .utility) {
            originals.compactMap { rpmId, file in
                DownloadedFormat.isNotDecodedHere(file) ? rpmId : nil
            }
        }.value

        for rpmId in refused {
            found.note(rpmId)
            book.discard(rpmId)
            Self.log.notice("\(rpmId, privacy: .public) was downloaded in a format this device does not decode; its AAC copy is asked for")
        }
    }

    // ── what the screens ask ──

    /// Where an album stands, or nil for one nobody asked for.
    public func standing(of key: String) -> Standing? { shown[key] }

    /// Whether one track has a file on the phone.
    ///
    /// The answer is the book's, but ``shown`` is read first: it is redrawn on every change
    /// to the book, and reading it is what makes a view that asks this draw again when a
    /// track lands or is removed.
    public func isOnPhone(_ rpmId: String) -> Bool {
        _ = shown
        return book.held(rpmId) != nil
    }

    /// Where one track stands on the phone, whichever album or playlist asked for it. What a row
    /// on an album page or a playlist page reads for its mark (``TrackDownloadMark``).
    ///
    /// ``coming`` is read first, as ``isOnPhone(_:)`` reads ``shown``: a view that asks this is
    /// drawn again when the track moves on, lands or is removed.
    public func track(_ rpmId: String) -> TrackDownload {
        if let state = coming[rpmId] { return state }
        return isOnPhone(rpmId) ? .onPhone : .absent
    }

    /// Whether one song was downloaded on its own (``DownloadBook/songKey(_:)``). Its row then shows
    /// that download's progress where no page key speaks for it. It reads ``shown``, as
    /// ``isOnPhone(_:)`` does.
    public func isAlone(_ rpmId: String) -> Bool {
        shown[DownloadBook.songKey(rpmId)] != nil
    }

    /// What the download item of one song's long-press menu offers, or nil for no item. See
    /// ``SongOffer``.
    public func offer(for rpmId: String) -> SongOffer? {
        SongOffer.of(own: shown[DownloadBook.songKey(rpmId)], bundled: bundled.contains(rpmId))
    }

    /// The albums, playlists and songs asked for, newest first, with what each takes on the phone.
    /// A playlist's key is a ``DownloadBook/playlistKey(_:)``, and a song's a
    /// ``DownloadBook/songKey(_:)``.
    public var list: [(album: CloudAlbum, bytes: Int64, standing: Standing)] {
        _ = shown
        return book.albums.compactMap { album in
            guard let standing = shown[album.key] else { return nil }
            return (album.asAlbum, book.bytes(of: album.key), standing)
        }
    }

    /// Everything the downloads take on the phone. A track that an album and a playlist share
    /// is counted once, because it has one file.
    public var bytes: Int64 {
        _ = shown
        return book.totalBytes
    }

    // ── what the keys do ──

    /// Downloads an album, or tries again for one that is stuck. A starter record
    /// (``StarterTracks``) is in the app already, and the cloud has nothing to download for it.
    public func download(_ album: CloudAlbum) {
        guard !StarterTracks.isStarter(album) else { return }
        want(album)
    }

    /// Downloads every track of a playlist, or tries again for one that is stuck. Its standing
    /// is read under ``DownloadBook/playlistKey(_:)`` of its id. A list with nothing to download
    /// (see ``entry(for:)``) is not asked for.
    public func download(_ list: PlaylistSet) {
        let entry = Self.entry(for: list)
        guard !entry.tracks.isEmpty else { return }
        want(entry)
    }

    /// Downloads one song on its own, or tries again for one that is stuck. Its standing is read
    /// under ``DownloadBook/songKey(_:)`` of its id. A starter track (``StarterTracks``) is in the
    /// app already and is not asked for.
    public func download(_ track: CloudTrack) {
        guard !StarterTracks.isStarter(track.rpmId) else { return }
        want(Self.entry(for: track))
    }

    /// What a song downloaded on its own is kept as in the book: an album of that one track, named
    /// by the song's title and artist, which the downloads page shows.
    public nonisolated static func entry(for track: CloudTrack) -> CloudAlbum {
        CloudAlbum(key: DownloadBook.songKey(track.rpmId), album: track.title ?? "",
                   artist: track.artist ?? "", tracks: [track])
    }

    /// What a playlist is kept as in the book: its tracks in its own order, each one once,
    /// without the starter tracks (``StarterTracks``), which are in the app already.
    public nonisolated static func entry(for list: PlaylistSet) -> CloudAlbum {
        var seen = Set<String>()
        let tracks = list.tracks.filter {
            !StarterTracks.isStarter($0.rpmId) && seen.insert($0.rpmId).inserted
        }
        return CloudAlbum(key: DownloadBook.playlistKey(list.id), album: list.name,
                          artist: "", tracks: tracks)
    }

    /// Keeps each downloaded playlist the same as its list: a song added to the list is
    /// downloaded, and a song taken out of it leaves the phone, unless an album or another
    /// playlist still holds it. Called whenever the playlists change.
    ///
    /// Only lists on this account's own shelf are followed. A downloaded playlist that is not in
    /// `lists` is left as it is: a borrowed shelf shows another account's lists, and the lists
    /// can be missing while they are read.
    ///
    /// **A list with songs this phone cannot resolve** (``PlaylistSet/missing``) **only gains
    /// songs.** Its songs can be unresolved for a moment, for example while the listing is read
    /// again, and the files of a song that is only out of sight must not be deleted.
    public func follow(_ lists: [PlaylistSet]) {
        var kept: [String: DownloadBook.Album] = [:]
        for album in book.albums where album.isPlaylist { kept[album.key] = album }
        guard !kept.isEmpty else { return }

        var before = Set<String>()
        var changed = false

        for list in lists where list.shelf.isOwn {
            let now = Self.entry(for: list)
            guard let was = kept[now.key] else { continue }

            var tracks = downloadable(now).tracks
            if list.missing > 0 {
                let ids = Set(tracks.map(\.rpmId))
                tracks += was.tracks.filter { !ids.contains($0.rpmId) }
            }
            guard tracks.map(\.rpmId) != was.tracks.map(\.rpmId) || now.album != was.album
            else { continue }

            before.formUnion(was.tracks.map(\.rpmId))
            book.want(CloudAlbum(key: now.key, album: now.album, artist: now.artist,
                                 tracks: tracks))
            changed = true
        }

        guard changed else { return }
        stop(before.filter { !book.isWanted($0) })
        redraw()
        Task { await pump() }
    }

    /// Asks for an album or a playlist, with a fresh set of goes for each of its tracks.
    private func want(_ wanted: CloudAlbum) {
        let album = downloadable(wanted)
        guard !album.tracks.isEmpty else { return }

        book.want(album)
        for track in album.tracks { goes[track.rpmId] = nil }
        making.forget(album.tracks.map(\.rpmId))
        redraw()
        Task { await pump() }
    }

    /// The album without the tracks this device can never download: linked files in a format it
    /// does not decode (``PlaysHere/refusal(of:found:)``). The cloud has no copy of such a file to
    /// offer, so it would be signed and refused for ever, and the album would never be complete.
    /// A linked track whose provider refused rpm's sign-in stays: its sign is refused, as any
    /// refused sign is, until the person signs in again.
    private func downloadable(_ album: CloudAlbum) -> CloudAlbum {
        let tracks = album.tracks.filter { PlaysHere.refusal(of: $0, found: found) != .format }
        guard tracks.count != album.tracks.count else { return album }
        return CloudAlbum(key: album.key, album: album.album, artist: album.artist, tracks: tracks)
    }

    /// Takes albums or playlists off the phone, and stops whatever was still coming for them.
    /// A track that another album or playlist still holds stays, and its transfer goes on
    /// (see ``DownloadBook/drop(_:)``).
    public func remove(_ keys: Set<String>) {
        stop(book.drop(keys))
        redraw()
    }

    /// Forgets what is known about tracks that nothing wants any more, and cancels their
    /// transfers.
    private func stop(_ gone: Set<String>) {
        guard !gone.isEmpty else { return }

        for rpmId in gone {
            partial[rpmId] = nil
            goes[rpmId] = nil
        }
        making.forget(gone)

        Task {
            for task in await session.allTasks {
                if let said = Relay.read(task.taskDescription), gone.contains(said.rpmId) {
                    task.cancel()
                }
            }
        }
    }

    /// Signing out: every file goes, and every transfer stops.
    public func forgetEverything() {
        book.forgetAll()
        inFlight = []
        partial = [:]
        goes = [:]
        making.forgetAll()
        wake?.cancel()
        wake = nil
        Task { for task in await session.allTasks { task.cancel() } }
        redraw()
    }

    // ── the work ──

    /// Asks for whatever is missing, up to ``atOnce`` at a time.
    ///
    /// Safe to call from anywhere and as often as anybody likes: a call that arrives while
    /// one is running is folded into it rather than run beside it.
    public func pump() async {
        guard !pumping else { pumpAgain = true; return }
        pumping = true
        defer { pumping = false }

        repeat {
            pumpAgain = false
            await pumpOnce()
        } while pumpAgain
    }

    private func pumpOnce() async {
        // The session would wait for a network by itself, but the signature would not: it
        // is one of this app's own requests and the gate refuses it. Nothing to do until
        // the network comes back, which calls this again.
        guard reach.now.isOnline else { return }

        // Read once per pass, so every track in one pass is asked for by the same setting. A
        // change of setting is picked up by the next pass, which the setting's own change
        // starts.
        let setting = rate()

        // The rate each track is asked for: the setting, except for an original this device
        // cannot decode, which is asked for as an AAC copy. So one pass can ask for two rates.
        let waiting: [(rpmId: String, rate: AudioLadder.AskedRate)] = book.missingTracks.compactMap {
            let rate = AudioLadder.asked(setting, for: $0)
            guard !inFlight.contains($0.rpmId), (goes[$0.rpmId] ?? 0) < Self.mostGoes,
                  making.isDue($0.rpmId, kilobits: rate.kilobits, now: Date()) else { return nil }
            return ($0.rpmId, rate)
        }

        var more = false

        for (rpmId, rate) in waiting.prefix(max(0, Self.atOnce - inFlight.count)) {
            let asked = rate.kilobits

            // Claimed before the await, so a second pump arriving in the gap does not sign
            // the same track again.
            inFlight.insert(rpmId)

            do {
                let signed = try await sign(rpmId, rate)

                // Removed while it was being signed.
                guard book.isWanted(rpmId) else { inFlight.remove(rpmId); continue }

                // Not made at this rate yet. A download never takes the live encode: it has
                // answered 200 before it knows whether it will finish, so a cut-off track
                // would be kept as a whole one. The store is asked to make it, and the
                // stored object is downloaded once there is one.
                if signed.kind == .live {
                    inFlight.remove(rpmId)
                    switch making.stillMaking(rpmId, kilobits: asked, now: Date()) {
                    case .new:
                        // The slot is free again, so the next track can be signed in this
                        // pump rather than at the next wake.
                        more = true
                    case .waiting:
                        break
                    case .overdue:
                        goes[rpmId, default: 0] += 1
                        if (goes[rpmId] ?? 0) >= Self.mostGoes { making.forget([rpmId]) }
                        Self.log.error("\(rpmId, privacy: .public) was not made at \(asked) kbps in time for a download")
                    }
                    continue
                }

                making.forget([rpmId])

                let task = session.downloadTask(with: signed.url)
                task.taskDescription = Relay.write(rpmId: rpmId, kilobits: signed.kilobits)
                task.resume()
            } catch {
                inFlight.remove(rpmId)

                // A refusal from the gate is the network, not the track, and is not a go.
                if case .offline? = error as? RPMError { return }
                goes[rpmId, default: 0] += 1
                Self.log.error("could not sign \(rpmId, privacy: .public) for a download: \(String(describing: error), privacy: .public)")
            }
        }

        await askTheStoreToMake(setting: setting)
        redraw()
        scheduleWake()

        if more { pumpAgain = true }
    }

    /// Asks the store to make every track waiting on it that it has not been asked for yet,
    /// **and every other track still to come at the same rate**, in one ask.
    ///
    /// All of them at once because of how the store runs the transcoder. An ask starts it at
    /// most once every thirty seconds, and a run reads the want list once, at its start.
    /// Tracks asked for in later pieces, as the slots free up, land after that read and wait
    /// for the five-minute schedule. Asking for tracks that turn out to exist costs nothing:
    /// the store counts them as ready and makes nothing.
    ///
    /// An ask that fails is left unasked and sent again on the next pass, so a lost request
    /// costs one backoff and not the whole ``RenditionWait/giveUp``.
    ///
    /// The other tracks still to come are only those that this pass asks for at the same rate
    /// (see `setting`). With the original as the setting, a FLAC is downloaded as it is and
    /// needs no copy made, while an Ogg file is asked for at 320.
    private func askTheStoreToMake(setting: Int) async {
        for (kilobits, waiting) in making.unasked {
            let wanted = Set(waiting.filter { book.isWanted($0) })
            making.forget(waiting.filter { !wanted.contains($0) })
            guard !wanted.isEmpty else { continue }

            // In the book's order, which is the order the transcoder is handed them.
            let send = book.missingTracks.filter {
                wanted.contains($0.rpmId) || (!inFlight.contains($0.rpmId)
                    && (goes[$0.rpmId] ?? 0) < Self.mostGoes
                    && AudioLadder.asked(setting, for: $0).kilobits == kilobits
                    && !making.wasAsked($0.rpmId, kilobits: kilobits))
            }.map(\.rpmId)
            let ahead = send.filter { !wanted.contains($0) }

            do {
                try await make(send, kilobits)
                making.asked(Array(wanted), kilobits: kilobits)
                making.askedAhead(ahead, kilobits: kilobits)
            } catch {
                if case .offline? = error as? RPMError { return }
                Self.log.error("could not ask for \(send.count) tracks at \(kilobits) kbps: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Pumps again when the next waiting track is due to be asked about.
    ///
    /// Never sooner than five seconds from now. A track that is due but was not signed
    /// because every slot was taken would otherwise be a wake due at once, and a pump that
    /// wakes itself at once is a loop; those tracks are signed when a transfer finishes,
    /// which pumps.
    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        guard let next = making.nextCheck else { return }

        let delay = max(next.timeIntervalSinceNow, 5)
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }

            // Let go of the handle before pumping. The pump ends by scheduling the next
            // wake, which cancels whatever `wake` holds; if that were still this task, the
            // pump would cancel itself and every sign after that point would throw.
            self.wake = nil
            await self.pump()
        }
    }

    // ── what the session says, on the main actor ──

    fileprivate func moved(_ rpmId: String, fraction: Double) {
        guard inFlight.contains(rpmId) else { return }

        // Every two percent is plenty for a ring, and the session says this many times a
        // second.
        let was = partial[rpmId] ?? 0
        guard fraction - was >= 0.02 || fraction >= 1 else { return }
        partial[rpmId] = fraction
        redraw()
    }

    fileprivate func finished(_ rpmId: String, kept: Bool, counts: Bool) {
        inFlight.remove(rpmId)
        partial[rpmId] = nil

        if !kept, counts, book.isWanted(rpmId) { goes[rpmId, default: 0] += 1 }

        redraw()
        Task { await pump() }
    }

    /// The system woke the app because the session had finished. The next tracks are asked
    /// for **before** the system is told it may suspend the app again, or the app is put
    /// back to sleep with nothing queued and the album stops half way.
    fileprivate func sessionIsDone() async {
        await pump()

        // A pump already running when this arrived folded this one into itself; wait for
        // it rather than answering while it is still signing.
        for _ in 0..<100 where pumping { try? await Task.sleep(for: .milliseconds(50)) }

        let handler = Self.wokenFor
        Self.wokenFor = nil
        handler?()
    }

    /// Works out every standing again from the book, the transfers in flight and the goes.
    private func redraw() {
        var next: [String: Standing] = [:]
        var some: Set<String> = []
        var tracks: [String: TrackDownload] = [:]
        var bundled: Set<String> = []

        for album in book.albums {
            guard let (have, of) = book.count(of: album.key) else { continue }
            if album.isPlaylist || album.isSong {
                // A playlist or a song is not on the wall. The records its tracks are from are.
                for track in album.tracks where book.held(track.rpmId) != nil {
                    some.insert(AlbumGrouping.key(for: track))
                }
            } else if have > 0 {
                some.insert(album.key)
            }
            if !album.isSong { bundled.formUnion(album.tracks.map(\.rpmId)) }

            if have == of { next[album.key] = .onPhone; continue }

            let left = album.tracks.map(\.rpmId).filter { book.held($0) == nil }
            for rpmId in left where tracks[rpmId] == nil { tracks[rpmId] = trackState(rpmId) }

            let trying = left.contains {
                inFlight.contains($0) || (goes[$0] ?? 0) < Self.mostGoes
            }

            if trying {
                let arriving = left.reduce(0.0) { $0 + (partial[$1] ?? 0) }
                let fraction = of > 0 ? (Double(have) + arriving) / Double(of) : 0
                let preparing = !left.contains { inFlight.contains($0) }
                    && left.contains { making.isWaiting($0) }
                next[album.key] = .downloading(have: have, of: of, fraction: fraction,
                                               preparing: preparing)
            } else {
                next[album.key] = .stuck(have: have, of: of)
            }
        }

        if next != shown { shown = next }
        if some != onPhone { onPhone = some }
        if tracks != coming { coming = tracks }
        if bundled != self.bundled { self.bundled = bundled }
    }

    /// Where one wanted track without a file stands. A transfer under way comes first: a track
    /// that is arriving is not waiting for anything else.
    private func trackState(_ rpmId: String) -> TrackDownload {
        if inFlight.contains(rpmId) { return .arriving(fraction: partial[rpmId] ?? 0) }
        if (goes[rpmId] ?? 0) >= Self.mostGoes { return .stuck }
        if making.isWaiting(rpmId) { return .preparing }
        return .waiting
    }

    // ── the session's delegate ──

    /// The session's delegate, on the session's own queue.
    ///
    /// A class of its own because a background session holds its delegate strongly for as
    /// long as it lives, and the delegate's first job, moving a finished file, has to happen
    /// before the callback returns, which is before any hop to the main actor could.
    private final class Relay: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let book: DownloadBook
        weak var owner: AlbumDownloads?

        let found: FoundUndecodable

        /// Tracks whose file was put in place, by the task that brought it. Read when the
        /// same task says it has completed, which the session always says after the file.
        private var kept: [Int: Bool] = [:]

        /// Tasks whose file was an original this device does not decode. Read when the task
        /// says it has completed, like ``kept``.
        private var refused: Set<Int> = []
        private let lock = NSLock()

        init(book: DownloadBook, found: FoundUndecodable) {
            self.book = book
            self.found = found
        }

        /// A task names its track and the rate it was signed at, so a relaunched app knows
        /// both without anything held in memory.
        static func write(rpmId: String, kilobits: Int) -> String { "\(kilobits)|\(rpmId)" }

        static func read(_ said: String?) -> (rpmId: String, kilobits: Int)? {
            guard let said, let bar = said.firstIndex(of: "|"),
                  let kilobits = Int(said[..<bar])
            else { return nil }
            return (String(said[said.index(after: bar)...]), kilobits)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            guard let said = Self.read(downloadTask.taskDescription) else { return }

            // A 403 is an expired signature and a 404 a track gone from the store. Either
            // way the body is not the record, and it is not kept.
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            let answered = (200...299).contains(status)

            // **An original that this device does not decode is not kept.** The catalogue said
            // it decodes here, and the file says it does not (E-AC-3 in an `.m4a` with no codec
            // text). It is noted, so the next pass asks for the AAC copy, and the attempt does
            // not count against the track.
            let undecodable = answered && said.kilobits == AudioLadder.original
                && DownloadedFormat.isNotDecodedHere(location)
            if undecodable {
                try? FileManager.default.removeItem(at: location)
                found.note(said.rpmId)
            }

            let good = answered && !undecodable
                && book.keep(said.rpmId, from: location, kilobits: said.kilobits)

            lock.withLock {
                kept[downloadTask.taskIdentifier] = good
                if undecodable { refused.insert(downloadTask.taskIdentifier) }
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0,
                  let said = Self.read(downloadTask.taskDescription) else { return }

            let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            let rpmId = said.rpmId
            Task { @MainActor [weak owner] in owner?.moved(rpmId, fraction: fraction) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: (any Error)?) {
            guard let said = Self.read(task.taskDescription) else { return }

            let good = lock.withLock { kept.removeValue(forKey: task.taskIdentifier) } ?? false
            let undecodable = lock.withLock { refused.remove(task.taskIdentifier) != nil }

            // A cancel is somebody removing the album, not the track failing. An original that
            // does not decode here is not the track failing either: its copy is asked for next.
            let cancelled = (error as? URLError)?.code == .cancelled
            let rpmId = said.rpmId

            Task { @MainActor [weak owner] in
                owner?.finished(rpmId, kept: good, counts: !cancelled && !undecodable)
            }
        }

        func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
            Task { @MainActor [weak owner] in await owner?.sessionIsDone() }
        }
    }
}

/// What a downloaded file holds, read from the file itself.
///
/// The catalogue's codec text decides which rate a track is asked for, and it can be missing. The
/// file cannot be wrong about itself.
enum DownloadedFormat {
    /// Whether the file is AC-3 or E-AC-3, which this device does not decode. A file that cannot
    /// be opened is not judged here, and the answer is no.
    ///
    /// The files have no extension, so the type is found from the bytes (the hint is 0).
    static func isNotDecodedHere(_ file: URL) -> Bool {
        var opened: AudioFileID?
        guard AudioFileOpenURL(file as CFURL, .readPermission, 0, &opened) == noErr,
              let opened
        else { return false }
        defer { AudioFileClose(opened) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioFileGetProperty(opened, kAudioFilePropertyDataFormat, &size, &format) == noErr
        else { return false }

        return format.mFormatID == kAudioFormatAC3 || format.mFormatID == kAudioFormatEnhancedAC3
    }

    /// Whether a track's file is in an MPEG-4 container, the one container that ``PlaysHere``
    /// lets through that can hold AC-3 or E-AC-3.
    static func mayHoldDolby(_ track: CloudTrack) -> Bool {
        let catalogued = track.tags?.extension.flatMap { $0.isEmpty ? nil : $0 }
        let fromPath = track.relativePath.map { ($0 as NSString).pathExtension }
        var ext = (catalogued ?? fromPath ?? "").lowercased()
        if ext.hasPrefix(".") { ext.removeFirst() }
        return ["m4a", "m4b", "mp4"].contains(ext)
    }
}
