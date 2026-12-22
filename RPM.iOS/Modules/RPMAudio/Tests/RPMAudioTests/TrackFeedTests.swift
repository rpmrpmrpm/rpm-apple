import Foundation
import Testing
@testable import RPMAudio

/// The whole chain, with nothing mocked: bytes arrive, become PCM, and become sound.
///
/// The fixture is read through `URLSession`, not from the disk, because the delegate is what
/// is under test. The bytes arrive in whatever pieces the session gives, as they do from the
/// store.
@Suite("Bytes off a URL, all the way to the needle", .serialized)
struct TrackFeedTests {

    private func toneUrl() throws -> URL {
        try #require(Bundle.module.url(forResource: "Fixtures/tone", withExtension: "m4a"))
    }

    /// Polls until the condition is true, or gives up. A feed is asynchronous, so a fixed sleep
    /// is either too short (flaky) or too long (slow).
    private func until(_ what: String, _ ready: @Sendable () -> Bool) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("gave up waiting: \(what)")
    }

    @Test func aTrackArrivesAndBecomesSomethingToPlay() async throws {
        let feed = TrackFeed()
        feed.start(try toneUrl(), kind: .stored)

        try await until("the header to arrive") { feed.pcm.ready }

        #expect(feed.pcm.format?.sampleRate == 44100)
        #expect(feed.trouble == nil)

        try await until("the stream to finish") { feed.complete }
        #expect(feed.received > 20_000)

        feed.stop()
    }

    /// A copy on the phone uses the same decoder, and nothing is fetched.
    @Test func aCopyOnThePhoneArrivesWhole() async throws {
        let feed = TrackFeed()
        feed.start(file: try toneUrl())

        try await until("the header to arrive") { feed.pcm.ready }
        try await until("the file to be read") { feed.complete }

        #expect(feed.pcm.format?.sampleRate == 44100)
        #expect(feed.trouble == nil)
        #expect(feed.pcm.ending.why == .theFileRanOut)
        feed.stop()
    }

    /// A seek in a phone copy reads from another byte offset, and the read lands on the target.
    @Test func aCopyOnThePhoneCanBeMovedThrough() async throws {
        let feed = TrackFeed()
        feed.start(file: try toneUrl())
        try await until("the header to arrive") { feed.pcm.ready }
        try await until("the file to be read") { feed.complete }

        let landed = try #require(feed.moveTo(1.5))
        #expect(abs(landed - 1.5) < 0.1)

        try await until("the rest of the file to be read") { feed.complete }
        #expect(feed.trouble == nil)
        #expect(feed.reached > feed.received, "the read did not begin part way into the file")
        feed.stop()
    }

    /// Stopping a phone copy's read is normal when a track is skipped. It is not an error.
    @Test func stoppingACopyIsNotTrouble() async throws {
        let feed = TrackFeed()
        feed.start(file: try toneUrl())
        try await until("the header to arrive") { feed.pcm.ready }

        feed.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(feed.trouble == nil)
    }

    @Test func itPlays() async throws {
        let feed = TrackFeed()
        feed.start(try toneUrl(), kind: .stored)
        try await until("the header to arrive") { feed.pcm.ready }

        let engine = PcmEngine(normalize: NormalizeContext())
        try engine.play(feed.pcm, loudness: .unmeasured, because: .somebodyAskedForIt)

        try await until("the needle to move") { engine.position > 0.2 }
        let early = engine.position

        try await Task.sleep(for: .milliseconds(500))
        #expect(engine.position > early)

        engine.stop()
        feed.stop()
    }

    /// The store answers an expired signature with HTTP 403. This must be reported as a
    /// refusal, not confused with a slow track.
    @Test func anAddressThatIsRefusedSaysSo() async throws {
        let feed = TrackFeed()
        feed.start(try #require(URL(string: "https://api.rpmrpmrpm.com/cloud/stream/nothing-here")),
                   kind: .stored)

        try await until("the refusal") { feed.trouble != nil }

        guard case .refused = feed.trouble else {
            Issue.record("expected a refusal, got \(String(describing: feed.trouble))")
            return
        }
        feed.stop()
    }

    /// **Pressing next is not an error.** Every skipped track ends this way. If the feed
    /// recorded it as trouble, the screen would show an error each time.
    @Test func stoppingItIsNotTrouble() async throws {
        let feed = TrackFeed()
        feed.start(try toneUrl(), kind: .stored)
        try await until("something to arrive") { feed.received > 0 }

        feed.stop()
        try await Task.sleep(for: .milliseconds(200))

        #expect(feed.trouble == nil)
    }

    /// **A feed that has read everything can be freed without being stopped.** Its session holds
    /// it as the delegate. A session left open after the last byte would keep the feed and its
    /// decoder for as long as the app runs.
    @Test func aFeedThatHasReadEverythingCanBeFreed() async throws {
        let watch = WeakFeed()

        do {
            let feed = TrackFeed()
            watch.feed = feed
            feed.start(try toneUrl(), kind: .stored)
            try await until("the stream to finish") { feed.complete }
        }

        try await until("the feed to be freed") { watch.feed == nil }
    }
}

/// Holds a feed without keeping it alive, so a test can see when it is freed.
private final class WeakFeed: @unchecked Sendable {
    weak var feed: TrackFeed?
}

/// Seeking in a stream that is only read forwards.
@Suite("A seek is a new request", .serialized)
struct SeekTests {

    private func toneUrl() throws -> URL {
        try #require(Bundle.module.url(forResource: "Fixtures/tone", withExtension: "m4a"))
    }

    private func ready(_ feed: TrackFeed) async throws {
        for _ in 0..<100 where !feed.pcm.ready {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func nothingCanBeSeekedBeforeTheHeaderHasArrived() {
        #expect(StreamedPcm().byteToHear(1) == nil)
        #expect(TrackFeed().moveTo(1) == nil)
    }

    /// The byte offset grows with the time. The start of the file is not the start of the
    /// audio, because a header comes first.
    @Test func aLaterSecondIsALaterByte() async throws {
        let feed = TrackFeed()
        feed.start(try toneUrl(), kind: .stored)
        try await ready(feed)

        let start = try #require(feed.pcm.byteToHear(0))
        let later = try #require(feed.pcm.byteToHear(2))

        #expect(later.byte > start.byte)
        #expect(start.byte > 0, "the audio does not begin at byte nought")

        feed.stop()
    }

    /// **The second it lands on is not exactly the one asked for.** It is short by two amounts.
    /// First, a seek goes to the start of a packet, and a packet is 1024 frames. Second, the time
    /// returned counts the music only, while the packet index also counts the encoder's priming.
    /// See `PrimingTests`.
    @Test func itLandsOnAPacketRatherThanOnTheNumberAskedFor() async throws {
        let feed = TrackFeed()
        feed.start(try toneUrl(), kind: .stored)
        try await ready(feed)

        let asked = 1.5
        let landing = try #require(feed.pcm.byteToHear(asked))

        // One packet, plus AAC's 2112 frames of priming.
        let most = (1024.0 + 2112.0) / 44100.0

        #expect(landing.second <= asked)
        #expect(asked - landing.second < most, "landed \(asked - landing.second)s short")

        feed.stop()
    }

    /// **Playing is not the same as playing the right thing.** A byte offset that lands inside
    /// the container's own bookkeeping decodes to noise or to nothing. The position still moves
    /// either way.
    ///
    /// This test feeds the bytes by hand, not through the feed, because **a `file://` URL ignores
    /// a Range header.** The session returns the whole file from the start. The parser then reads
    /// it as if it were the requested range, and the decoder fails with `bada`. This behaves like
    /// a store that does not support ranges. The feed's own range handling is checked against the
    /// real store, which does support them.
    @Test func whatComesBackAfterAJumpIsStillTheRecording() async throws {
        let bytes = try Data(contentsOf: try toneUrl())
        let source = StreamedPcm()

        try source.take(bytes)
        while try source.read() != nil {}

        let landing = try #require(source.byteToHear(1.5))

        source.expectAJump(to: landing)
        try source.take(bytes[Int(landing.byte)...])
        source.finish(.theFileRanOut)

        var peak: Float = 0
        var frames = 0
        while let buffer = try source.read() {
            frames += Int(buffer.frameLength)
            guard let samples = buffer.floatChannelData?[0] else { continue }
            for at in 0..<Int(buffer.frameLength) { peak = max(peak, abs(samples[at])) }
        }

        // A second and a half of a three second tone, give or take a packet.
        #expect(frames > 44100, "only \(frames) frames came back after the jump")
        #expect(peak > 0.2 && peak <= 1.0, "it decoded, but not to a tone: peak \(peak)")
    }

    /// Playback continues from the seek point, not from the start of the file.
    ///
    /// Fed by hand for the reason above: a `file://` URL does not answer range requests. This
    /// drives the engine the way the feed would if the store were the source. The store's own
    /// range support is checked against the live store.
    @Test func theNeedleCarriesOnFromWhereItWasSent() async throws {
        let bytes = try Data(contentsOf: try toneUrl())

        let first = StreamedPcm()
        try first.take(bytes)
        first.finish(.theFileRanOut)

        let landing = try #require(first.byteToHear(2.0))

        let after = StreamedPcm()
        try after.take(bytes.prefix(Int(landing.byte)))
        after.expectAJump(to: landing)
        try after.take(bytes[Int(landing.byte)...])
        after.finish(.theFileRanOut)

        let engine = PcmEngine(normalize: NormalizeContext())
        try engine.play(after, from: landing.second, loudness: .unmeasured, because: .somebodyAskedForIt)

        #expect(engine.position >= landing.second)
        #expect(engine.position < landing.second + 0.5)

        // Waited for, not slept for: on a busy machine the engine's first render can come later
        // than any fixed wait, and the test is about whether it moves, not how soon.
        let deadline = ContinuousClock.now + .seconds(5)
        while engine.position <= landing.second, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(engine.position > landing.second, "it did not carry on after the jump")

        engine.stop()
    }

    // ── a record encoded while it is sent ──

    /// The fixture is ADTS, as a live encode is, and is 2.13 seconds long.
    private func adts() throws -> Data {
        try Data(contentsOf: try #require(
            Bundle.module.url(forResource: "Fixtures/high-he", withExtension: "aac")))
    }

    /// Reads a live stream from the silent store until the connection has closed and everything
    /// that arrived is decoded, and returns how it ended.
    private func ending(of body: Data, stating length: String?) async throws -> Ending {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }

        store.serves(body, for: "live", headers: length.map { [TrackFeed.lengthHeader: $0] } ?? [:])

        let feed = TrackFeed()
        feed.start(store.address(of: "live"), kind: .live)
        for _ in 0..<100 where !feed.complete { try await Task.sleep(for: .milliseconds(50)) }
        try #require(feed.complete, "the stream did not close")

        while try feed.pcm.read() != nil {}
        #expect(feed.pcm.drained)
        return feed.pcm.ending
    }

    /// **The encoder can close the stream cleanly when it fails part way.** The connection then
    /// ends with no error, exactly as at the end of the record. Only the length the encoder
    /// stated beside the stream shows that the record is not over.
    @Test func aLiveStreamThatClosesShortOfItsStatedLengthDidNotReachItsEnd() async throws {
        let ended = try await ending(of: try adts(), stating: "10")

        #expect(ended.why == .theFileRanOut)
        #expect(ended.reachedItsEnd == false, "2 seconds of a 10 second record read as the whole of it")
        #expect(ended.worthAnotherGo)
    }

    @Test func aLiveStreamThatReachesItsStatedLengthReachedItsEnd() async throws {
        let ended = try await ending(of: try adts(), stating: "2.13")

        #expect(ended == .theRecordFinished)
    }

    /// The header is written with a decimal point by the server. A comma would not parse, and the
    /// stream is then taken at its word, as before there was a header.
    @Test func aLiveStreamWithNoLengthIsTakenAtItsWordWhenItClosesCleanly() async throws {
        let ended = try await ending(of: try adts(), stating: nil)

        #expect(ended == .theRecordFinished)
    }
}

/// A network that is still connected and carries nothing: weak mobile reception, as the phone sees
/// it. Nothing fails, so the feed has to say how long it has been quiet, and be told to give up.
@Suite("A connection that carries nothing", .serialized)
struct QuietFeedTests {

    private func until(_ what: String, _ ready: @Sendable () -> Bool) async throws {
        for _ in 0..<100 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("gave up waiting: \(what)")
    }

    /// How long since the last bytes is a fact the feed knows, and the stall check reads it.
    @Test func quietCountsFromTheLastBytes() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("slow", after: 20_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "slow"), kind: .stored)
        try await until("the first bytes") { feed.received >= 20_000 }

        try await Task.sleep(for: .milliseconds(300))

        let quiet = try #require(feed.quiet(at: .now))
        #expect(quiet >= .milliseconds(250), "no bytes since the first piece")
        #expect(feed.trouble == nil, "a quiet connection has not failed")
        feed.stop()
    }

    /// Whether the request got any bytes. A try that got bytes worked, and the player gives the
    /// record a fresh count of tries for it.
    @Test func aRequestKnowsWhetherItGotBytes() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("none", after: 0)
        store.stalls("some", after: 20_000)

        let empty = TrackFeed()
        empty.start(store.address(of: "none"), kind: .stored)
        let fed = TrackFeed()
        fed.start(store.address(of: "some"), kind: .stored)
        try await until("the first bytes") { fed.received >= 20_000 }
        try await Task.sleep(for: .milliseconds(200))

        #expect(fed.gotBytes)
        #expect(!empty.gotBytes)
        empty.stop()
        fed.stop()
    }

    /// A copy on the phone does not wait for a network, so it is never quiet.
    @Test func aCopyOnThePhoneIsNeverQuiet() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-\(UUID().uuidString).wav")
        try SilentRecord.of(seconds: 2).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let feed = TrackFeed()
        feed.start(file: file)
        try await until("the copy to be read") { feed.complete }

        #expect(feed.quiet(at: .now) == nil)
    }

    /// **A stall is its own fact.** It is not a closed connection and not something put down on
    /// purpose, so it ends the decoder's stream with its own reason, which is worth another go.
    @Test func aStalledFeedEndsWithItsOwnReason() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("slow", after: 20_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "slow"), kind: .stored)
        try await until("the first bytes") { feed.received >= 20_000 }

        feed.stalled()

        // The decoder is told when the cancelled request reports back, on the session's queue.
        for _ in 0..<100 where !feed.pcm.drained {
            while try feed.pcm.read() != nil {}
            if feed.pcm.drained { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(feed.pcm.drained, "the stream did not end")

        #expect(feed.trouble == .stalled)
        #expect(feed.pcm.ending.why == .theBytesStalled)
        #expect(feed.pcm.ending.worthAnotherGo)
        #expect(!feed.complete)
    }

    /// **A refusal keeps its reason.** The request is cancelled after the store refused it, and the
    /// cancel must not turn the refusal into a record put down on purpose: that ending says nothing
    /// and is never tried again.
    @Test func aRefusalKeepsItsReasonAfterTheRequestEnds() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.refuses("gone", with: 403)

        let feed = TrackFeed()
        feed.start(store.address(of: "gone"), kind: .stored)
        try await until("the refusal") { feed.trouble != nil }
        try await Task.sleep(for: .milliseconds(200))

        #expect(feed.trouble == .refused(403))
        #expect(feed.pcm.ending.why == .theStoreRefused(403))
    }

    /// A connection that could not be made is a fact about the network, with the system's own code,
    /// and not a refusal by the store.
    @Test func aConnectionThatCannotBeMadeIsLostNotRefused() async throws {
        let feed = TrackFeed()
        feed.start(try #require(URL(string: "http://127.0.0.1:1/nothing")), kind: .stored)

        try await until("the failure") { feed.trouble != nil }

        #expect(feed.trouble == .lost(.cannotConnectToHost))
    }

    // ── a connection that breaks part way ──

    /// Reads everything the decoder has, and returns how many frames that was.
    private func frames(in pcm: StreamedPcm) throws -> Int {
        var count = 0
        while let buffer = try pcm.read() { count += Int(buffer.frameLength) }
        return count
    }

    /// **A connection lost part way leaves the stream open, and the rest of the file follows from
    /// the next byte.** Nothing is lost and nothing is heard twice: every frame of the record comes
    /// out, once, and the record reaches its end.
    @Test func aConnectionLostPartWayIsContinuedFromTheNextByte() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.lasts(4, for: "car")
        store.drops("car", after: 200_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "car"), kind: .stored)
        try await until("the break") { feed.broken != nil }

        var heard = try frames(in: feed.pcm)
        #expect(!feed.pcm.drained, "the stream was ended at the break")
        #expect(feed.trouble == nil)

        feed.reconnect()
        try await until("the rest of the file") { feed.complete }
        heard += try frames(in: feed.pcm)

        #expect(store.askedFrom.map(\.byte) == [0, 200_000])
        #expect(heard == 4 * SilentRecord.rate)
        #expect(feed.pcm.drained)
        #expect(feed.pcm.ending.reachedItsEnd)
        feed.stop()
    }

    /// The rest of the file asked for again, and answered with the whole file: appended to what
    /// arrived, it would be the start of the record played from the middle. The stream ends instead,
    /// with the answer as its reason.
    @Test func aReconnectAnsweredWithTheWholeFileEndsTheStream() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.drops("old", after: 200_000)
        store.ignoresRanges("old")

        let feed = TrackFeed()
        feed.start(store.address(of: "old"), kind: .stored)
        try await until("the break") { feed.broken != nil }

        feed.reconnect()
        try await until("the refusal") { feed.trouble != nil }
        while try feed.pcm.read() != nil {}

        #expect(feed.trouble == .refused(200))
        #expect(feed.pcm.drained)
        #expect(feed.pcm.ending.why == .theStoreRefused(200))
        feed.stop()
    }

    /// Given up, a broken stream ends with the reason of the break, so the player decides as for
    /// any connection that was lost.
    @Test func aBrokenStreamThatIsGivenUpEndsWithItsBreak() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.drops("tunnel", after: 200_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "tunnel"), kind: .stored)
        try await until("the break") { feed.broken != nil }

        feed.giveUp()
        while try feed.pcm.read() != nil {}

        #expect(feed.broken == nil)
        #expect(feed.trouble == .lost(.networkConnectionLost))
        #expect(feed.pcm.drained)
        #expect(feed.pcm.ending.why == .theBytesStopped)
        #expect(feed.pcm.ending.worthAnotherGo)
        feed.stop()
    }

    /// Stopped, a broken stream ends as a record put down. Its request is already over, so nothing
    /// else would end it, and the engine would wait for it.
    @Test func aBrokenStreamThatIsStoppedIsPutDown() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.drops("skip", after: 200_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "skip"), kind: .stored)
        try await until("the break") { feed.broken != nil }

        feed.stop()
        while try feed.pcm.read() != nil {}

        #expect(feed.pcm.drained)
        #expect(feed.pcm.ending.why == .itWasPutDown)
    }

    /// A break before the header is a start that failed, and it ends the stream: the player
    /// waits for the header and needs to hear that none is coming.
    @Test func aBreakBeforeTheHeaderEndsTheStream() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.drops("early", after: 20)

        let feed = TrackFeed()
        feed.start(store.address(of: "early"), kind: .stored)
        try await until("the failure") { feed.trouble != nil }

        #expect(feed.broken == nil)
        #expect(feed.trouble == .lost(.networkConnectionLost))
    }

    /// A live encode cannot be continued from a byte: its bytes are made as they are sent. Its
    /// stream ends at the break.
    @Test func aLiveEncodeIsNotHeldOpen() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.drops("live", after: 200_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "live"), kind: .live)
        try await until("the failure") { feed.trouble != nil }

        #expect(feed.broken == nil)
        #expect(feed.trouble == .lost(.networkConnectionLost))
    }

    /// A seek during a break is a new request, and the break is over.
    @Test func aSeekEndsTheBreak() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.lasts(4, for: "seek")
        store.drops("seek", after: 200_000)

        let feed = TrackFeed()
        feed.start(store.address(of: "seek"), kind: .stored)
        try await until("the break") { feed.broken != nil }

        _ = try #require(feed.moveTo(0.5))
        #expect(feed.broken == nil)

        // A reconnect that arrives after the seek asks for nothing.
        feed.reconnect()
        try await until("the rest of the file") { feed.complete }
        #expect(store.askedFrom.count == 2)
        feed.stop()
    }
}
