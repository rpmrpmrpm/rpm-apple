import Foundation

/// Sends from a background URLSession, so a transfer goes on when the app is in the background or has
/// been stopped by the system. The system wakes the app when the session's events are done.
///
/// Each PUT waits for its own task's end, found by the task's identifier. A task the system finishes for
/// an earlier run of the app has no one waiting for it; its end is ignored, and the engine sends that
/// track again from the start.
public final class BackgroundTransfer: NSObject, Transfers, @unchecked Sendable {
    public static let sessionName = "com.rpm.player.uploads"
    public static let shared = BackgroundTransfer()

    /// Set by the app delegate when the system starts the app for this session's events; called on the
    /// main actor when they have all been delivered.
    @MainActor public static var wokenFor: (() -> Void)?

    private let waiters = TransferWaiters()
    private var session: URLSession!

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
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    public func put(_ file: URL, to address: URL, contentType: String, checksum: String?, overMobileData: Bool,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let request = PresignedPut.request(to: address, contentType: contentType, checksum: checksum,
                                           overMobileData: overMobileData)
        let task = session.uploadTask(with: request, fromFile: file)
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

    /// Cancels every transfer of the session, also those the system carries on for an earlier run.
    public func cancelAll() async {
        for task in await session.allTasks { task.cancel() }
    }
}

extension BackgroundTransfer: URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                           totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0, let progress = waiters.progress(of: task.taskIdentifier) else { return }
        progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let waiter = waiters.end(task.taskIdentifier) else { return }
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
