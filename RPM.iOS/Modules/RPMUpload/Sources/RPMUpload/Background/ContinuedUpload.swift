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

    /// The task as this app has it. A request that waits in the system's queue is not kept here: it is
    /// read from the system (`queued()`), because the system can drop a queued request without telling
    /// the app.
    private enum State {
        case none
        /// The system's queue is being read before a request is submitted.
        case asking
        case running(Running)
    }

    /// A task that runs, with the work that follows it. All of it ends together in `finish`.
    @MainActor private final class Running {
        let task: BGContinuedProcessingTask
        var watcher: Task<Void, Never>?
        var beat: Task<Void, Never>?
        var shownCount: (done: Int, total: Int)?
        var progress = TaskProgress()
        var units: (completed: Int64, total: Int64) = (0, 0)

        init(task: BGContinuedProcessingTask) {
            self.task = task
        }
    }

    private var state = State.none

    /// How often the progress is moved while the units stand still. Below the time after which the
    /// system takes a task as stalled.
    private static let beatInterval: Duration = .seconds(10)

    init(engine: UploadEngine, permit: @escaping (Bool) -> Void, onExpiry: @escaping () -> Void) {
        self.engine = engine
        self.permit = permit
        self.onExpiry = onExpiry
    }

    /// Asks the system for a task, unless one runs, a request is being made, or a request waits in the
    /// system's queue. A busy system queues the request and starts it later. A refusal leaves the upload
    /// as it is without one.
    func request(_ snapshot: UploadSnapshot?) {
        guard case .none = state, Self.register() else { return }
        Self.asking = self
        state = .asking
        Task {
            let queued = await Self.queued()
            guard case .asking = state else { return }
            state = .none
            guard !queued else { return }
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

    /// The phone is being locked, on a system where `ProgressUnits.endsTaskAtLock` is true. There the
    /// system stops the app's code in a continued task while the phone is locked, the progress stands
    /// still, and the system then ends the task as failed. So the task is ended here first, with success,
    /// which the system shows as no failure. The file being sent goes on in the background session, and
    /// the next stay on the screen asks for a new task (`UploadCentre.sceneBecameActive`).
    func phoneLocked() {
        guard case .running(let running) = state else { return }
        running.task.updateTitle(Loc.get("Upload_BackgroundTitle"), subtitle: Loc.get("Upload_BackgroundLocked"))
        finish(success: true)
    }

    /// Ends the task once. Every path that ends it comes here.
    func finish(success: Bool) {
        guard case .running(let running) = state else { return }
        state = .none
        running.watcher?.cancel()
        running.beat?.cancel()
        running.task.setTaskCompleted(success: success)
        permit(false)
    }

    private func began(_ task: BGContinuedProcessingTask) {
        if case .running = state {
            // A second task while one runs. Ended with success, so the system shows no failure for it.
            task.setTaskCompleted(success: true)
            return
        }
        let running = Running(task: task)
        state = .running(running)
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired(running) }
        }
        permit(true)
        let engine = engine
        running.watcher = Task { [weak self, weak running] in
            for await snapshot in engine.snapshots {
                guard let self, let running, self.isRunning(running) else { return }
                self.follow(snapshot, in: running)
            }
        }
        running.beat = Task { [weak self, weak running] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.beatInterval)
                guard let self, let running, self.isRunning(running) else { return }
                Self.show(running.progress.tick(running.units), on: running.task)
            }
        }
    }

    private func isRunning(_ running: Running) -> Bool {
        if case .running(let now) = state { return now === running }
        return false
    }

    private func follow(_ snapshot: UploadSnapshot, in running: Running) {
        running.units = ProgressUnits.of(snapshot)
        Self.show(running.progress.shown(running.units), on: running.task)
        let count = Self.count(snapshot)
        if running.shownCount.map({ $0 != count }) ?? true {
            running.shownCount = count
            running.task.updateTitle(Loc.get("Upload_BackgroundTitle"),
                                     subtitle: Loc.get("Upload_BackgroundCount", count.done, count.total))
        }
        if ProgressUnits.settled(snapshot.phase) {
            finish(success: ProgressUnits.endsWell(snapshot.phase))
        }
    }

    /// Only the task that expired is ended: an expiry that arrives after its task ended and a new one
    /// began leaves the new one alone.
    private func expired(_ running: Running) {
        guard isRunning(running) else { return }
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
