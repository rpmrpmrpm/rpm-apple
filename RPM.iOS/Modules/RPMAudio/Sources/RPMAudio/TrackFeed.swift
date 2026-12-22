import Foundation
import RPMKit
import os

/// A track's bytes, read from the network or from the phone's own disk, and passed to a
/// decoder.
///
/// **It uses a delegate and not `bytes(for:)`.** The async byte sequence gives one
/// `UInt8` at a time, and a four minute track at 320 kbit/s is about ten million of
/// them. That works, but it spends about a tenth of a second of CPU copying bytes into a
/// buffer that the system already had in one piece. `didReceive` gives whatever data
/// arrived, which is the form the decoder wants.
public final class TrackFeed: NSObject, @unchecked Sendable {
    private static let log = Logger(subsystem: "com.rpm.player", category: "audio")

    /// Why a feed stopped, as the code that saw it reports it. Each case is a fact, not a guess about
    /// the cause: the player decides what a fact means (see `Recovery`).
    public enum Trouble: Error, Equatable {
        /// The store answered with an error instead of a track. An expired signature gives
        /// a 403, which looks the same.
        case refused(Int)

        /// The connection failed, with the system's own code: it could not be made, it timed out,
        /// or it was lost part way. Nothing here says whether the network or the store is at fault.
        case lost(URLError.Code)

        /// The bytes arrived and the decoder would not take them, or the copy on the phone could
        /// not be read. More bytes of the same file will not help.
        case unreadable

        /// The connection stayed open and no bytes came while the sound needed them, so the player
        /// cut it short (``stalled()``).
        case stalled

        /// The bytes are a format this device does not decode, for example E-AC-3 in an `.m4a`
        /// (``StreamedPcm/Trouble/notDecodedHere``). The download stops at the header. It is not
        /// a fault of the network or the store: the player asks for the track's AAC copy.
        case notDecodedHere
    }

    /// The trouble to record when the decoder refused a piece of the bytes.
    private static func trouble(of error: any Error) -> Trouble {
        (error as? StreamedPcm.Trouble) == .notDecodedHere ? .notDecodedHere : .unreadable
    }

    /// The decoded audio. It is available at once, so the engine can be given it before
    /// the first byte arrives. It answers nil until it has a header, and the engine
    /// expects that.
    public let pcm = StreamedPcm()

    private let gate = NSLock()

    /// The address being read. Kept so a seek can request it again from another byte.
    private var url: URL?

    /// The copy on this phone that is read instead of the network, when there is one. Set
    /// only by ``start(file:)``, so a feed uses one source for its whole life and a seek
    /// reads from the same place as the start.
    private var file: URL?

    /// The read of ``file`` that is running. It is an object and not a flag, for the same
    /// reason as ``task``: a seek starts a second read before the first one notices it
    /// was replaced, and only the object identity says which bytes belong to which read.
    private var reading: FileRead?

    /// Held by a read while it checks that it is still the current read and passes its piece
    /// on, and by a seek during the swap and the jump. Without it a seek can happen between
    /// those two steps, and a piece from the old position is parsed as the first piece of
    /// the new position.
    private let pouring = NSLock()

    /// Whether the bytes are a stored object or an encode in progress. Set when the read
    /// starts, because it belongs to the address and not to a seek.
    private var kind: StreamKind = .stored
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var failure: Trouble?

    /// The connection was lost part way, with the system's code, and the decoder's stream was left
    /// open (see ``broken``). Nil while a request runs, and once the stream has ended.
    private var lostAt: URLError.Code?

    /// The byte the running request must begin with when it continues a broken stream
    /// (``Resume/theRest(_:)``). Its answer is checked against it. Nil for every other request.
    private var restFrom: Int?

    /// How many bytes the current request has received. A buffering indicator can use it,
    /// and it shows whether a stall is in the network or in the decoder.
    public private(set) var received = 0

    /// The byte offset where the running request was asked to start.
    private var began = 0

    /// When the running request was sent, and when its last bytes arrived. Together they say how
    /// long the connection has been quiet (``quiet(at:)``). One clock read per piece of data, under
    /// the lock that piece already takes.
    private var askedAt: ContinuousClock.Instant?
    private var lastBytes: ContinuousClock.Instant?

    /// How far into the **file** the download has reached, in bytes.
    ///
    /// This is not the same as ``received``, which counts only this request's bytes. A
    /// request with a range starts part way into the file, and a count that started at zero
    /// would look like the download had gone backwards. Compare a byte offset against this
    /// value.
    public var reached: Int { gate.withLock { began + received } }

    /// Whether the store has sent everything it is going to send.
    public private(set) var complete = false

    public override init() { super.init() }

    /// **How a request asks for the part of the record it wants.**
    ///
    /// There are three ways, and the source of the bytes decides which one is allowed, not
    /// the caller. An object in the store can be addressed by byte, so a jump is a range
    /// request. A rendition that is encoded while it is sent has no bytes to take a range
    /// from, because they do not exist yet. For that a jump is a second, and the encoder,
    /// which holds the whole record, starts again from there.
    ///
    /// **The byte case carries the whole landing**: the byte, its second, and whether the
    /// byte is known or estimated. The byte is what the store is asked for. The second is what
    /// everything after it measures against: where a join lands, and whether a stream that
    /// stopped had reached the end of the record. If the landing second were missing, every
    /// seek would make the record look as if it ended half way through. Whether it is known
    /// decides whether the decoder can go on mapping packets after the jump.
    enum Resume: Equatable {
        case theTop
        case theByte(StreamedPcm.Landing)
        case theSecond(Double)

        /// The rest of a stored object after a broken connection, from the first byte that did not
        /// arrive. **No jump is announced**: the bytes go on exactly where the last ones stopped,
        /// so the parser and the decoder carry on as if the connection had never broken.
        case theRest(Int)

        /// The address to request. For a range it is the same address. For a live seek it is
        /// the same address with the second added to its existing query. A signed URL
        /// already has a query, and removing it would remove the signature.
        func address(of url: URL) -> URL {
            guard case .theSecond(let seconds) = self,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return url }

            // Written with a decimal point whatever the phone's locale is, because the server
            // parses it with its own culture. "94,5" parsed as 945 would seek past the end
            // of the record.
            let said = String(format: "%g", max(0, seconds))

            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "from", value: said)]

            return parts.url ?? url
        }

        /// The range header value. Only the byte case has one.
        var range: String? {
            switch self {
            case .theByte(let landing): return landing.byte > 0 ? "bytes=\(landing.byte)-" : nil
            case .theRest(let byte): return "bytes=\(byte)-"
            case .theTop, .theSecond: return nil
            }
        }

        /// Tells the decoder where the next byte to arrive belongs in the record. The top
        /// needs nothing. A byte of the file and a second of a live encode are different
        /// jumps: after a byte, the decoder can go on mapping the file's packets.
        func announce(to pcm: StreamedPcm) {
            switch self {
            case .theTop: break
            case .theByte(let landing): if landing.byte > 0 { pcm.expectAJump(to: landing) }
            case .theSecond(let second): pcm.expectAJump(landingAt: max(0, second))
            case .theRest: break
            }
        }

        /// The byte offset in the object where the request begins. It is zero for anything
        /// that is not a byte range: the bytes of a live encode are counted from the first
        /// byte it produced.
        var began: Int {
            switch self {
            case .theByte(let landing): return max(0, Int(landing.byte))
            case .theRest(let byte): return byte
            case .theTop, .theSecond: return 0
            }
        }

        /// The byte the answer must begin with, for a request that continues a broken stream.
        var continues: Int? {
            guard case .theRest(let byte) = self else { return nil }
            return byte
        }
    }

    /// How long a request may go without bytes before the system ends it with a time-out.
    ///
    /// Eight seconds for a stored object, as Media3's `DefaultHttpDataSource` uses for its connect
    /// and read time-outs: a connection that carries nothing for that long is broken, and the feed
    /// is continued with a new one while the sound plays on (``broken``). A live encode gets
    /// twenty, because the encoder starts before its first byte is ready.
    static func idleLimit(_ kind: StreamKind) -> TimeInterval {
        switch kind {
        case .stored: return 8
        case .live: return 20
        }
    }

    /// Whether the current request has received any bytes. A try that got bytes worked, and the
    /// player gives the record a fresh count of tries for it (`Retries.progressed`).
    public var gotBytes: Bool { gate.withLock { received > 0 } }

    /// Whether this feed reads from an address on the network, and not from a copy on this
    /// device. A seek or a reconnect asks that address again.
    public var readsTheNetwork: Bool { gate.withLock { file == nil && url != nil } }

    /// Starts reading the record from the beginning. Returns as soon as the request is
    /// sent. The bytes arrive later, and the decoder is what callers wait for.
    ///
    /// **A stream read from the network only goes forwards**, so a seek needs a new
    /// request. That is ``moveTo(_:)``. Both go through ``open(_:_:)``, so the way a jump
    /// is requested always matches the kind of stream.
    ///
    /// - Parameter kind: whether these bytes are a stored object or an encode in progress.
    ///   Required, with no default: it decides what a seek does, and a wrong value makes
    ///   the position indicator move while the music does not.
    public func start(_ url: URL, kind: StreamKind) {
        gate.withLock { self.kind = kind }
        open(url, .theTop)
    }

    /// Starts reading a record that is on this phone. Nothing is signed or fetched, so it
    /// plays whatever the state of the network is.
    ///
    /// **The same decoder, fed in the same way.** The bytes go through ``StreamedPcm``
    /// exactly as the network's bytes do. A downloaded record and a streamed record differ
    /// only in where the bytes come from. The engine, the look-ahead, the seek and the
    /// ending are the same code.
    public func start(file: URL) {
        gate.withLock {
            self.kind = .stored
            self.file = file
        }
        read(file, .theTop)
    }

    private func open(_ url: URL, _ resume: Resume) {
        var request = URLRequest(url: resume.address(of: url))
        request.timeoutInterval = Self.idleLimit(gate.withLock { kind })
        if let range = resume.range { request.setValue(range, forHTTPHeaderField: "Range") }

        let settings = URLSessionConfiguration.default
        TestProxy.apply(to: settings)
        let session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)

        // **The new request is set as current before the old one is cancelled. The order
        // matters.** A cancel is asynchronous: data that was already on the wire still
        // arrives afterwards, and until the swap those bytes look like the expected ones.
        // See ``stillPulling(_:)``.
        let (was, itsSession) = gate.withLock { () -> (URLSessionDataTask?, URLSession?) in
            let old = (self.task, self.session)

            self.url = url
            self.session = session
            self.task = task
            self.began = resume.began
            self.received = 0
            self.complete = false
            self.failure = nil
            self.lostAt = nil
            self.restFrom = resume.continues
            self.askedAt = .now
            self.lastBytes = nil

            return old
        }

        was?.cancel()
        itsSession?.invalidateAndCancel()

        // **The parser must be told about every jump, however it was requested.** It is told
        // here and not by the caller, because this is the one place that is after the old
        // request stopped counting and before the first byte of the new one. If it were told
        // earlier, the last bytes of the old request would be read as the first bytes of the
        // new one, and they decode to nothing.
        resume.announce(to: pcm)

        task.resume()
    }

    /// Why it stopped, if it stopped with an error. Nil while it is running and nil when it
    /// finished normally.
    public var trouble: Trouble? { gate.withLock { failure } }

    /// Asks the store for the same track from a different second.
    ///
    /// **This is a new request, because a stream cannot be rewound.** The decoder says
    /// which byte holds that second, the request carries a range, and the decoder is told
    /// to expect bytes from another place in the file. Returns the second it will actually
    /// land on, which is the start of a packet and not exactly the requested number. Returns
    /// nil for a stream that cannot be seeked.
    ///
    /// **The second returned is what the position bar and the lyrics show**, so the byte must
    /// begin at that second. For a packet the decoder has already parsed it does; see
    /// ``StreamedPcm/byteToHear(_:)``. Past the parsed part of a FLAC, or of an MP3 with no
    /// table of contents, the byte is the parser's estimate, and the music can start some
    /// seconds away from the second returned.
    public func moveTo(_ seconds: Double) -> Double? {
        let (url, file, kind) = gate.withLock { (self.url, self.file, self.kind) }

        // A copy on the phone is byte-addressable, the same as an object in the store.
        if let file {
            guard let landing = pcm.byteToHear(seconds) else { return nil }
            read(file, .theByte(landing))
            return landing.second
        }

        guard let url else { return nil }

        switch kind {
        case .live:
            // The parser is not asked for a byte, and it could not answer: it has only seen an
            // encode that started where the last request said, and only the encoder holds
            // the whole record. So the second goes to the encoder unchanged. The result is
            // exact and not an estimate, even for a second the download has not reached yet,
            // which a range read of a file that is still being written cannot do.
            let landing = max(0, seconds)
            open(url, .theSecond(landing))
            return landing

        case .stored:
            guard let landing = pcm.byteToHear(seconds) else { return nil }

            open(url, .theByte(landing))

            return landing.second
        }
    }

    /// How long the network request has gone without bytes: since the last piece arrived, or since
    /// it was sent when none has. Nil when there is nothing to wait for: a copy on the phone, a
    /// request that finished, or one that already failed.
    public func quiet(at now: ContinuousClock.Instant) -> Duration? {
        gate.withLock {
            guard file == nil, url != nil, !complete, failure == nil, lostAt == nil,
                  let since = lastBytes ?? askedAt
            else { return nil }
            return since.duration(to: now)
        }
    }

    /// The connection is open and carries nothing while the sound needs it. The request is cut
    /// short and the decoder's stream ends with ``Ending/Why/theBytesStalled``, so the player decides
    /// what to do now instead of waiting for the request's own timeout.
    ///
    /// Does nothing for a copy on the phone, or for a request that already ended.
    public func stalled() {
        let task = gate.withLock { () -> URLSessionDataTask? in
            guard file == nil, !complete, failure == nil, lostAt == nil else { return nil }
            failure = .stalled
            return self.task
        }
        task?.cancel()
    }

    /// The connection was lost part way through a stored object, and the decoder's stream is still
    /// open: what arrived plays on, and ``reconnect()`` asks for the rest. Nil while a request runs,
    /// for a stream that ended, and for a copy on the phone.
    ///
    /// **Only a stored object read from the network, once its header has arrived.** A live encode
    /// cannot be continued from a byte, and a request that broke before the header is a start that
    /// failed, which the player is waiting to hear about. Those end the stream.
    public var broken: Trouble? { gate.withLock { lostAt.map { .lost($0) } } }

    /// Asks for the rest of a broken stream, from the first byte that did not arrive, at the same
    /// address. Does nothing unless the stream is ``broken``: a seek or a stop since then has
    /// already decided what the feed reads.
    public func reconnect() {
        let rest = gate.withLock { () -> (URL, Int)? in
            guard lostAt != nil, file == nil, let url else { return nil }
            return (url, began + received)
        }
        guard let (url, from) = rest else { return }
        open(url, .theRest(from))
    }

    /// Ends a broken stream with the reason of the break, so the player decides as for any
    /// connection that was lost (``Ending/Why/theBytesStopped``). Does nothing unless the stream is
    /// ``broken``.
    public func giveUp() {
        let lost = gate.withLock { () -> Trouble? in
            guard let code = lostAt else { return nil }
            lostAt = nil
            failure = .lost(code)
            return failure
        }
        if lost != nil { pcm.finish(.theBytesStopped) }
    }

    public func stop() {
        // A broken stream has no request left to report that it ended, so it is ended here.
        let wasBroken = gate.withLock { () -> Bool in
            defer { lostAt = nil }
            return lostAt != nil
        }
        if wasBroken { pcm.finish(.itWasPutDown) }

        let (task, session, reading) = gate.withLock { (self.task, self.session, self.reading) }

        task?.cancel()
        session?.invalidateAndCancel()

        // Like the task, the read stays as the current one. It notices it was put down and
        // tells the decoder before it exits.
        reading?.putDown()

        // **The task is kept.** It identifies which callbacks belong to the stream, and this
        // task's callbacks still belong to it: a request that was stopped is a stream that
        // ended, and the decoder is told so. The task stops being the current one only when
        // a new task replaces it.
        gate.withLock { self.session = nil }
    }

    /// Whether a callback belongs to the request being pulled now.
    ///
    /// **A cancel is asynchronous.** Data that was already on the wire when the seek was
    /// requested arrives after the ranged request has started. It is the start of the
    /// record, so if it reached the parser it would be bytes from the wrong place marked
    /// with the discontinuity that was meant for the range. Its *ending* is worse: `finish`
    /// on a stream that was just pointed somewhere else says the record is over. The pump
    /// then finds a source with no data and none coming, and the record is removed from the
    /// player a few seconds in.
    ///
    /// The answer comes from comparing the task and not from a flag, because the comparison
    /// is true whenever it is asked and does not depend on which dispatcher turn it runs in.
    private func stillPulling(_ task: URLSessionTask) -> Bool {
        gate.withLock { self.task === task }
    }

    deinit { stop() }

    // ── a copy on the phone ──

    /// How many bytes of a file are given to the decoder at a time. The pieces from the
    /// network are about this size, so the parser sees the same piece sizes for both.
    static let filePiece = 256 * 1024

    /// One pass over a file, from a byte offset to the end, or until it is put down.
    final class FileRead: @unchecked Sendable {
        private let lock = NSLock()
        private var down = false

        func putDown() { lock.withLock { down = true } }
        var isDown: Bool { lock.withLock { down } }
    }

    /// Reads a copy on the phone into the decoder, from where `resume` says.
    ///
    /// **First the swap, then the jump, then the read.** ``open(_:_:)`` uses the same order
    /// for the same reason: the old read may still be between two pieces, and until the
    /// swap its next piece looks like a piece of the new read.
    private func read(_ file: URL, _ resume: Resume) {
        let mine = FileRead()

        pouring.lock()
        let was = gate.withLock { () -> FileRead? in
            let old = self.reading
            self.reading = mine
            self.began = resume.began
            self.received = 0
            self.complete = false
            self.failure = nil
            return old
        }

        was?.putDown()

        resume.announce(to: pcm)
        pouring.unlock()

        let from = UInt64(resume.began)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.pour(file, from: from, as: mine)
        }
    }

    /// Whether a read is still the one this feed wants.
    private func stillReading(_ read: FileRead) -> Bool {
        gate.withLock { self.reading === read }
    }

    /// The read itself, on a worker queue. It ends the decoder's stream with whichever of the
    /// three endings happened, as the network delegate does.
    private func pour(_ file: URL, from: UInt64, as read: FileRead) {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            Self.log.error("the copy on the phone would not open: \(file.lastPathComponent, privacy: .public)")
            end(read, .theBytesStopped, failing: true)
            return
        }
        defer { try? handle.close() }

        do { try handle.seek(toOffset: from) }
        catch { end(read, .theBytesStopped, failing: true); return }

        while true {
            // Replaced by a seek: the new read now owns the decoder.
            guard stillReading(read) else { return }

            // Stopped while still this feed's current read: the stream ended.
            if read.isDown { end(read, .itWasPutDown, failing: false); return }

            let piece: Data
            do { piece = try handle.read(upToCount: Self.filePiece) ?? Data() }
            catch { end(read, .theBytesStopped, failing: true); return }

            if piece.isEmpty { end(read, .theFileRanOut, failing: false); return }

            let fed: Bool = pouring.withLock {
                guard stillReading(read) else { return false }
                gate.withLock { received += piece.count }

                do { try pcm.take(piece); return true }
                catch {
                    Self.log.error("the copy on the phone is unreadable after \(self.received) bytes")
                    gate.withLock { failure = Self.trouble(of: error) }
                    pcm.finish(.theBytesWouldNotParse)
                    return false
                }
            }
            guard fed else { return }
        }
    }

    /// Ends the decoder's stream, **if this read still owns it**. It uses the same lock as
    /// the swap in a seek, so an old read that reaches the end of the file cannot mark the
    /// new read's stream as over.
    private func end(_ read: FileRead, _ why: Ending.Why, failing: Bool) {
        pouring.withLock {
            guard stillReading(read) else { return }
            gate.withLock {
                if failing { failure = .unreadable }
                complete = !failing && why == .theFileRanOut
            }
            pcm.finish(why)
        }
    }
}

extension TrackFeed: URLSessionDataDelegate {
    /// A computer on the home network presents a self-signed certificate made from its own key.
    /// ``PeerPins`` checks it against the key the computer advertised. Every other host gets
    /// the system's normal check, so the phone, which pins nothing, is not affected.
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = PeerPins.shared.answer(challenge)
        completionHandler(disposition, credential)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                           didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard stillPulling(dataTask) else {
            completionHandler(.cancel)
            return
        }

        guard let http = response as? HTTPURLResponse else {
            completionHandler(.allow)
            return
        }

        // 206 is the answer to a range request and is as valid as 200.
        guard (200...299).contains(http.statusCode) else {
            gate.withLock { failure = .refused(http.statusCode) }
            pcm.finish(.theStoreRefused(http.statusCode))
            completionHandler(.cancel)
            return
        }

        // **A continuation must be the rest of the same file**: 206, from the byte that was asked
        // for. A server that ignored the range answers 200 with the whole file, and those bytes
        // appended to the middle of the stream would play the start of the record again.
        if let from = gate.withLock({ restFrom }), !Self.isTheRest(http, from: from) {
            gate.withLock { failure = .refused(http.statusCode) }
            pcm.finish(.theStoreRefused(http.statusCode))
            completionHandler(.cancel)
            return
        }

        // A record encoded while it is sent has no length of its own, so the transcoder states
        // it in this header. Without it, a stream the encoder ended early looks like the end of
        // the record. `Double` reads a decimal point whatever the phone's locale is.
        if let said = http.value(forHTTPHeaderField: Self.lengthHeader),
           let seconds = Double(said), seconds > 0 {
            pcm.statesItsLength(seconds)
        }

        completionHandler(.allow)
    }

    /// The header a live encode states the whole record's length in, in seconds.
    static let lengthHeader = "X-RPM-Duration"

    /// Whether an answer is the part of the file that starts at `from`: 206 with a `Content-Range`
    /// of `bytes from-…`.
    static func isTheRest(_ http: HTTPURLResponse, from: Int) -> Bool {
        guard http.statusCode == 206,
              let range = http.value(forHTTPHeaderField: "Content-Range")?.lowercased(),
              range.hasPrefix("bytes ")
        else { return false }
        return range.dropFirst(6).prefix(while: { $0 != "-" }) == Substring(String(from))
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                           didReceive data: Data) {
        guard stillPulling(dataTask) else { return }

        gate.withLock {
            received += data.count
            lastBytes = .now
        }

        do { try pcm.take(data) }
        catch {
            // The bytes cannot be opened by this phone. More data will not help, so the
            // download stops instead of downloading the rest.
            Self.log.error("stream unreadable after \(self.received) bytes")
            gate.withLock { failure = Self.trouble(of: error) }
            pcm.finish(.theBytesWouldNotParse)
            dataTask.cancel()
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           didCompleteWithError error: (any Error)?) {
        guard stillPulling(task) else { return }

        // **A cancellation is not a fault.** It is the normal end of every track that was
        // skipped, and recording it as trouble would show an error every time the user
        // pressed next.
        let cancelled = (error as? URLError)?.code == .cancelled

        // **Whatever arrived is still worth decoding**, so the decoder is told that the stream is
        // over and the data is kept. **It is also told which ending this is.** A socket that closed
        // half way through a record must not look like a record that finished, or the queue would
        // move on to the next song.
        //
        // **A reason already given stands.** A refusal and a decoder that would not take the bytes
        // cancel the request after telling the decoder why. That cancel reaches here, and reading
        // it as a record put down on purpose would end the stream with nothing said and nothing
        // tried again.
        //
        // **A stored object that broke after its header is not ended at all** (``broken``): the
        // player asks for the rest, and the sound plays on from what arrived in the meantime.
        let started = pcm.ready
        let why = gate.withLock { () -> Ending.Why? in
            switch failure {
            case .stalled?:
                return .theBytesStalled
            case .some:
                return nil
            case nil:
                if let error, !cancelled {
                    let code = (error as? URLError)?.code ?? .unknown
                    if started, file == nil, kind == .stored {
                        lostAt = code
                        return nil
                    }
                    failure = .lost(code)
                    return .theBytesStopped
                }
                // Nothing more is coming, also after a cancel: ``quiet(at:)`` must not count it.
                complete = true
                return cancelled ? .itWasPutDown : .theFileRanOut
            }
        }
        if let why { pcm.finish(why) }

        // **The session is ended with its request.** Each session carries one request, and a
        // session holds its delegate, which is this feed, until it is invalidated. A session
        // left open after its last byte keeps the feed and its decoder alive for as long as
        // the app runs. A seek after this opens a new session, so nothing is lost.
        gate.withLock { if self.session === session { self.session = nil } }
        session.finishTasksAndInvalidate()
    }
}
