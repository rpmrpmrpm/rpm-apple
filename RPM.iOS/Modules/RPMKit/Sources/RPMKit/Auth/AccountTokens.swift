import Foundation

/// The signed-in account is not the one a token was asked for.
public enum AccountError: Error, Equatable, Sendable {
    case otherAccount
}

/// The tokens of one account, and never another's. A client built on this cannot send a request under
/// the next account after a sign-out and a sign-in, even if a task that holds it is still running.
public struct AccountTokens: TokenSource {
    private let auth: AuthClient
    private let userId: String

    public init(auth: AuthClient, userId: String) {
        self.auth = auth
        self.userId = userId
    }

    public func accessToken() async throws -> String? {
        try await auth.accessToken(for: userId)
    }
}

extension AuthClient {
    /// A valid access token of userId's session. Throws `AccountError.otherAccount` when that account is not
    /// the one signed in, including after a sign-out. The account is checked again after a refresh, because
    /// the actor runs other calls while it waits for one.
    public func accessToken(for userId: String) async throws -> String? {
        guard current?.userId == userId else { throw AccountError.otherAccount }
        let token = try await accessToken()
        guard current?.userId == userId else { throw AccountError.otherAccount }
        return token
    }
}
