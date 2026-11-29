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

// ── the reasons ──

/// The sheet lists them in this order, and the server knows them by these words.
@Test func theReasonsAreTheServersInItsOrder() {
    #expect(RPMReportReason.allCases.map(\.rawValue)
            == ["spam", "harassment", "hate", "sexual", "violence", "impersonation", "selfharm", "other"])
}

@Test func everyReasonHasItsOwnSentence() {
    #expect(RPMReportReason.allCases.map(\.key) == [
        "Report_ReasonSpam", "Report_ReasonHarassment", "Report_ReasonHate", "Report_ReasonSexual",
        "Report_ReasonViolence", "Report_ReasonImpersonation", "Report_ReasonSelfHarm", "Report_ReasonOther",
    ])
}

// ── the note ──

@Test func anEmptyNoteIsLeftOut() {
    #expect(RPMReportReason.note("") == nil)
    #expect(RPMReportReason.note("  \n ") == nil)
    #expect(RPMReportReason.note("  they copy my posts \n") == "they copy my posts")
}

@Test func aNoteIsCutAtTwoThousand() {
    let long = String(repeating: "a", count: 2_100)
    #expect(RPMReportReason.note(long)?.count == 2_000)
}

// ── the wire ──

@Test func aReportCarriesItsReasonAndNote() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"reportId":"r1"}"#)
    }

    try await client.report(.post(ownerId: "u-mara", postId: "p1"), reason: .harassment, note: " they keep at it ")
    let request = try #require(asked.value)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/reports")
    let body = try sent(request)
    #expect(body["targetType"] as? String == "post")
    #expect(body["targetId"] as? String == "p1")
    #expect(body["ownerId"] as? String == "u-mara")
    #expect(body["reason"] as? String == "harassment")
    #expect(body["note"] as? String == "they keep at it")
}

@Test func aReportWithoutANoteSendsNoNote() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"reportId":"r1"}"#)
    }

    try await client.report(.wallPost(artistId: "ar_7f3c", entryId: "e1"), reason: .selfHarm, note: "   ")
    let body = try sent(try #require(asked.value))
    #expect(body["targetType"] as? String == "wallpost")
    #expect(body["reason"] as? String == "selfharm")
    #expect(body["note"] == nil)
}

/// A review on an album page: the album and the review's author name it, as the server keys a review.
@Test func aReviewReportCarriesItsAlbumAndAuthor() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"reportId":"r1"}"#)
    }

    try await client.report(.review(albumId: "al_42", authorId: "u-jonas"), reason: .hate, note: "")
    let body = try sent(try #require(asked.value))
    #expect(body["targetType"] as? String == "review")
    #expect(body["albumId"] as? String == "al_42")
    #expect(body["targetId"] as? String == "u-jonas")
    #expect(body["reason"] as? String == "hate")
    #expect(body["note"] == nil)
}

/// A person reported from one of their posts: the target is unchanged, the reason is the one picked.
@Test func aUserReportCarriesThePickedReason() async throws {
    let asked = Box<URLRequest>()
    let client = community { request in
        asked.value = request
        return ok(request, #"{"reportId":"r1"}"#)
    }

    try await client.report(.user(userId: "u-mara", ownerId: "u-mara", postId: "p1"), reason: .impersonation,
                            note: "")
    let body = try sent(try #require(asked.value))
    #expect(body["targetType"] as? String == "user")
    #expect(body["targetId"] as? String == "u-mara")
    #expect(body["postId"] as? String == "p1")
    #expect(body["reason"] as? String == "impersonation")
    #expect(body["note"] == nil)
}
