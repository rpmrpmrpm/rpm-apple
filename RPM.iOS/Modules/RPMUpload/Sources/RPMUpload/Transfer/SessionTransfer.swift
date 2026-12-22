import Foundation

/// Sends with an ordinary URLSession, while the app is running. The session must not add rpm's API
/// headers to its requests.
public struct SessionTransfer: Transfers {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func put(_ file: URL, to address: URL, contentType: String, checksum: String?, overMobileData: Bool,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        let request = PresignedPut.request(to: address, contentType: contentType, checksum: checksum,
                                           overMobileData: overMobileData)
        let reporter = ProgressReporter(progress)
        let response: URLResponse
        do {
            (_, response) = try await session.upload(for: request, fromFile: file, delegate: reporter)
        } catch {
            // The URL loading system cancels the task when the calling task is cancelled.
            throw PresignedPut.outcome(response: nil, error: Task.isCancelled ? URLError(.cancelled) : error)!
        }
        if let failure = PresignedPut.outcome(response: response, error: nil) { throw failure }
        progress(1)
    }
}

/// Passes on how much of the body has been sent.
private final class ProgressReporter: NSObject, URLSessionTaskDelegate, Sendable {
    private let progress: @Sendable (Double) -> Void

    init(_ progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
