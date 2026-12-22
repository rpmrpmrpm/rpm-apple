import Foundation

/// Sends from a background URLSession, so a transfer goes on when the app is in the background or has
/// been stopped by the system. The system wakes the app when the session's events are done.
///
/// Each PUT waits for its own task's end, found by the task's identifier. Every task of this run of the
/// app carries `mark`. Tasks that an earlier run left are cancelled when the session is made, before this
/// run makes any, so they do not go on sending (perhaps over mobile data) while the engine sends the same
/// track again; their ends are ignored, also when an identifier is the same as one of this run's.
public final class BackgroundTransfer: NSObject, Transfers, @unchecked Sendable {
    public static let sessionName = "com.rpm.player.uploads"
    public static let shared = BackgroundTransfer()

    /// Set by the app delegate when the system starts the app for this session's events; called on the
    /// main actor when they have all been delivered.
    @MainActor public static var wokenFor: (() -> Void)?

    private let waiters = TransferWaiters()
    private var session: URLSession!
    /// Set on every task this run of the app makes.
    private let mark = UUID().uuidString
    /// Ends when the tasks of earlier runs are cancelled.
    private var earlierCancelled: Task<Void, Never>!

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionName)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true
        // Each request says whether it may use mobile data.
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        self.session = session
        earlierCancelled = Task { [mark] in
            for task in await session.allTasks where task.taskDescription != mark { task.cancel() }
        }
    }

    public func put(_ file: URL, to address: URL, contentType: String, checksum: String?, overMobileData: Bool,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        await earlierCancelled.value
        let request = PresignedPut.request(to: address, contentType: contentType, checksum: checksum,
                                           overMobileData: overMobileData)
        let task = session.uploadTask(with: request, fromFile: file)
        task.taskDescription = mark
        let id = task.taskIdentifier
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if waiters.wait(id, TransferWaiters.Waiting(continuation: continuation, progress: progress)) {
                    task.resume()
                } else {
                    // Cancelled before the wait began: the waiter has ended, and the task is never started.
                    task.cancel()
                }
            }
        } onCancel: {
            if waiters.cancel(id) { task.cancel() }
        }
        progress(1)
    }

}

extension BackgroundTransfer: URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                           totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard task.taskDescription == mark, totalBytesExpectedToSend > 0,
              let progress = waiters.progress(of: task.taskIdentifier) else { return }
        progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard task.taskDescription == mark, let waiter = waiters.end(task.taskIdentifier) else { return }
        if let failure = PresignedPut.outcome(response: task.response, error: error) {
            waiter.continuation.resume(throwing: failure)
        } else {
            waiter.continuation.resume()
        }
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            let handler = Self.wokenFor
            Self.wokenFor = nil
            handler?()
        }
    }
}
