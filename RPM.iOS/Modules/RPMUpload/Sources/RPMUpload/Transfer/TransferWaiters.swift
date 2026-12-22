import Foundation
import os

/// The PUTs of the background session that someone waits for, by URLSession task id.
///
/// A cancel can come before the waiter is in place: `withTaskCancellationHandler` runs its handler at once
/// for a task that is cancelled already. The cancel is kept, and `wait` then ends the waiter itself. If the
/// URLSession task were cancelled at that moment instead, its end could arrive before the waiter, find no
/// one, and the waiter would never be resumed.
final class TransferWaiters: Sendable {
    struct Waiting: Sendable {
        let continuation: CheckedContinuation<Void, any Error>
        let progress: @Sendable (Double) -> Void
    }

    private enum Entry {
        case waiting(Waiting)
        case cancelledEarly
    }

    private let entries = OSAllocatedUnfairLock(initialState: [Int: Entry]())

    /// Puts the waiter in place and returns true: start the task. Returns false when the PUT was cancelled
    /// before this; the waiter has then been resumed with a `CancellationError`, and the task must not start.
    func wait(_ id: Int, _ waiting: Waiting) -> Bool {
        let cancelled = entries.withLock { entries -> Bool in
            if case .cancelledEarly = entries[id] {
                entries[id] = nil
                return true
            }
            entries[id] = .waiting(waiting)
            return false
        }
        if cancelled { waiting.continuation.resume(throwing: CancellationError()) }
        return !cancelled
    }

    /// The caller was cancelled. Returns true when the waiter is in place: cancel the URLSession task, whose
    /// end then resumes it. Returns false when it is not in place yet: the cancel is kept for `wait`.
    /// A cancel that comes after the end keeps an entry for an id that is never used again.
    func cancel(_ id: Int) -> Bool {
        entries.withLock { entries in
            if case .waiting = entries[id] { return true }
            entries[id] = .cancelledEarly
            return false
        }
    }

    func progress(of id: Int) -> (@Sendable (Double) -> Void)? {
        entries.withLock { entries in
            if case .waiting(let waiting) = entries[id] { return waiting.progress }
            return nil
        }
    }

    /// The task ended. Returns its waiter, taken out so it is resumed once, or nil when nobody waits for it
    /// (a task of an earlier run of the app).
    func end(_ id: Int) -> Waiting? {
        entries.withLock { entries in
            guard case .waiting(let waiting) = entries[id] else { return nil }
            entries[id] = nil
            return waiting
        }
    }
}
