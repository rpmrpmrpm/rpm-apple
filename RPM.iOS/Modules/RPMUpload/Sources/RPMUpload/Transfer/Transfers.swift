import Foundation

/// Sends a file to a presigned address in rpm's store. The address carries its own permission, so the
/// request carries no credential.
public protocol Transfers: Sendable {
    /// Throws `TransferError`, or `CancellationError` when the calling task is cancelled.
    func put(_ file: URL, to address: URL, contentType: String, checksum: String?, overMobileData: Bool,
             progress: @escaping @Sendable (Double) -> Void) async throws
}

public enum TransferError: Error, Equatable {
    /// The store answered with this status (300 or above).
    case refused(status: Int)
    /// The connection failed before the store answered.
    case interrupted(String)
}

enum PresignedPut {
    /// The request for a PUT to a presigned address. It goes to the store, not to rpm's API, so it
    /// carries no Authorization and no X-RPM-Key. Without `overMobileData` it goes only over a network
    /// that is not expensive (not mobile data, not a personal hotspot).
    static func request(to address: URL, contentType: String, checksum: String?, overMobileData: Bool) -> URLRequest {
        var request = URLRequest(url: address)
        request.httpMethod = "PUT"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if let checksum { request.setValue(checksum, forHTTPHeaderField: "x-amz-checksum-sha256") }
        request.allowsExpensiveNetworkAccess = overMobileData
        return request
    }

    /// What a finished task means: nothing for a success, otherwise the error to throw.
    static func outcome(response: URLResponse?, error: (any Error)?) -> (any Error)? {
        if let error {
            if (error as? URLError)?.code == .cancelled { return CancellationError() }
            return TransferError.interrupted(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            return TransferError.interrupted("The store gave no answer.")
        }
        return http.statusCode >= 300 ? TransferError.refused(status: http.statusCode) : nil
    }
}
