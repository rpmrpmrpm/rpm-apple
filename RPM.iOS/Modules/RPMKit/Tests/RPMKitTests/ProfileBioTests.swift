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

private func sent(_ request: URLRequest) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any])
}

// ── what the field keeps ──

@Test func theFieldKeepsWhatFits() {
    #expect(RPMBio.typed("Crate digger from Ghent.\nVinyl only.") == "Crate digger from Ghent.\nVinyl only.")
    #expect(RPMBio.typed("") == "")
}

@Test func theFieldCutsAtOneHundredAndSixty() {
    let long = String(repeating: "a", count: 200)
    #expect(RPMBio.typed(long) == String(repeating: "a", count: 160))
}

@Test func theFieldCutsAtTheFifthLine() {
    #expect(RPMBio.typed("one\ntwo\nthree\nfour\nfive\nsix") == "one\ntwo\nthree\nfour")
    #expect(RPMBio.typed("one\r\ntwo\r\nthree\r\nfour\r\nfive") == "one\r\ntwo\r\nthree\r\nfour", "a Windows line break")
}

/// The server counts UTF-16 units: an emoji outside the basic plane is two of them.
@Test func theFieldCountsAsTheServerCountsAndNeverSplitsAnEmoji() {
    #expect(RPMBio.count("🎶") == 2)
    #expect(RPMBio.count("abc") == 3)

    let text = String(repeating: "a", count: 159) + "🎶"
    #expect(RPMBio.typed(text) == String(repeating: "a", count: 159), "the emoji does not fit in one unit")
    let fits = String(repeating: "a", count: 158) + "🎶"
    #expect(RPMBio.typed(fits) == fits)
}

// ── as the server keeps it ──

@Test func aCleanDescriptionIsTrimmed() {
    #expect(RPMBio.clean("  Vinyl only.  \n") == "Vinyl only.")
    #expect(RPMBio.clean("") == "")
    #expect(RPMBio.clean(" \n \n") == "")
}

@Test func runsOfBlankLinesBecomeOne() {
    #expect(RPMBio.clean("one\n\n\n\ntwo") == "one\n\ntwo")
    #expect(RPMBio.clean("\n\none\ntwo\n\n") == "one\ntwo")
    #expect(RPMBio.clean("one   \ntwo") == "one\ntwo", "spaces at a line's end go")
    #expect(RPMBio.clean("one\r\ntwo\rthree") == "one\ntwo\nthree")
}

@Test func controlCharactersGoButAnEmojiStaysWhole() {
    #expect(RPMBio.clean("a\u{7}b\tc") == "abc")
    let family = "👨‍👩‍👧"
    #expect(RPMBio.clean(family) == family, "the joiners in it are not control characters")
}

@Test func aDescriptionTooLongIsRefused() {
    #expect(RPMBio.clean(String(repeating: "a", count: 161)) == nil)
    #expect(RPMBio.clean(String(repeating: "a", count: 160)) != nil)
    #expect(RPMBio.clean("1\n2\n3\n4\n5") == nil)
    #expect(RPMBio.clean("1\n\n2\n\n3") == nil, "a blank line between two lines is a line")
    #expect(RPMBio.clean("1\n2\n3\n4") == "1\n2\n3\n4")
}

/// Whatever the field keeps, the server takes.
@Test func whatTheFieldKeepsIsNeverRefused() {
    let typed = RPMBio.typed("one\n\n\n" + String(repeating: "🎶", count: 100))
    #expect(RPMBio.clean(typed) != nil)
}

// ── the wire ──

@Test func theDescriptionReads() throws {
    let json = #"{"userId":"u1","bio":"Vinyl only.\nGhent."}"#
    let profile = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(json.utf8))
    #expect(profile.bio == "Vinyl only.\nGhent.")

    let plain = try RPMJSON.decoder.decode(RPMProfile.self, from: Data(#"{"userId":"u1"}"#.utf8))
    #expect(plain.bio == "")
}

@Test func theDescriptionIsSetWithItsOwnRoute() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"bio":"Vinyl only."}"#)
    }

    let kept = try await client.setBio("Vinyl only.  ")
    #expect(kept == "Vinyl only.")
    let request = try #require(asked.value)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path == "/profile/bio")
    let body = try sent(request)
    #expect(body["bio"] as? String == "Vinyl only.  ")
}

@Test func aRefusedDescriptionSaysNotAllowed() {
    #expect(RPMNameTrouble.bioKey(RPMError.refused(status: 400, reason: nil)) == "Profile_NameNotAllowed")
    #expect(RPMNameTrouble.bioKey(RPMError.refused(status: 404, reason: nil)) == nil)
    #expect(RPMNameTrouble.bioKey(RPMError.offline) == nil)
}
