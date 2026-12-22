#if os(iOS)
import Foundation
import RPMKit
import RPMMedia
import UIKit

/// Builds one account's upload engine for the app and keeps it going while the app leaves the screen.
///
/// - In the foreground the engine may start tracks (the permit).
/// - In the background a track that has started finishes: its PUT in the background session, its JSON
///   calls in the time `beginBackgroundTask` holds. No new track starts, unless a continued processing
///   task runs (iOS 26), which the person starts with Upload or Resume.
@MainActor public final class UploadCentre {
    public let engine: UploadEngine
    private var watcher: Task<Void, Never>?
    private var active = false
    private var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    /// A `ContinuedUpload` on iOS 26.
    private var continued: AnyObject?
    private var continuedHoldsPermit = false

    public init(account: String, cloud: any UploadCloud, network: NetworkReach, folder: URL, playlistLabel: String) {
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
    }

    public func sceneBecameActive() {
        active = true
        endBackgroundTime()
        let engine = engine
        Task { await engine.setPermit(true) }
    }

    public func sceneEnteredBackground() {
        active = false
        let engine = engine
        if !continuedHoldsPermit { Task { await engine.setPermit(false) } }
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "rpm upload") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
        // Nothing may change after this, so the current snapshot is read once.
        Task { [weak self] in
            let snapshot = await engine.snapshot()
            self?.saw(snapshot)
        }
    }

    /// Upload was pressed: the tracks go into the queue, and on iOS 26 a continued processing task is
    /// asked for. The task is asked for after the engine has the tracks, so the first snapshot it sees
    /// shows the run and not the end of the last one.
    public func upload(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        await engine.add(tracks, playlists: playlists)
        await askToContinue()
    }

    /// Upload was pressed on the picker opened from a full store: the waiting tracks become the ones
    /// picked. As `upload`, the task is asked for after the engine has them.
    public func choose(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        await engine.choose(tracks, playlists: playlists)
        await askToContinue()
    }

    /// The person closed a pick that is through, or it finished without problems and the strip left.
    public func endPick() async {
        await engine.endPick()
    }

    /// Resume was pressed. As `upload`, the task is asked for after the engine has taken it.
    public func resume() async {
        await engine.resume()
        await askToContinue()
    }

    /// The system allows a continued processing task only after a direct action by the person.
    private func askToContinue() async {
        guard #available(iOS 26, *) else { return }
        let snapshot = await engine.snapshot()
        let task = (continued as? ContinuedUpload) ?? ContinuedUpload(
            engine: engine,
            permit: { [weak self] holds in self?.continuedPermit(holds) },
            onExpiry: { [weak self] in self?.continuedExpired() })
        continued = task
        task.request(snapshot)
    }

    /// Sign-out: the engine stops and nothing more is sent.
    public func end() async {
        watcher?.cancel()
        if #available(iOS 26, *) { (continued as? ContinuedUpload)?.finish(success: false) }
        endBackgroundTime()
        await engine.end()
    }

    private func saw(_ snapshot: UploadSnapshot) {
        // The background time is held until the track in progress is through.
        if backgroundTime != .invalid, snapshot.current == nil || ProgressUnits.settled(snapshot.phase) {
            endBackgroundTime()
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
