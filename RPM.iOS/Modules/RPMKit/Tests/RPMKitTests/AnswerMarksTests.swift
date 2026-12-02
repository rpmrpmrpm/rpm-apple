import Testing
import Foundation
@testable import RPMKit

private let api = URL(string: "https://api.example.com")!
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func answer(_ request: URLRequest, _ json: String, partial: Bool,
                    retryAfter: String? = nil, status: Int = 200) -> (HTTPURLResponse, Data) {
    var fields = ["Content-Type": "application/json"]
    if partial { fields[AnswerMarks.partialHeader] = "1" }
    if let retryAfter { fields["Retry-After"] = retryAfter }
    return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                            headerFields: fields)!, Data(json.utf8))
}

/// The waits the transport was asked to make, so a test does not sleep.
private final class Waits: @unchecked Sendable {
    private let lock = NSLock()
    private var said: [TimeInterval] = []
    var all: [TimeInterval] { lock.withLock { said } }
    func wait(_ seconds: TimeInterval) async { lock.withLock { said.append(seconds) } }
}

/// Every request the stub saw, in order.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var said: [URLRequest] = []
    var all: [URLRequest] { lock.withLock { said } }
    func add(_ request: URLRequest) -> Int { lock.withLock { said.append(request); return said.count } }
}

private func transport(_ waits: Waits,
                       _ handler: @escaping @Sendable (URLRequest) -> (HTTPURLResponse, Data)) -> Transport {
    Transport(base: api, tokens: FixedTokens(token: nil), reach: openLine(),
              session: stubbedSession(handler), wait: { await waits.wait($0) })
}

private struct Count: Decodable, Sendable, Equatable { let n: Int }

// ── the marks ──

@Test func retryAfterInSecondsIsTheWait() {
    #expect(AnswerMarks.wait("7", now: now) == 7)
}

@Test func retryAfterAsADateIsTheTimeUntilThen() {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(identifier: "GMT")
    format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    #expect(AnswerMarks.wait(format.string(from: now.addingTimeInterval(12)), now: now) == 12)
}

@Test func aMissingOrUnreadableRetryAfterWaitsFiveSeconds() {
    #expect(AnswerMarks.wait(nil, now: now) == 5)
    #expect(AnswerMarks.wait("soon", now: now) == 5)
}

/// Zero or a date in the past must not make a loop of requests; a long wait is cut to a minute.
@Test func theWaitIsKeptBetweenOneSecondAndOneMinute() {
    #expect(AnswerMarks.wait("0", now: now) == 1)
    #expect(AnswerMarks.wait("600", now: now) == 60)
}

/// Partial is the header being there, whatever it says.
@Test func partialIsTheHeaderBeingThere() {
    let url = URL(string: "https://api.example.com/x")!
    let marked = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                 headerFields: [AnswerMarks.partialHeader: "0", "Retry-After": "3"])!
    let plain = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])!

    #expect(AnswerMarks.of(marked, now: now) == AnswerMarks(partial: true, retryAfter: 3))
    #expect(AnswerMarks.of(plain, now: now) == AnswerMarks(partial: false, retryAfter: 5))
}

// ── the one re-ask ──

@Test func aWholeAnswerHasNoReAsk() async throws {
    let waits = Waits()
    let seen = Seen()
    let t = transport(waits) { request in
        _ = seen.add(request)
        return answer(request, #"{"n":1}"#, partial: false)
    }

    let first = try await t.getMarked("metadata/plays", as: Count.self)

    #expect(first.value == Count(n: 1))
    #expect(!first.partial)
    #expect(first.later == nil)
    #expect(seen.all.count == 1)
}

/// A partial answer is asked once more after Retry-After, past the URL cache, and the re-ask
/// gives the whole answer.
@Test func aPartialAnswerIsAskedOnceMoreAfterRetryAfter() async throws {
    let waits = Waits()
    let seen = Seen()
    let t = transport(waits) { request in
        seen.add(request) == 1
            ? answer(request, #"{"n":1}"#, partial: true, retryAfter: "7")
            : answer(request, #"{"n":2}"#, partial: false)
    }

    let first = try await t.getMarked("metadata/plays", as: Count.self)
    #expect(first.partial)
    #expect(first.value == Count(n: 1))

    let second = await first.later?.value
    #expect(second?.value == Count(n: 2))
    #expect(second?.partial == false)
    #expect(second?.later == nil)
    #expect(waits.all == [7])
    #expect(seen.all.count == 2)
    #expect(seen.all.last?.cachePolicy == .reloadIgnoringLocalCacheData)
}

/// There is one re-ask only: a re-ask that is still partial carries no further one.
@Test func aReAskThatIsStillPartialIsNotAskedAgain() async throws {
    let waits = Waits()
    let seen = Seen()
    let t = transport(waits) { request in
        _ = seen.add(request)
        return answer(request, #"{"n":1}"#, partial: true)
    }

    let first = try await t.getMarked("metadata/plays", as: Count.self)
    let second = await first.later?.value

    #expect(second?.partial == true)
    #expect(second?.later == nil)
    #expect(seen.all.count == 2)
}

/// A re-ask that fails gives nil: the first answer stays a part.
@Test func aReAskThatFailsGivesNothing() async throws {
    let waits = Waits()
    let seen = Seen()
    let t = transport(waits) { request in
        seen.add(request) == 1
            ? answer(request, #"{"n":1}"#, partial: true)
            : answer(request, "{}", partial: false, status: 500)
    }

    let first = try await t.getMarked("metadata/plays", as: Count.self)
    let second = await first.later?.value

    #expect(first.later != nil)
    #expect(second == nil)
}

// ── rpm's own ids ──

/// Every request to the API says the app understands rpm's own ids.
@Test func everyRequestSendsTheEntriesHeader() async throws {
    let seen = Seen()
    let t = transport(Waits()) { request in
        _ = seen.add(request)
        return answer(request, #"{"n":1}"#, partial: false)
    }

    _ = try await t.getMarked("metadata/plays", as: Count.self)
    _ = try await t.get("metadata/plays", as: Count.self)
    _ = try await t.rawMarked("GET", "metadata/song", cache: .useProtocolCachePolicy)

    #expect(seen.all.count == 3)
    #expect(seen.all.allSatisfy { $0.value(forHTTPHeaderField: EntryIds.header) == "rpm" })
}

@Test func anRpmIdIsNeverAMusicBrainzId() {
    #expect(EntryIds.isRpm("rpm-0f3c"))
    #expect(EntryIds.isRpm(" RPM-0f3c "))
    #expect(!EntryIds.isRpm("b1a9c0e9-d987-4042-ae91-78d6a3267d69"))
    #expect(!EntryIds.isRpm(nil))
    #expect(EntryIds.musicBrainzOnly("rpm-0f3c") == nil)
    #expect(EntryIds.musicBrainzOnly("b1a9c0e9-d987-4042-ae91-78d6a3267d69")
            == "b1a9c0e9-d987-4042-ae91-78d6a3267d69")
}

// ── telling the screens ──

/// Every listener hears every whole answer; a listener that stops is no longer told.
@Test func everyListenerHearsAnArrival() async {
    let arrivals = Arrivals<String>()
    var one = arrivals.stream().makeAsyncIterator()
    var two = arrivals.stream().makeAsyncIterator()

    arrivals.send("Adele")

    #expect(await one.next() == "Adele")
    #expect(await two.next() == "Adele")
}

// ── a song's cover ──

private func songCover(_ reply: @escaping @Sendable (URLRequest) -> (HTTPURLResponse, Data)) async -> SongCoverAnswer {
    await RPMCloudClient(transport: transport(Waits(), reply))
        .songCover(artist: "Govinda", title: "Myself", size: 600)
}

/// 503 means the API is still looking; its Retry-After is the wait before the one more ask.
@Test func aSongStillBeingLookedUpIsBusyForTheNamedWait() async {
    let said = await songCover { answer($0, "{}", partial: false, retryAfter: "9", status: 503) }
    #expect(said == .busy(retryAfter: 9))
}

/// No cover in a partial answer is not "no cover".
@Test func noCoverInAPartialAnswerIsBusy() async {
    let said = await songCover { answer($0, #"{"cover":null}"#, partial: true, retryAfter: "4") }
    #expect(said == .busy(retryAfter: 4))
}

/// A cover in a partial answer is a real cover.
@Test func aCoverInAPartialAnswerIsFound() async {
    let said = await songCover { answer($0, #"{"cover":"https://img.example.com/c.jpg"}"#, partial: true) }
    #expect(said == .found(URL(string: "https://img.example.com/c.jpg")!))
}

@Test func noCoverInAWholeAnswerIsNone() async {
    let said = await songCover { answer($0, #"{"cover":null}"#, partial: false) }
    #expect(said == .none)
}

// ── rpm's own ids stay out of MusicBrainz fields ──

/// A favourite push never carries an rpm id as the MusicBrainz release.
@Test func aPushDropsAnRpmIdFromTheMusicBrainzRelease() throws {
    var tags = CloudTrackTags()
    tags.musicBrainzReleaseId = "rpm-0f3c"
    let push = CatalogPush(rpmId: "t1", tags: tags)

    let json = String(decoding: try JSONEncoder().encode(push), as: UTF8.self)
    #expect(!json.contains("rpm-0f3c"))
}

/// A MusicBrainz id is sent as it is.
@Test func aPushKeepsAMusicBrainzRelease() {
    var tags = CloudTrackTags()
    tags.musicBrainzReleaseId = "b1a9c0e9-d987-4042-ae91-78d6a3267d69"
    #expect(CatalogPush(rpmId: "t1", tags: tags).tags?.musicBrainzReleaseId == "b1a9c0e9-d987-4042-ae91-78d6a3267d69")
}

/// Linking an album sends no rpm id as a MusicBrainz alias.
@Test func linkingAnAlbumSendsNoRpmIdAsAMusicBrainzAlias() async throws {
    let seen = Seen()
    let community = RPMCommunityClient(transport: transport(Waits()) { request in
        _ = seen.add(request)
        return answer(request, #"{"rpmId":"a1","title":"21"}"#, partial: false)
    })

    _ = try? await community.linkAlbum(artist: "Adele", title: "21", musicBrainzReleaseId: "rpm-0f3c",
                                       musicBrainzReleaseGroupId: "rpm-77aa")

    let body = String(decoding: seen.all.first?.bodyData ?? Data(), as: UTF8.self)
    #expect(!body.isEmpty)
    #expect(!body.contains("rpm-0f3c"))
    #expect(!body.contains("rpm-77aa"))
}
