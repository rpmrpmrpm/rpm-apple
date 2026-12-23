import Testing
import Foundation
@testable import RPMKit

private func facts(on: String? = "u-me", signedIn: String? = "u-me",
                   authorization: PushAuthorization = .allowed,
                   token: String? = nil, sent: String? = nil) -> PushFacts {
    PushFacts(switchOnFor: on, signedIn: signedIn, authorization: authorization, token: token, sent: sent)
}

// ── the rules ──

@Test func offWithNothingSentDoesNothing() {
    #expect(PushPlan.steps(facts(on: nil)) == [])
}

@Test func onAndAllowedWithoutATokenAsksForOne() {
    let f = facts()
    #expect(PushPlan.steps(f) == [.askForToken])
    #expect(PushPlan.switchShowsOn(f))
}

/// The server keeps a token by when it was last written, so it is written again on every launch.
@Test func onAndAllowedRegistersOnEveryLaunch() {
    #expect(PushPlan.steps(facts(token: "t1", sent: "t1")) == [.register("t1")])
}

@Test func aNewTokenIsRegisteredAndTheOldOneRemoved() {
    #expect(PushPlan.steps(facts(token: "t2", sent: "t1")) == [.register("t2"), .remove("t1")])
}

@Test func turnedOffRemovesTheSentToken() {
    let f = facts(on: nil, token: "t1", sent: "t1")
    #expect(PushPlan.steps(f) == [.remove("t1")])
    #expect(!PushPlan.switchShowsOn(f))
}

@Test func signedOutRemovesTheSentToken() {
    let f = facts(signedIn: nil, token: "t1", sent: "t1")
    #expect(PushPlan.steps(f) == [.remove("t1")])
    #expect(!PushPlan.switchShowsOn(f))
}

/// The switch was turned on by another account on this phone. Its token must not bring that
/// account's notifications to the person signed in now.
@Test func aTokenLeftByAnotherAccountIsRemoved() {
    let f = facts(on: "u-a", signedIn: "u-b", token: "t1", sent: "t1")
    #expect(PushPlan.steps(f) == [.remove("t1")])
    #expect(!PushPlan.switchShowsOn(f))
}

@Test func deniedBySystemReadsOffAndRemoves() {
    let f = facts(authorization: .denied, token: "t1", sent: "t1")
    #expect(!PushPlan.switchShowsOn(f))
    #expect(PushPlan.showsDenied(f))
    #expect(PushPlan.steps(f) == [.remove("t1")])
}

@Test func notAskedReadsOff() {
    let f = facts(authorization: .notAsked)
    #expect(!PushPlan.switchShowsOn(f))
    #expect(!PushPlan.showsDenied(f))
    #expect(PushPlan.steps(f) == [])
}

/// The line shows whenever the system says no, also with the switch off. Turning the switch on then opens the
/// system Settings, and the line says why.
@Test func deniedWithTheSwitchOffStillShowsTheLine() {
    #expect(PushPlan.showsDenied(facts(on: nil, authorization: .denied)))
}

@Test func deniedForAnotherAccountsSwitchStillShowsTheLine() {
    #expect(PushPlan.showsDenied(facts(on: "u-other", authorization: .denied)))
}

@Test func signedOutShowsNoDeniedLine() {
    #expect(!PushPlan.showsDenied(facts(on: nil, signedIn: nil, authorization: .denied)))
}

// ── the APNs environment ──

private func profile(_ plist: String) -> Data {
    // A provisioning profile is a signed container with the plist inside it as plain text.
    Data([0x30, 0x80, 0x06, 0x09, 0x2a, 0x86, 0xff]) + Data(plist.utf8) + Data([0x00, 0xa0, 0xff])
}

@Test func anAppWithoutAProfileIsProduction() {
    #expect(APNsEnvironment.of(profile: nil) == "production")
}

@Test func aDevelopmentProfileIsTheSandbox() {
    let plist = "<dict><key>Entitlements</key><dict><key>aps-environment</key>\n\t\t<string>development</string></dict></dict>"
    #expect(APNsEnvironment.of(profile: profile(plist)) == "sandbox")
}

@Test func aDistributionProfileIsProduction() {
    let plist = "<dict><key>Entitlements</key><dict><key>aps-environment</key>\n\t\t<string>production</string></dict></dict>"
    #expect(APNsEnvironment.of(profile: profile(plist)) == "production")
}

@Test func aProfileWithoutPushIsProduction() {
    #expect(APNsEnvironment.of(profile: profile("<dict><key>get-task-allow</key><true/></dict>")) == "production")
}

// ── the payload ──

@Test func aReplyPushOpensItsPost() throws {
    let note = try fixture("push-reply", as: RPMPushNote.self)
    #expect(note.to == "u-me")
    #expect(note.notification.id == "1790000300000#r1")
    #expect(note.notification.kind == .reply)
    #expect(note.notification.target(me: "u-me") == .post(ownerId: "u-ana", postId: "p1", otherwise: "u-ben"))
    #expect(note.notification.count == 1)
    #expect(!note.notification.read)
}

@Test func aBadgePushOpensTheEditPage() throws {
    let note = try fixture("push-badge", as: RPMPushNote.self)
    #expect(note.notification.badgeId == "first-post")
    #expect(note.notification.target(me: "u-me") == .editPage)
}

/// A push from a newer server with a kind this build does not know opens nothing.
@Test func aPushOfAnUnknownKindOpensNothing() throws {
    let json = #"{"id":"1","kind":"later","to":"u-me","from":"u-ben"}"#
    let note = try RPMJSON.decoder.decode(RPMPushNote.self, from: Data(json.utf8))
    #expect(note.notification.target(me: "u-me") == .nothing)
}

// ── the routes ──

private let api = URL(string: "https://api.example.com")!

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: (request: URLRequest, body: Data)?
    var request: URLRequest? { lock.withLock { kept?.request } }
    var body: Data? { lock.withLock { kept?.body } }
    func keep(_ request: URLRequest) { lock.withLock { kept = (request, request.bodyData) } }
}

private func community(tokens: any TokenSource, _ seen: Seen) -> RPMCommunityClient {
    RPMCommunityClient(transport: Transport(
        base: api, tokens: tokens, reach: openLine(),
        session: stubbedSession { request in
            seen.keep(request)
            return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
        }))
}

/// A token source of an account that is no longer signed in, as the app's own throws.
private struct SignedOut: TokenSource {
    struct Gone: Error {}
    func accessToken() async throws -> String? { throw Gone() }
}

@Test func registeringPutsTheToken() async throws {
    let seen = Seen()
    try await community(tokens: FixedTokens(token: "session"), seen)
        .registerPushDevice(token: "t1", environment: "sandbox", appVersion: "1.3.0")

    let request = try #require(seen.request)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path == "/push/device")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer session")
    let body = try #require(JSONSerialization.jsonObject(with: seen.body ?? Data()) as? [String: String])
    #expect(body == ["token": "t1", "platform": "ios", "environment": "sandbox", "appVersion": "1.3.0"])
}

@Test func removingDeletesTheToken() async throws {
    let seen = Seen()
    try await community(tokens: SignedOut(), seen).removePushDevice(token: "t1")

    let request = try #require(seen.request)
    #expect(request.httpMethod == "DELETE")
    #expect(request.url?.path == "/push/device/t1")
    #expect(request.value(forHTTPHeaderField: AppKey.header) != nil)
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
}

/// Removal never sends a session's token, even while one is signed in: the token removed may be
/// another account's.
@Test func removingSendsNoSignInEvenWhenSignedIn() async throws {
    let seen = Seen()
    try await community(tokens: FixedTokens(token: "session"), seen).removePushDevice(token: "t1")
    #expect(seen.request?.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func aRefusedRemovalThrows() async throws {
    let client = RPMCommunityClient(transport: Transport(
        base: api, tokens: SignedOut(), reach: openLine(), session: replying(500, "")))
    await #expect(throws: RPMError.self) {
        try await client.removePushDevice(token: "t1")
    }
}
