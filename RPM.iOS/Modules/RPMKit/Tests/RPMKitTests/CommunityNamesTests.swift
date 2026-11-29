import Testing
import Foundation
@testable import RPMKit

private let api = URL(string: "https://api.example.com")!

private func community(
    _ handler: @escaping @Sendable (URLRequest) -> (HTTPURLResponse, Data)
) -> RPMCommunityClient {
    RPMCommunityClient(transport: Transport(
        base: api, tokens: FixedTokens(token: "t"), reach: openLine(),
        session: stubbedSession(handler)))
}

private func community(_ status: Int, _ json: String = "") -> RPMCommunityClient {
    RPMCommunityClient(transport: Transport(
        base: api, tokens: FixedTokens(token: "t"), reach: openLine(),
        session: replying(status, json)))
}

private func sent(_ request: URLRequest) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any])
}

// ── the username ──

@Test func aTypedUsernameIsTrimmedWithoutItsAtAndLowerCase() {
    #expect(RPMUsername.normal("  @InesOnWax ") == "inesonwax")
    #expect(RPMUsername.normal("@@mara") == "mara")
    #expect(RPMUsername.normal("") == "")
}

@Test func aUsernameFollowsTheServersRules() {
    #expect(RPMUsername.isValid("abc"))
    #expect(RPMUsername.isValid("jonas.k"))
    #expect(RPMUsername.isValid("dj_"))
    #expect(RPMUsername.isValid("2step"))
    #expect(RPMUsername.isValid("abcdefghijklmno"))

    #expect(!RPMUsername.isValid("ab"), "too short")
    #expect(!RPMUsername.isValid("abcdefghijklmnop"), "too long")
    #expect(!RPMUsername.isValid("_abc"), "starts with _")
    #expect(!RPMUsername.isValid(".abc"), "starts with .")
    #expect(!RPMUsername.isValid("abc."), "ends with .")
    #expect(!RPMUsername.isValid("Abc"), "not normal: capitals")
    #expect(!RPMUsername.isValid("ab c"))
    #expect(!RPMUsername.isValid("café"))
    #expect(!RPMUsername.isValid("cafe\u{301}"), "a combining accent")
}

@Test func theFieldKeepsOnlyTheAllowedCharactersUpToFifteen() {
    #expect(RPMUsername.typed("Ines On-Wax!") == "inesonwax")
    #expect(RPMUsername.typed("é_ß.9") == "_.9")
    #expect(RPMUsername.typed("abcdefghijklmnopqrs") == "abcdefghijklmno")
}

// ── mentions ──

private func names(_ text: String) -> [String] { RPMMentions.find(in: text).map(\.username) }

@Test func aMentionIsTheAtAndTheUsername() throws {
    let text = "hey @inesonwax, listen to this"
    let found = try #require(RPMMentions.find(in: text).first)
    #expect(found.username == "inesonwax")
    #expect(String(text[found.range]) == "@inesonwax")
}

@Test func aFullStopAfterANameIsNotPartOfIt() throws {
    let text = "thanks @jonas.k."
    #expect(names(text) == ["jonas.k"])
    let found = try #require(RPMMentions.find(in: text).first)
    #expect(String(text[found.range]) == "@jonas.k")
}

@Test func anEmailAddressIsNotAMention() {
    #expect(names("mail me at me@example.com").isEmpty)
}

@Test func capitalsInAMentionAreReadLowerCase() {
    #expect(names("@MaraFM you were right") == ["marafm"])
}

@Test func aNameTooShortOrTooLongIsLeftAsWords() {
    #expect(names("@ab and @abcdefghijklmnopq").isEmpty)
}

@Test func severalMentionsAfterOtherTextAreAllFound() throws {
    let text = "🎶 with @mara and @jonas.k!"
    let found = RPMMentions.find(in: text)
    #expect(found.map(\.username) == ["mara", "jonas.k"])
    #expect(found.map { String(text[$0.range]) } == ["@mara", "@jonas.k"])
}

// ── the display name ──

@Test func theDisplayNameIsLockedForTwoWeeksAfterAChange() throws {
    let changed: Int64 = 1_790_000_000_000
    let json = #"{"userId":"u1","displayNameChangedAt":1790000000000}"#
    let profile = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(json.utf8))
    #expect(profile.nameNextChangeAt == changed + 14 * 24 * 3_600_000)

    let aDayLater = Date(timeIntervalSince1970: Double(changed) / 1000 + 86_400)
    let fifteenDaysLater = Date(timeIntervalSince1970: Double(changed) / 1000 + 15 * 86_400)
    #expect(profile.nameLocked(now: aDayLater))
    #expect(!profile.nameLocked(now: fifteenDaysLater))
}

/// The first change, from the name the server made up, is free.
@Test func aNameNeverChangedIsNotLocked() throws {
    let profile = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(#"{"userId":"u1"}"#.utf8))
    #expect(profile.displayNameChangedAt == 0)
    #expect(profile.nameNextChangeAt == 0)
    #expect(!profile.nameLocked(now: Date(timeIntervalSince1970: 0)))
}

// ── the wire ──

@Test func theUsernameAndTheDeveloperRead() throws {
    let json = #"{"userId":"u1","username":"inesonwax","developer":true}"#
    let profile = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(json.utf8))
    #expect(profile.username == "inesonwax")
    #expect(profile.developer)

    let plain = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(#"{"userId":"u1"}"#.utf8))
    #expect(plain.username == "")
    #expect(!plain.developer)
}

@Test func everyAuthorCarriesTheDevelopersMark() throws {
    let post = try RPMJSON.decoder.decode(RPMPost.self, from: Data(#"{"ownerId":"u1","postId":"p1","authorDeveloper":true}"#.utf8))
    #expect(post.authorDeveloper)
    #expect(post.voted(1).authorDeveloper, "a copy keeps it")
    let reply = try RPMJSON.decoder.decode(RPMReply.self, from: Data(#"{"postId":"p1","replyId":"r1","authorDeveloper":true}"#.utf8))
    #expect(reply.authorDeveloper)
    let review = try RPMJSON.decoder.decode(RPMReview.self, from: Data(#"{"albumId":"a1","authorDeveloper":true}"#.utf8))
    #expect(review.authorDeveloper)
    let line = try RPMJSON.decoder.decode(RPMWallEntry.self, from: Data(#"{"entryId":"e1","authorDeveloper":true}"#.utf8))
    #expect(line.authorDeveloper)

    let plain = try RPMJSON.decoder.decode(RPMPost.self, from: Data(#"{"ownerId":"u1","postId":"p1"}"#.utf8))
    #expect(!plain.authorDeveloper)
}

@Test func aMentionNotificationReads() throws {
    let json = #"{"id":"n1","kind":"mention","fromUserId":"u2","fromName":"mara","ownerId":"u2","postId":"p1","createdAt":1}"#
    let note = try RPMJSON.decoder.decode(RPMNotification.self, from: Data(json.utf8))
    #expect(note.kind == .mention)
    #expect(note.postId == "p1")
}

// ── what the server says of a username ──

@Test func theServersAnswerBecomesTheCheckShown() {
    #expect(RPMUsernameCheck(RPMNameAvailability(available: true, reason: nil)) == .free)
    #expect(RPMUsernameCheck(RPMNameAvailability(available: false, reason: "taken")) == .taken)
    #expect(RPMUsernameCheck(RPMNameAvailability(available: false, reason: "offensive")) == .offensive)
    #expect(RPMUsernameCheck(RPMNameAvailability(available: false, reason: "invalid")) == .invalid)
    #expect(RPMUsernameCheck(RPMNameAvailability(available: false, reason: nil)) == .taken)
    #expect(RPMUsernameCheck(nil) == .unknown)

    #expect(RPMUsernameCheck.free.takeable)
    #expect(RPMUsernameCheck.unknown.takeable)
    #expect(!RPMUsernameCheck.taken.takeable)
    #expect(!RPMUsernameCheck.checking.takeable)
}

@Test func theAvailabilityIsAskedWithTheName() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"available":false,"reason":"taken"}"#)
    }

    let answer = await client.usernameAvailable("mara")
    let said = try #require(answer)
    #expect(!said.available)
    #expect(said.reason == "taken")
    #expect(asked.value?.url?.path == "/profile/username-available")
    #expect(asked.value?.url?.query == "username=mara")
}

/// A server without the route does not stop the reader: the answer is unknown, and the save decides.
@Test func anAvailabilityThatCannotBeAskedIsNil() async {
    let answer = await community(404).usernameAvailable("mara")
    #expect(answer == nil)
}

@Test func aUsernameIsSetWithItsOwnRoute() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"userId":"u1","username":"mara"}"#)
    }

    let profile = try await client.setUsername("mara")
    #expect(profile.username == "mara")
    let request = try #require(asked.value)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path == "/profile/username")
    let body = try sent(request)
    #expect(body["username"] as? String == "mara")
}

@Test func aMentionIsLookedUpByUsername() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"userId":"u-mara","username":"mara","displayName":"Mara","hasAvatar":true}"#)
    }

    let found = await client.person(username: "mara")
    let person = try #require(found)
    #expect(person.userId == "u-mara")
    #expect(asked.value?.url?.path == "/people/by-username/mara")
    let nobody = await community(404).person(username: "nobody")
    #expect(nobody == nil)
}

// ── refusals ──

@Test func aRefusedUsernameSaysTakenOrNotAllowed() {
    #expect(RPMNameTrouble.usernameKey(RPMError.refused(status: 409, reason: nil)) == "Profile_NameTaken")
    #expect(RPMNameTrouble.usernameKey(RPMError.refused(status: 400, reason: nil)) == "Profile_NameNotAllowed")
    #expect(RPMNameTrouble.usernameKey(RPMError.status(500)) == nil)
    #expect(RPMNameTrouble.usernameKey(RPMError.offline) == nil)
}

/// Display names are shared now: a 409 is a change made too soon, not a name somebody has.
@Test func aRefusedDisplayNameSaysTooSoonOrNotAllowed() {
    #expect(RPMNameTrouble.displayNameKey(RPMError.refused(status: 409, reason: nil)) == "Profile_NameTooSoon")
    #expect(RPMNameTrouble.displayNameKey(RPMError.refused(status: 400, reason: nil)) == "Profile_NameNotAllowed")
    #expect(RPMNameTrouble.displayNameKey(RPMError.refused(status: 404, reason: nil)) == nil)
}

@Test func aCheckedPostThatMayOffendIsHeldBack() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return (HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!,
                Data(#"{"mayOffend":true,"words":["x"]}"#.utf8))
    }

    do {
        try await client.post("words", song: nil, check: true)
        Issue.record("a held-back post did not throw")
    } catch {
        #expect(RPMCommunityClient.isMayOffend(error))
    }
    let body = try sent(try #require(asked.value))
    #expect(body["check"] as? Bool == true)

    #expect(!RPMCommunityClient.isMayOffend(RPMError.refused(status: 400, reason: nil)))
    #expect(!RPMCommunityClient.isMayOffend(RPMError.offline))
}

/// "Post anyway" sends the post without the check, and a reply carries it as a post does.
@Test func theCheckIsSentOnlyWhenAsked() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"ownerId":"u1","postId":"p1","replyId":"r1"}"#)
    }

    try await client.post("words", song: nil)
    let post = try sent(try #require(asked.value))
    #expect(post["check"] == nil)

    try await client.reply(ownerId: "u1", postId: "p1", parentId: nil, body: "yes", check: true)
    let reply = try sent(try #require(asked.value))
    #expect(reply["check"] as? Bool == true)
}

// ── reporting a person ──

@Test func aUserReportNamesThePersonAndThePostBehindIt() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"reportId":"r1"}"#)
    }

    try await client.report(.user(userId: "u-mara", ownerId: "u-mara", postId: "p1"), reason: "user", note: nil)
    let body = try sent(try #require(asked.value))
    #expect(body["targetType"] as? String == "user")
    #expect(body["targetId"] as? String == "u-mara")
    #expect(body["ownerId"] as? String == "u-mara")
    #expect(body["postId"] as? String == "p1")
    #expect(body["reason"] as? String == "user")

    try await client.report(.user(userId: "u-jonas"), reason: "user", note: nil)
    let plain = try sent(try #require(asked.value))
    #expect(plain["targetId"] as? String == "u-jonas")
    #expect(plain["postId"] == nil)
}
