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
    private var latest: UploadSnapshot?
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

    /// Upload or Resume was pressed. On iOS 26 this asks for a continued processing task, which the
    /// system allows only after a direct action by the person.
    public func personStarted() {
        guard #available(iOS 26, *) else { return }
        let task = (continued as? ContinuedUpload) ?? ContinuedUpload(engine: engine) { [weak self] holds in
            self?.continuedPermit(holds)
        }
        continued = task
        task.request(latest)
    }

    /// Sign-out: the engine stops and nothing more is sent.
    public func end() async {
        watcher?.cancel()
        if #available(iOS 26, *) { (continued as? ContinuedUpload)?.finish(success: false) }
        endBackgroundTime()
        await engine.end()
    }

    private func saw(_ snapshot: UploadSnapshot) {
        latest = snapshot
        // The background time is held until the track in progress is through.
        if backgroundTime != .invalid, snapshot.current == nil || ProgressUnits.settled(snapshot.phase) {
            endBackgroundTime()
        }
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
