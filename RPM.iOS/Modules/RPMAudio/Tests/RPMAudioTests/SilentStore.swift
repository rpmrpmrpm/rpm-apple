import Foundation
import Network
import RPMKit
import RPMLibrary
@testable import RPMAudio

/// A local HTTP server that serves silent audio. It runs on this machine.
///
/// **So that `Player` can be tested end to end.** A fake `StreamSource` that returns
/// `https://example.invalid/…` is enough to check which record comes next. It cannot check
/// playback, because nothing is fetched, decoded or played. This store returns a real
/// address on a real socket, with real bytes. So `TrackFeed` fetches, `StreamedPcm`
/// decodes, the engine plays, and the whole pipeline runs, without any sound.
///
/// Range requests are answered, because a seek asks for one.
final class SilentStore: @unchecked Sendable {

    private let lock = NSLock()
    private var listener: NWListener?
    private var lengths: [String: Double] = [:]
    private var served: [String: (body: Data, headers: [String: String])] = [:]
    private var stalling: [String: Int] = [:]
    private var refusing: [String: Int] = [:]
    private var dropping: [String: Int] = [:]
    private var wholeOnly: Set<String> = []
    private var healthy = true
    private var healthAsks = 0
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var asked: [String] = []

    /// The first byte each request asked for, in order: 0 for a request with no range.
    private(set) var askedFrom: [(rpmId: String, byte: Int)] = []
    private var port: UInt16 = 0

    /// How long each record is. Anything not named here is `fallback` long.
    var fallback: Double = 20

    /// A pause before each answer, so a track change takes about as long as it does on a real
    /// network. On localhost a LOAD round trip takes about a millisecond, so the timing windows
    /// during a connect would never be hit. On a phone talking to a speaker, the round trip
    /// takes hundreds of milliseconds.
    var slowBy: Duration = .zero

    /// Whether rpm's health route answers (``StreamSource/serviceAnswers()``). A test of rpm being
    /// down turns it off; a track that fails while it is on is a track that fails on its own.
    var answersHealth: Bool {
        get { lock.withLock { healthy } }
        set { lock.withLock { healthy = newValue } }
    }

    /// How often the health route was asked.
    var healthAsked: Int { lock.withLock { healthAsks } }

    func healthAnswer() -> Bool {
        lock.withLock {
            healthAsks += 1
            return healthy
        }
    }

    func start() async throws {
        let listener = try NWListener(using: .tcp)
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            Task { await self?.answer(connection) }
        }

        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port { ready.continuation.yield(port.rawValue) }
        }
        listener.start(queue: .global())

        for await said in ready.stream { lock.withLock { port = said }; break }
    }

    func stop() {
        listener?.cancel()
        letStallsGo()
    }

    /// Answers `rpmId` with the first `bytes` of its record and then sends nothing more, with the
    /// connection held open. This is a network that is still connected and carries no data: weak
    /// mobile reception, as the phone sees it.
    func stalls(_ rpmId: String, after bytes: Int) {
        lock.withLock { stalling[rpmId] = bytes }
    }

    /// Answers the next request for `rpmId` with its whole length in the header and only the first
    /// `bytes` of the body, then closes the connection. The phone sees a connection lost part way,
    /// as when reception goes. Later requests are answered normally.
    func drops(_ rpmId: String, after bytes: Int) {
        lock.withLock { dropping[rpmId] = bytes }
    }

    /// Answers every request for `rpmId` with the whole file and 200, also when a range was asked
    /// for, as a server that does not support ranges does.
    func ignoresRanges(_ rpmId: String) {
        lock.withLock { _ = wholeOnly.insert(rpmId) }
    }

    /// Answers `rpmId` normally again after ``refuses(_:with:)`` or ``stalls(_:after:)``. A
    /// connection that is held open stays held until ``letStallsGo()``.
    func servesAgain(_ rpmId: String) {
        lock.withLock {
            _ = refusing.removeValue(forKey: rpmId)
            _ = stalling.removeValue(forKey: rpmId)
        }
    }

    /// Answers `rpmId` with this status and no body, as the store answers an expired address.
    func refuses(_ rpmId: String, with status: Int) {
        lock.withLock { refusing[rpmId] = status }
    }

    /// Ends every connection that ``stalls(_:after:)`` is holding open.
    func letStallsGo() {
        let waking = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { held = [] }
            return held
        }
        for continuation in waking { continuation.resume() }
    }

    func lasts(_ seconds: Double, for rpmId: String) {
        lock.withLock { lengths[rpmId] = seconds }
    }

    /// Answers `rpmId` with these bytes and these extra headers instead of silence, then closes
    /// the connection normally. For a stream that the sender ends early without an error.
    func serves(_ body: Data, for rpmId: String, headers: [String: String]) {
        lock.withLock { served[rpmId] = (body, headers) }
    }

    func address(of rpmId: String) -> URL {
        URL(string: "http://127.0.0.1:\(lock.withLock { port })/\(rpmId).wav")!
    }

    private func answer(_ connection: NWConnection) async {
        guard let head = await read(connection) else { connection.cancel(); return }

        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let request = lines.first, request.hasPrefix("GET ") else { connection.cancel(); return }

        let path = request.dropFirst(4).prefix(while: { $0 != " " })
        let rpmId = String(path.dropFirst().replacingOccurrences(of: ".wav", with: ""))
        lock.withLock { asked.append(rpmId) }

        let waitFor = lock.withLock { slowBy }
        if waitFor > .zero { try? await Task.sleep(for: waitFor) }

        if let status = lock.withLock({ refusing[rpmId] }) {
            await send(connection, Data("HTTP/1.1 \(status) Refused\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            connection.cancel()
            return
        }

        if let (body, extra) = lock.withLock({ served[rpmId] }) {
            var header = "HTTP/1.1 200 OK\r\nContent-Type: audio/aac\r\n"
            for (name, value) in extra { header += "\(name): \(value)\r\n" }
            header += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            await send(connection, Data(header.utf8) + body)
            connection.cancel()
            return
        }

        let seconds = lock.withLock { lengths[rpmId] ?? fallback }
        let whole = SilentRecord.of(seconds: seconds)

        // A seek sends a Range header that starts part way through the record. Only the
        // start offset is read.
        var from = 0
        if let range = lines.first(where: { $0.lowercased().hasPrefix("range:") }),
           let equals = range.firstIndex(of: "="),
           let dash = range.firstIndex(of: "-"), equals < dash {
            from = Int(range[range.index(after: equals)..<dash]) ?? 0
        }

        if lock.withLock({ wholeOnly.contains(rpmId) }) { from = 0 }
        lock.withLock { askedFrom.append((rpmId, from)) }

        let body = whole.suffix(from: min(from, whole.count))

        if let after = lock.withLock({ dropping.removeValue(forKey: rpmId) }) {
            var header = from > 0
                ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(from)-\(whole.count - 1)/\(whole.count)\r\n"
                : "HTTP/1.1 200 OK\r\n"
            header += "Content-Type: audio/wav\r\nAccept-Ranges: bytes\r\nContent-Length: \(body.count)\r\n\r\n"
            // Cancelled a second after the bytes, so the phone has read them all. A cancel straight
            // away throws away what the phone has not read yet, and it would get fewer bytes than
            // the test counts on.
            await send(connection, Data(header.utf8) + body.prefix(after))
            try? await Task.sleep(for: .seconds(1))
            connection.cancel()
            return
        }

        if let after = lock.withLock({ stalling[rpmId] }) {
            var header = "HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\n"
            header += "Content-Length: \(body.count)\r\n\r\n"
            await send(connection, Data(header.utf8) + body.prefix(after))
            await withCheckedContinuation { (go: CheckedContinuation<Void, Never>) in
                lock.withLock { held.append(go) }
            }
            connection.cancel()
            return
        }

        var header = from > 0
            ? "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(from)-\(whole.count - 1)/\(whole.count)\r\n"
            : "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: audio/wav\r\nAccept-Ranges: bytes\r\n"
        header += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"

        await send(connection, Data(header.utf8) + body)
        connection.cancel()
    }

    private func read(_ connection: NWConnection) async -> String? {
        var head = Data()
        while head.range(of: Data("\r\n\r\n".utf8)) == nil, head.count < 8192 {
            let piece: Data? = await withCheckedContinuation { go in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    go.resume(returning: data)
                }
            }
            guard let piece, !piece.isEmpty else { break }
            head += piece
        }
        return head.isEmpty ? nil : String(decoding: head, as: UTF8.self)
    }

    private func send(_ connection: NWConnection, _ data: Data) async {
        await withCheckedContinuation { (go: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in go.resume() })
        }
    }
}

/// Returns the silent store's address for every track, so the player fetches real bytes.
struct SilenceSigned: StreamSource {
    let store: SilentStore

    func stream(_ shelf: CloudShelf, rpmId: String,
                rate: AudioLadder.AskedRate) async throws -> (url: URL, kilobits: Int, kind: StreamKind, life: TimeInterval?) {
        (store.address(of: rpmId), rate.kilobits, .stored, nil)
    }

    func serviceAnswers() async -> Bool { store.healthAnswer() }

    func headClips(_ rpmIds: [String]) async throws -> [String: Data] { [:] }
}

struct AnyShelf: ShelfSource {
    func shelf(of rpmId: String?) -> CloudShelf { .own }
}

/// Nothing downloaded: every track is streamed.
struct NoCopies: PhoneCopies {
    func copy(of rpmId: String) -> PhoneCopy? { nil }
}

/// Tracks that the test marks as downloaded. Each one is a file of silence on disk.
final class Copies: PhoneCopies, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: PhoneCopy] = [:]
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("rpm-copies-\(UUID().uuidString)", isDirectory: true)

    /// Writes silence for a track and marks the track as downloaded.
    func hold(_ rpmId: String, seconds: Double = 20) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(rpmId)
        try SilentRecord.of(seconds: seconds).write(to: file)
        lock.withLock { held[rpmId] = PhoneCopy(file: file, kilobits: 0) }
    }

    func copy(of rpmId: String) -> PhoneCopy? { lock.withLock { held[rpmId] } }
}

/// A network that always reads the same. The offline state is published at once. The settling
/// wait belongs to `NetworkReach` and is tested there, not here.
struct FixedLine: PathWatcher {
    let reading: Reach

    func readings() -> AsyncStream<Reach> {
        AsyncStream { $0.yield(reading) }
    }

    /// A reach that says the phone is offline, once it has settled.
    static func offline() async -> NetworkReach {
        let reach = NetworkReach(watching: FixedLine(reading: .away), settling: .zero, probe: Answers(answered: false))
        reach.begin()
        for _ in 0..<100 where reach.now.isOnline { try? await Task.sleep(for: .milliseconds(10)) }
        return reach
    }
}
