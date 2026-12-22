import Foundation

/// Stands in for the network, so no test in this package touches it.
///
/// The handler is looked up per session, by an id each stubbed session sends in a header, because Swift
/// Testing runs tests in parallel and one shared handler would be a race.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    enum Answer: Sendable {
        case reply(@Sendable (URLRequest, Data) -> (HTTPURLResponse, Data))
        case fail(URLError.Code)
        /// Never answers, until the task is cancelled.
        case hang
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var answers: [String: Answer] = [:]
    static let idHeader = "X-Stub-Id"

    static func register(_ id: String, _ answer: Answer) {
        lock.withLock { answers[id] = answer }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.idHeader) ?? ""
        switch Self.lock.withLock({ Self.answers[id] }) {
        case .reply(let handler):
            let (response, data) = handler(request, request.bodyData)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .hang:
            break
        case nil:
            // A session with no answer is a test that forgot one.
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    override func stopLoading() {}
}

func stubbedSession(_ answer: StubProtocol.Answer) -> URLSession {
    let id = UUID().uuidString
    StubProtocol.register(id, answer)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    config.httpAdditionalHeaders = [StubProtocol.idHeader: id]
    return URLSession(configuration: config)
}

func status(_ request: URLRequest, _ code: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
}

/// A place for a handler to write down what it saw, from a `@Sendable` closure.
final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

extension URLRequest {
    /// The body as the URL loading system hands it over. Inside a `URLProtocol` the body is a stream,
    /// and `httpBody` is nil.
    var bodyData: Data {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
