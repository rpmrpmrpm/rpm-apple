#if os(iOS)
import BackgroundTasks
import Foundation
import RPMKit

/// A continued processing task (iOS 26): the system shows the upload's progress and lets new tracks
/// start while rpm is not on screen. It ends when the upload settles, when the person pauses, or when
/// the system takes the time back.
@available(iOS 26, *)
@MainActor final class ContinuedUpload {
    /// The one identifier of the task, registered once per run of the app: the system has no call that
    /// removes a launch handler, and registering an identifier twice is an error.
    private static let identifier = "\(Bundle.main.bundleIdentifier ?? "rpm").upload.continued"
    private static var registered = false
    /// The upload that asked last. The launch handler gives the task to it.
    private static weak var asking: ContinuedUpload?

    private let engine: UploadEngine
    /// Told true while the task runs and the engine may start tracks, false when it ends.
    private let permit: (Bool) -> Void
    /// The system took the time back.
    private let onExpiry: () -> Void
    private var task: BGContinuedProcessingTask?
    /// A request is being made: the system's queue is read before a request is submitted.
    private var readingQueue = false
    private var watcher: Task<Void, Never>?
    private var beat: Task<Void, Never>?
    private var shownCount: (done: Int, total: Int)?
    private var progress = TaskProgress()
    private var units: (completed: Int64, total: Int64) = (0, 0)

    /// How often the progress is moved while the units stand still. Below the time after which the
    /// system takes a task as stalled.
    private static let beatInterval: Duration = .seconds(10)

    init(engine: UploadEngine, permit: @escaping (Bool) -> Void, onExpiry: @escaping () -> Void) {
        self.engine = engine
        self.permit = permit
        self.onExpiry = onExpiry
    }

    /// Asks the system for a task, unless one runs or a request waits in the system's queue. A busy
    /// system queues the request and starts it later. The queue is read from the system each time and
    /// not kept here, because the system can drop a queued request without telling the app. A refusal
    /// leaves the upload as it is without one.
    func request(_ snapshot: UploadSnapshot?) {
        guard task == nil, !readingQueue, Self.register() else { return }
        Self.asking = self
        readingQueue = true
        Task {
            let queued = await Self.queued()
            readingQueue = false
            guard task == nil, !queued else { return }
            let count = Self.count(snapshot)
            let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: Loc.get("Upload_BackgroundTitle"),
                                                           subtitle: Loc.get("Upload_BackgroundCount", count.done, count.total))
            request.strategy = .queue
            try? BGTaskScheduler.shared.submit(request)
        }
    }

    /// Whether a request for the task waits in the system's queue.
    private static func queued() async -> Bool {
        let identifier = identifier
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            BGTaskScheduler.shared.getPendingTaskRequests { requests in
                done.resume(returning: requests.contains { $0.identifier == identifier })
            }
        }
    }

    private static func register() -> Bool {
        if registered { return true }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask, let asking = ContinuedUpload.asking else {
                    task.setTaskCompleted(success: false)
                    return
                }
                asking.began(task)
            }
        }
        return registered
    }

    /// Ends the task once. Every path that ends it comes here.
    func finish(success: Bool) {
        guard let task else { return }
        self.task = nil
        watcher?.cancel()
        watcher = nil
        beat?.cancel()
        beat = nil
        shownCount = nil
        progress = TaskProgress()
        task.setTaskCompleted(success: success)
        permit(false)
    }

    private func began(_ task: BGContinuedProcessingTask) {
        guard self.task == nil else {
            task.setTaskCompleted(success: false)
            return
        }
        self.task = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired() }
        }
        permit(true)
        let engine = engine
        watcher = Task { [weak self] in
            for await snapshot in engine.snapshots {
                guard let self, self.task != nil else { return }
                self.follow(snapshot)
            }
        }
        beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.beatInterval)
                guard let self, let task = self.task else { return }
                Self.show(self.progress.tick(self.units), on: task)
            }
        }
    }

    private func follow(_ snapshot: UploadSnapshot) {
        guard let task else { return }
        units = ProgressUnits.of(snapshot)
        Self.show(progress.shown(units), on: task)
        let count = Self.count(snapshot)
        if shownCount.map({ $0 != count }) ?? true {
            shownCount = count
            task.updateTitle(Loc.get("Upload_BackgroundTitle"), subtitle: Loc.get("Upload_BackgroundCount", count.done, count.total))
        }
        if ProgressUnits.settled(snapshot.phase) {
            finish(success: ProgressUnits.endsWell(snapshot.phase))
        }
    }

    private func expired() {
        finish(success: false)
        onExpiry()
    }

    private static func show(_ shown: TaskProgress.Shown, on task: BGContinuedProcessingTask) {
        task.progress.totalUnitCount = shown.total
        task.progress.completedUnitCount = shown.completed
    }

    private static func count(_ snapshot: UploadSnapshot?) -> (done: Int, total: Int) {
        guard let snapshot else { return (0, 0) }
        return (snapshot.uploaded + snapshot.known, snapshot.total)
    }
}
#endif
