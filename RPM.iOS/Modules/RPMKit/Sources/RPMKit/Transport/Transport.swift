import Foundation

/// Where an access token comes from.
///
/// A protocol rather than a closure so the clients can be built before
/// `AuthClient` exists, and so a test can pass in a fixed one.
public protocol TokenSource: Sendable {
    func accessToken() async throws -> String?
}

/// The one place a request is made.
///
/// An actor because the token source is shared and a refresh must not run twice
/// at the same time. Every client goes through here, so the bearer header, the error
/// mapping and the JSON coders are set in one place and not at forty call
/// sites.
public actor Transport {
    /// Where the API is, so a caller can build the absolute address of something
    /// that is fetched OUTSIDE this actor, such as a picture that an image view
    /// fetches for itself. It can be read without `await` because it never changes.
    public let base: URL
    private let tokens: any TokenSource

    /// The path to the network, through the gate. A `URLSession` is deliberately not held beside
    /// it: with one here, a call written in the ordinary way would reach the network without the
    /// gate, and there must be no way to do that. See ``Gated``.
    private let wire: Gated

    /// The wait before the one re-ask after a partial answer. A test passes its own.
    private let wait: @Sendable (TimeInterval) async -> Void

    /// - Parameter reach: **no default.** The compiler names every place a client is built, and
    ///   each one says which network state it relies on. A default of "always online" would be a
    ///   gate that somebody forgets to set, not one that somebody decided against.
    public init(base: URL, tokens: any TokenSource, reach: NetworkReach,
                session: URLSession = Wire.session(),
                wait: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.base = base
        self.tokens = tokens
        self.wire = Gated(reach: reach, session: session)
        self.wait = wait
    }

    public func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        try await send("GET", path, body: nil, as: type)
    }

    /// A GET whose answer may be only part of the full answer, with the API's marks read from it. The
    /// caller shows a partial answer and does not keep it anywhere: if it were kept, it would be
    /// used as the whole answer for as long as the caller keeps its data. A partial answer carries the
    /// one re-ask after `Retry-After` (``Marked/later``).
    public func getMarked<T: Decodable & Sendable>(_ path: String, as type: T.Type) async throws -> Marked<T> {
        try await marked(path, as: type, second: false)
    }

    private func marked<T: Decodable & Sendable>(_ path: String, as type: T.Type,
                                                 second: Bool) async throws -> Marked<T> {
        // The re-ask reads past the URL cache. A partial answer is `no-store`, so none is kept there,
        // but an older whole one could be.
        let (data, http) = try await performResponding(
            "GET", path, payload: nil, cache: second ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy)
        let value: T
        do { value = try RPMJSON.decoder.decode(T.self, from: data) } catch { throw RPMError.decoding(error) }

        let marks = AnswerMarks.of(http)
        guard marks.partial, !second else { return Marked(value: value, partial: marks.partial, later: nil) }

        let wait = self.wait
        let later = Task { () -> Marked<T>? in
            await wait(marks.retryAfter)
            return try? await self.marked(path, as: type, second: true)
        }
        return Marked(value: value, partial: true, later: later)
    }

    public func send<T: Decodable>(
        _ method: String, _ path: String, body: (any Encodable)? = nil, as type: T.Type
    ) async throws -> T {
        let data = try await perform(method, path, body: body)

        // A route that answers 200 with an empty body is not a decoding failure,
        // it is a route with nothing to say. `sendVoid` is the usual way to call
        // one; this method is for callers that want a value back anyway.
        if let empty = EmptyResponse() as? T, data.isEmpty { return empty }

        do {
            return try RPMJSON.decoder.decode(T.self, from: data)
        } catch {
            throw RPMError.decoding(error)
        }
    }

    public func sendVoid(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws {
        _ = try await perform(method, path, body: body)
    }

    /// A request whose refusal is for the **caller** to read.
    ///
    /// Everything else goes through `send`, which turns anything that is not a
    /// success into an error and throws the body away. A playlist write is the one
    /// exception in this app: its refusal is an *answer*, carrying the copy that is
    /// actually stored, and a merge needs that copy and not a sentence about it.
    ///
    /// Only the network itself throws here. A status is a value. A station logo's 404 is
    /// the other case: it means "no logo" and is not a failure.
    ///
    /// - Parameter cache: whether a stored answer may be used. **Every caller states it**,
    ///   because the answers here carry the server's own cache headers and one of them
    ///   (`radio/state`) must be read past the store once per launch.
    public func raw(_ method: String, _ path: String, body: (any Encodable)? = nil,
                    cache: URLRequest.CachePolicy) async throws -> (status: Int, data: Data) {
        let (status, data, _) = try await rawMarked(method, path, body: body, cache: cache)
        return (status, data)
    }

    /// ``raw(_:_:body:cache:)`` with the API's marks on the answer, for a route that may answer in
    /// part or with "still asking" (503 and Retry-After).
    public func rawMarked(_ method: String, _ path: String, body: (any Encodable)? = nil,
                          cache: URLRequest.CachePolicy) async throws -> (status: Int, data: Data, marks: AnswerMarks) {
        guard let url = URL(string: path, relativeTo: base) else {
            throw RPMError.badAddress
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = cache
        request.setValue(AppKey.value, forHTTPHeaderField: AppKey.header)
        request.setValue("rpm", forHTTPHeaderField: EntryIds.header)

        if let token = try await tokens.accessToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do { request.httpBody = try RPMJSON.encoder.encode(body) }
            catch { throw RPMError.decoding(error) }
        }

        let (data, response) = try await wire.fetch(request, method: method)
        return (response.statusCode, data, AnswerMarks.of(response))
    }

    /// Whether the API answers `path` with 200 within `limit` seconds. For a health route, so it is
    /// asked once (``Gated/fetchOnce(_:)``), without a token and past the URL cache: a token refresh
    /// or a stored answer would be part of the answer. **It never throws**: a failure is a no.
    public func answers(_ path: String, within limit: TimeInterval) async -> Bool {
        guard let url = URL(string: path, relativeTo: base) else { return false }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: limit)
        request.httpMethod = "GET"
        request.setValue(AppKey.value, forHTTPHeaderField: AppKey.header)

        guard let (_, http) = try? await wire.fetchOnce(request) else { return false }
        return http.statusCode == 200
    }

    /// A request with the app key and no sign-in token, for a route the API accepts from the app
    /// alone. The token source is never asked, so the request works after a sign-out too. Throws on
    /// a status that is not a success, as ``sendVoid(_:_:body:)`` does.
    public func sendWithoutSignIn(_ method: String, _ path: String) async throws {
        guard let url = URL(string: path, relativeTo: base) else { throw RPMError.badAddress }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.setValue(AppKey.value, forHTTPHeaderField: AppKey.header)
        request.setValue("rpm", forHTTPHeaderField: EntryIds.header)

        let (_, http) = try await wire.fetch(request, method: method)
        guard (200..<300).contains(http.statusCode) else { throw Self.failure(status: http.statusCode) }
    }

    /// Raw bytes, for the routes that answer with an image or a clip and not
    /// with JSON.
    public func data(_ path: String) async throws -> Data {
        try await perform("GET", path, body: nil)
    }

    /// A fetch that carries no credential, for the second request of a two-request read.
    ///
    /// The store signs a URL and the bytes come from S3. A presigned URL is
    /// signed for exactly the request it describes, so an added Authorization
    /// header makes it a different request and S3 refuses it.
    public func unauthenticated<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        let data = try await unauthenticatedData(url)
        do { return try RPMJSON.decoder.decode(T.self, from: data) }
        catch { throw RPMError.decoding(error) }
    }

    /// The same second request, for the routes where the second part is a picture and not
    /// more JSON.
    ///
    /// Nothing is cached at this level. A presigned URL carries its signature in
    /// the query, so it is a different address every time it is signed and a
    /// URL cache could never answer from it. It would only fill up with covers
    /// that will never be asked for again. What keeps a cover off the network
    /// twice is the artwork store's own cache, which is keyed on the album and
    /// its version and not on an address that changes every hour.
    public func unauthenticatedData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, http) = try await wire.fetch(request, method: "GET")

        guard (200..<300).contains(http.statusCode) else {
            throw RPMError.status(http.statusCode)
        }

        return data
    }

    /// Bytes as the body, for the routes that take an image and not JSON (`profile/avatar`,
    /// `profile/banner`). The server reads the type from the bytes; the header is sent so that a
    /// proxy or a log shows the right one.
    public func upload<T: Decodable>(
        _ method: String, _ path: String, bytes: Data, contentType: String, as type: T.Type
    ) async throws -> T {
        let data = try await performResponding(method, path, payload: .bytes(bytes, contentType), cache: .useProtocolCachePolicy).data
        if let empty = EmptyResponse() as? T, data.isEmpty { return empty }

        do {
            return try RPMJSON.decoder.decode(T.self, from: data)
        } catch {
            throw RPMError.decoding(error)
        }
    }

    /// What goes in a request's body.
    private enum Payload {
        case json(any Encodable)
        case bytes(Data, String)
    }

    private func perform(_ method: String, _ path: String, body: (any Encodable)?) async throws -> Data {
        try await performResponding(method, path, body: body).data
    }

    private func performResponding(_ method: String, _ path: String,
                                   body: (any Encodable)?) async throws -> (data: Data, http: HTTPURLResponse) {
        try await performResponding(method, path, payload: body.map(Payload.json), cache: .useProtocolCachePolicy)
    }

    private func performResponding(_ method: String, _ path: String, payload: Payload?,
                                   cache: URLRequest.CachePolicy) async throws -> (data: Data, http: HTTPURLResponse) {
        guard let url = URL(string: path, relativeTo: base) else {
            throw RPMError.badAddress
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = cache
        request.setValue(AppKey.value, forHTTPHeaderField: AppKey.header)

        // This app tells rpm's own ids from MusicBrainz ids and never writes them into MusicBrainz
        // fields (``EntryIds``), so the API may answer with rpm's own records too.
        request.setValue("rpm", forHTTPHeaderField: EntryIds.header)

        // Only when there is one. A header reading "Bearer " is a malformed
        // credential and not an absent one, and the two come back as
        // different errors.
        if let token = try await tokens.accessToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        switch payload {
        case .json(let body):
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do { request.httpBody = try RPMJSON.encoder.encode(body) }
            catch { throw RPMError.decoding(error) }
        case .bytes(let bytes, let type):
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.httpBody = bytes
        case nil:
            break
        }

        let (data, http) = try await wire.fetch(request, method: method)

        guard (200..<300).contains(http.statusCode) else { throw Self.failure(status: http.statusCode) }

        return (data, http)
    }

    /// The error for a status that is not a success, the same for every route. For a caller of
    /// ``raw(_:_:body:cache:)`` that reads some refusals itself and throws the rest.
    public static func failure(status: Int) -> RPMError {
        switch status {
        case 401, 403: return .unauthorized
        case 413, 507: return .quotaExceeded
        case 400..<500: return .refused(status: status, reason: nil)
        default: return .status(status)
        }
    }
}
