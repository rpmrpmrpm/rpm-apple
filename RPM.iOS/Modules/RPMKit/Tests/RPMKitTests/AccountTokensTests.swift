import Testing
import Foundation
@testable import RPMKit

private let accounts = URL(string: "https://accounts.example.com/")!

private func signedIn(as userId: String) async throws -> AuthClient {
    let body = #"{"userId":"\#(userId)","email":"a@example.com","displayName":"Placeholder","accessToken":"tok-\#(userId)","refreshToken":"ref","expiresIn":3600}"#
    let auth = AuthClient(base: accounts, keychain: MemoryStore(), reach: openLine(), session: replying(200, body))
    try await auth.signIn(email: "a@example.com", password: "pw")
    return auth
}

@Test func givesTheTokenOfItsOwnAccount() async throws {
    let auth = try await signedIn(as: "A")
    #expect(try await AccountTokens(auth: auth, userId: "A").accessToken() == "tok-A")
}

@Test func refusesWhenAnotherAccountIsSignedIn() async throws {
    let auth = try await signedIn(as: "B")
    await #expect(throws: AccountError.otherAccount) {
        _ = try await AccountTokens(auth: auth, userId: "A").accessToken()
    }
}

@Test func refusesAfterSignOut() async throws {
    let auth = try await signedIn(as: "A")
    await auth.signOut()
    await #expect(throws: AccountError.otherAccount) {
        _ = try await AccountTokens(auth: auth, userId: "A").accessToken()
    }
}
