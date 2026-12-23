import Testing
import Foundation
@testable import RPMKit

// What a notification opens: its post, the edit page or a person. The bell and the push tap both use it.

private let me = "u-me"

private func note(_ kind: String, from: String = "u-ben", owner: String? = nil, post: String? = nil) throws -> RPMNotification {
    var fields: [String: Any] = ["id": "n1", "kind": kind, "fromUserId": from, "fromName": "ben", "createdAt": 1]
    if let owner { fields["ownerId"] = owner }
    if let post { fields["postId"] = post }
    let data = try JSONSerialization.data(withJSONObject: fields)
    return try RPMJSON.decoder.decode(RPMNotification.self, from: data)
}

@Test func aReplyOpensItsPostOnTheOwnersPage() throws {
    #expect(try note("reply", owner: "u-ana", post: "p1").target(me: me)
            == .post(ownerId: "u-ana", postId: "p1", otherwise: "u-ben"))
}

@Test func aVoteOpensItsPostLikeAReply() throws {
    #expect(try note("vote", owner: "u-ana", post: "p1").target(me: me)
            == .post(ownerId: "u-ana", postId: "p1", otherwise: "u-ben"))
}

@Test func aMentionOpensItsPost() throws {
    #expect(try note("mention", owner: "u-cat", post: "p2").target(me: me)
            == .post(ownerId: "u-cat", postId: "p2", otherwise: "u-ben"))
}

/// A row written without an owner: a reply or a vote is about a post on the reader's own page, and a mention is
/// in a post on the sender's page.
@Test func withoutAnOwnerAReplyIsOnMyPageAndAMentionOnTheSenders() throws {
    #expect(try note("reply", post: "p1").target(me: me) == .post(ownerId: me, postId: "p1", otherwise: "u-ben"))
    #expect(try note("mention", post: "p2").target(me: me) == .post(ownerId: "u-ben", postId: "p2", otherwise: "u-ben"))
}

@Test func withoutAPostAMentionOpensTheSender() throws {
    #expect(try note("mention").target(me: me) == .person("u-ben"))
}

@Test func aBadgeOpensTheEditPage() throws {
    #expect(try note("badge", from: "").target(me: me) == .editPage)
}

@Test func friendKindsOpenTheSender() throws {
    for kind in ["friendRequest", "friendAccepted", "friendReview"] {
        #expect(try note(kind).target(me: me) == .person("u-ben"))
    }
}

@Test func nobodyToOpenIsNothing() throws {
    #expect(try note("friendRequest", from: "").target(me: me) == .nothing)
    #expect(try note("somethingNew").target(me: me) == .nothing)
}

@Test func withoutAPostAReplyOpensTheSender() throws {
    #expect(try note("reply").target(me: me) == .person("u-ben"))
}

@Test func anEmptyOwnerIsReadAsNoOwner() throws {
    #expect(try note("reply", owner: "", post: "p1").target(me: me) == .post(ownerId: me, postId: "p1", otherwise: "u-ben"))
}

// ── once the post was asked for ──

private struct Offline: Error {}

private func aPost(owner: String) throws -> RPMPost {
    try RPMJSON.decoder.decode(RPMPost.self, from: Data(#"{"ownerId":"\#(owner)","postId":"p1"}"#.utf8))
}

@Test func aPostThatWasReadOpens() throws {
    let post = try aPost(owner: "u-ana")
    #expect(PostOpening(read: .success(post), ownerId: "u-ana", otherwise: "u-ben", me: me, loaded: nil) == .post(post))
}

@Test func aPostThatIsGoneOpensThePersonWhoCausedIt() {
    #expect(PostOpening(read: .success(nil), ownerId: "u-ana", otherwise: "u-ben", me: me, loaded: nil) == .person("u-ben"))
}

/// Someone else's page is read fresh when it opens, so it shows its own trouble line.
@Test func aFailedReadOfSomeoneElsesPostOpensTheirPage() {
    #expect(PostOpening(read: .failure(Offline()), ownerId: "u-ana", otherwise: "u-ben", me: me, loaded: nil) == .person("u-ana"))
}

/// The reader's own page is already open and is not read again, so opening it would show nothing. The copy it holds
/// opens instead, and its thread shows its own trouble line.
@Test func aFailedReadOfMyOwnPostOpensTheCopyThePageHolds() throws {
    let loaded = try aPost(owner: me)
    #expect(PostOpening(read: .failure(Offline()), ownerId: me, otherwise: "u-ben", me: me, loaded: loaded) == .post(loaded))
}

@Test func aFailedReadOfMyOwnPostThePageDoesNotHoldOpensNothing() {
    #expect(PostOpening(read: .failure(Offline()), ownerId: me, otherwise: "u-ben", me: me, loaded: nil) == .nothing)
}
