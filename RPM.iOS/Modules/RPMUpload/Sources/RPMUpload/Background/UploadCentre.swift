#if os(iOS)
import Foundation
import Observation
import RPMKit
import RPMMedia
import UIKit

/// Builds one account's upload engine for the app and keeps it going while the app leaves the screen.
///
/// - In the foreground the engine may start tracks (the permit).
/// - In the background a track that has started finishes: its PUT in the background session, its JSON
///   calls and the work after its `complete` in the time `beginBackgroundTask` holds. No new track
///   starts, unless a continued processing task runs (iOS 26), which the person starts with Upload or
///   Resume.
///
/// The screens read ``snapshot``, ``done`` and ``albums``. The wall is read again as tracks land
/// (``WallRefresh``), so a record appears once its first track is in rpm cloud.
@MainActor @Observable public final class UploadCentre {
    public let engine: UploadEngine

    /// The engine's newest snapshot, ``UploadSnapshot/idle`` until the first.
    public private(set) var snapshot: UploadSnapshot = .idle
    /// The pick's tracks that are in rpm cloud, the newest first.
    public private(set) var done: [UploadSnapshot.Done] = []
    /// The pick's albums that still have tracks waiting.
    public private(set) var albums: UploadAlbums = .none
    /// The pick's tracks that still wait, the first ``waitingRowsKept`` of them as rows.
    public private(set) var waiting: UploadWaiting = .none
    /// The last track in progress, which the strip keeps between two tracks.
    private var stripTrack = StripTrack()

    /// What the upload strip shows, or nil when no strip shows.
    public var face: StripFace? { StripFace.of(snapshot, last: stripTrack.last) }
    /// The time left at the measured rate, nil until there is a rate (``RateMeter``). Measured here and
    /// not in the sheet, so the sheet has it as soon as it opens.
    public private(set) var secondsLeft: Double?

    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    /// A `ContinuedUpload` on iOS 26.
    @ObservationIgnored private var continued: AnyObject?
    @ObservationIgnored private var continuedHoldsPermit = false
    /// Tells the continued task when the phone is being locked. Only on the systems where
    /// `ProgressUnits.endsTaskAtLock` is true.
    @ObservationIgnored private var lockObserver: (any NSObjectProtocol)?
    /// False until the first snapshot, which is where counting starts: tracks done before it did not
    /// land in this launch.
    @ObservationIgnored private var seenFirst = false
    /// Counts the reads of ``done`` and ``albums``. A read applies only while it is the newest, so a
    /// slow read cannot put older rows over newer ones.
    @ObservationIgnored private var rowsAsked = 0
    @ObservationIgnored private var wall = WallRefresh()
    @ObservationIgnored private var meter = RateMeter()
    @ObservationIgnored private let origin = ContinuousClock.now
    private let refreshWall: @MainActor () async -> Void
    @ObservationIgnored private var ended = false

    /// - Parameter refreshWall: reads the own shelf again. Called while tracks land, see ``WallRefresh``.
    public init(account: String, cloud: any UploadCloud, network: NetworkReach, folder: URL, playlistLabel: String,
                refreshWall: @escaping @MainActor () async -> Void) {
        self.refreshWall = refreshWall
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let work = UploadStore.file(account: account, in: caches.appendingPathComponent("rpm-upload"), suffix: "")
        engine = UploadEngine(account: account, cloud: cloud, media: MediaModule.shared,
                              reader: AnyReader(library: LibraryReader(), files: FileReader()),
                              transfers: BackgroundTransfer.shared, network: network,
                              store: UploadStore(folder: folder, account: account), work: work,
                              playlistLabel: playlistLabel)
        let engine = engine
        // A stored queue goes on. Whether it waits for the permit or not, the order of this and the
        // scene calls below does not matter: the engine reads the permit at each checkpoint.
        Task { await engine.start() }
        watcher = Task { [weak self] in
            for await snapshot in engine.snapshots {
                self?.saw(snapshot)
            }
        }
        if ProgressUnits.endsTaskAtLock(systemMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            lockObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.phoneLocked() }
            }
        }
    }

    public func sceneBecameActive() {
        active = true
        endBackgroundTime()
        let engine = engine
        Task { await engine.setPermit(true) }
        keepTask(for: snapshot)
    }

    public func sceneEnteredBackground() {
        active = false
        let engine = engine
        if !continuedHoldsPermit { Task { await engine.setPermit(false) } }
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "rpm upload") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
        // Nothing may change after this, so the current snapshot is read once. It only settles the
        // background time: the screens take snapshots from the watcher alone, in their order.
        Task { [weak self] in
            let snapshot = await engine.snapshot()
            self?.holdBackgroundTime(for: snapshot)
        }
    }

    /// Upload was pressed: the tracks go into the queue, and on iOS 26 a continued processing task is
    /// asked for. The task is asked for after the engine has the tracks, so the first snapshot it sees
    /// shows the run and not the end of the last one.
    public func upload(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        await engine.add(tracks, playlists: playlists)
        readRows()
        await askToContinue()
    }

    /// Upload was pressed on the picker opened from a full store: the waiting tracks become the ones
    /// picked. As `upload`, the task is asked for after the engine has them.
    public func choose(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        await engine.choose(tracks, playlists: playlists)
        readRows()
        await askToContinue()
    }

    /// The person closed a pick that is through, or it finished without problems and the strip left.
    public func endPick() async {
        await engine.endPick()
    }

    /// A quota answer from elsewhere in the app. One with room starts a run that met a full store again.
    public func quotaChanged(_ quota: CloudQuota) async {
        await engine.quotaChanged(quota)
    }

    /// Resume was pressed. As `upload`, the task is asked for after the engine has taken it.
    public func resume() async {
        await engine.resume()
        await askToContinue()
    }

    /// Upload, Resume or Choose was pressed: a continued task is asked for, so the upload goes on when
    /// rpm leaves the screen.
    private func askToContinue() async {
        guard #available(iOS 26, *) else { return }
        continuedTask().request(await engine.snapshot())
    }

    /// While rpm is on the screen and an upload goes on, it has a continued task, so the person presses
    /// Upload once. This covers a queue that goes on at launch, and a task that ended while rpm was not on
    /// the screen. It is called when rpm comes to the screen and when an upload starts to want a task
    /// (`saw`); `ContinuedUpload.request` does nothing while a task runs, a request is being made, or a
    /// request waits in the system's queue.
    private func keepTask(for snapshot: UploadSnapshot) {
        guard #available(iOS 26, *), active, !ended, ProgressUnits.wantsTask(snapshot) else { return }
        continuedTask().request(snapshot)
    }

    private func phoneLocked() {
        guard #available(iOS 26, *) else { return }
        (continued as? ContinuedUpload)?.phoneLocked()
    }

    @available(iOS 26, *)
    private func continuedTask() -> ContinuedUpload {
        if let task = continued as? ContinuedUpload { return task }
        let task = ContinuedUpload(engine: engine,
                                   permit: { [weak self] holds in self?.continuedPermit(holds) },
                                   onExpiry: { [weak self] in self?.continuedExpired() })
        continued = task
        return task
    }

    /// Sign-out: the engine stops and nothing more is sent.
    public func end() async {
        ended = true
        watcher?.cancel()
        if let lockObserver { NotificationCenter.default.removeObserver(lockObserver) }
        lockObserver = nil
        // Signing out is the person's own act, not a failure.
        if #available(iOS 26, *) { (continued as? ContinuedUpload)?.finish(success: true) }
        endBackgroundTime()
        await engine.end()
    }

    private func saw(_ next: UploadSnapshot) {
        holdBackgroundTime(for: next)
        let before = snapshot
        if !ProgressUnits.wantsTask(before) { keepTask(for: next) }
        var track = stripTrack
        track.saw(next)
        if track != stripTrack { stripTrack = track }
        if next != before { snapshot = next }
        meter.note(sent: next.sentBytes, at: .now - origin)
        let left = meter.secondsLeft(next.bytesLeft)
        if left != secondsLeft { secondsLeft = left }
        guard seenFirst else {
            seenFirst = true
            readRows()
            return
        }

        let landedBefore = before.uploaded + before.known
        let landed = next.uploaded + next.known
        if landed != landedBefore || next.total != before.total || next.failed.count != before.failed.count {
            readRows()
        }
        let finished = next.phase == .finished && before.phase != .finished
        if landed > landedBefore || finished {
            step(wall.landed(finished: finished, now: .now))
        }
    }

    /// The background time is held until the track in progress and the work after the tracks that
    /// landed are through (``ProgressUnits/holdsBackgroundTime(_:)``).
    private func holdBackgroundTime(for snapshot: UploadSnapshot) {
        if backgroundTime != .invalid, !ProgressUnits.holdsBackgroundTime(snapshot) {
            endBackgroundTime()
        }
    }

    static let waitingRowsKept = 50

    /// Reads ``done``, ``waiting`` and ``albums`` from the engine. They change only when a track lands
    /// or fails, or when a pick changes the queue, not with each snapshot, because the queue can hold
    /// thousands of tracks. A pick picked again can keep the same count, so `upload` and `choose` read
    /// them too and do not rely on the counts.
    private func readRows() {
        rowsAsked += 1
        let asked = rowsAsked
        let engine = engine
        Task { [weak self] in
            let done = await engine.doneRows()
            let waiting = await engine.waitingRows(limit: Self.waitingRowsKept)
            let albums = await engine.albums()
            guard let self, self.rowsAsked == asked else { return }
            if self.done != done { self.done = done }
            if self.waiting != waiting { self.waiting = waiting }
            if self.albums != albums { self.albums = albums }
        }
    }

    /// Runs what ``WallRefresh`` asks for. Nothing runs after ``end()``: the wall then belongs to the
    /// next account, or to none.
    private func step(_ next: WallRefresh.Next) {
        guard !ended else { return }
        switch next {
        case .none:
            break
        case .read:
            Task { [weak self] in
                guard let self else { return }
                await self.refreshWall()
                self.step(self.wall.readEnded(now: .now))
            }
        case .wait(let duration):
            Task { [weak self] in
                try? await Task.sleep(for: duration)
                guard let self else { return }
                self.step(self.wall.waited(now: .now))
            }
        }
    }

    /// On the screen the upload goes on with the foreground's permit. In the background it pauses, and
    /// starts again by itself when the app comes back.
    private func continuedExpired() {
        guard !active else { return }
        let engine = engine
        Task { await engine.systemPause() }
    }

    private func continuedPermit(_ holds: Bool) {
        continuedHoldsPermit = holds
        let engine = engine
        if holds {
            Task { await engine.setPermit(true) }
        } else if !active {
            Task { await engine.setPermit(false) }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }
}
#endif
