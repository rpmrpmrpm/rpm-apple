import Foundation

/// What the system says about notifications for this app.
public enum PushAuthorization: Sendable {
    /// The system has not asked the person yet.
    case notAsked
    case allowed
    /// The person said no, or turned notifications off in the system Settings.
    case denied
}

/// Everything the push rules read, taken together at one moment.
public struct PushFacts: Sendable {
    /// The account that turned the switch on, on this phone. Nil when the switch is off.
    public let switchOnFor: String?
    /// The account signed in now. Nil when nobody is signed in.
    public let signedIn: String?
    public let authorization: PushAuthorization
    /// The device token the system gave this launch. Nil until it arrives.
    public let token: String?
    /// The token the server was last told about, kept on the phone. Nil when there is none.
    public let sent: String?

    public init(switchOnFor: String?, signedIn: String?, authorization: PushAuthorization,
                token: String?, sent: String?) {
        self.switchOnFor = switchOnFor
        self.signedIn = signedIn
        self.authorization = authorization
        self.token = token
        self.sent = sent
    }
}

/// One thing the phone does to make the server's list match the facts.
public enum PushStep: Equatable, Sendable {
    /// Ask the system for a device token.
    case askForToken
    /// Tell the server this token belongs to the account signed in.
    case register(String)
    /// Tell the server to forget this token.
    case remove(String)
}

/// When this phone receives push notifications, decided from the facts alone.
///
/// The steps are worked out again on every refresh, from what is true at that moment, so the
/// order in which a sign-out, a new token or a change in the system Settings arrive does not
/// matter.
public enum PushPlan {
    /// Push is on only for the account that turned it on, and only while the system allows it.
    private static func on(_ f: PushFacts) -> Bool {
        f.switchOnFor != nil && f.switchOnFor == f.signedIn && f.authorization == .allowed
    }

    public static func steps(_ f: PushFacts) -> [PushStep] {
        guard on(f) else { return f.sent.map { [.remove($0)] } ?? [] }
        guard let token = f.token else { return [.askForToken] }

        // Registered on every launch: the server keeps a token by when it was last written.
        var steps: [PushStep] = [.register(token)]
        if let sent = f.sent, sent != token { steps.append(.remove(sent)) }
        return steps
    }

    public static func switchShowsOn(_ f: PushFacts) -> Bool { on(f) }

    /// Someone is signed in and the system Settings say no, whether or not the switch is on. Turning the switch on
    /// then opens the system Settings, and the line under it says why.
    public static func showsDenied(_ f: PushFacts) -> Bool {
        f.signedIn != nil && f.authorization == .denied
    }
}

/// The APNs server that a build's device tokens come from.
public enum APNsEnvironment {
    /// `sandbox` when the build's provisioning profile (`embedded.mobileprovision`) grants the development
    /// `aps-environment`, and `production` otherwise. A build from the App Store or TestFlight has no profile and is
    /// production. The profile is a signed container with its plist inside as plain text, so the text is searched.
    public static func of(profile: Data?) -> String {
        guard let profile, let text = String(data: profile, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>"),
              let open = text.range(of: "<string>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</string>", range: open.upperBound..<text.endIndex)
        else { return "production" }
        return text[open.upperBound..<close.lowerBound] == "development" ? "sandbox" : "production"
    }
}

/// The `rpm` dictionary of a push, read as the notification it is about.
public struct RPMPushNote: Decodable, Sendable {
    /// The account the push was sent to. A tap is ignored when another account is signed in.
    public let to: String
    public let notification: RPMNotification

    private enum CodingKeys: String, CodingKey {
        case id, kind, to, from, owner, post, reply, badge, album
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        to = try c.decode(String.self, forKey: .to)
        notification = RPMNotification(
            id: try c.decode(String.self, forKey: .id),
            kind: RPMNotificationKind(try c.decodeIfPresent(String.self, forKey: .kind) ?? ""),
            fromUserId: try c.decodeIfPresent(String.self, forKey: .from) ?? "",
            ownerId: try c.decodeIfPresent(String.self, forKey: .owner),
            postId: try c.decodeIfPresent(String.self, forKey: .post),
            replyId: try c.decodeIfPresent(String.self, forKey: .reply),
            albumTitle: try c.decodeIfPresent(String.self, forKey: .album),
            badgeId: try c.decodeIfPresent(String.self, forKey: .badge))
    }
}

extension RPMNotification {
    /// A notification read from a push. A push carries no sender name, avatar flag, album id or
    /// time, so those are empty; it is one notification and it is not read yet.
    init(id: String, kind: RPMNotificationKind, fromUserId: String, ownerId: String?, postId: String?,
         replyId: String?, albumTitle: String?, badgeId: String?) {
        self.id = id
        self.kind = kind
        self.fromUserId = fromUserId
        self.fromName = ""
        self.fromHasAvatar = false
        self.ownerId = ownerId
        self.postId = postId
        self.replyId = replyId
        self.albumId = nil
        self.albumTitle = albumTitle
        self.badgeId = badgeId
        self.count = 1
        self.createdAt = 0
        self.read = false
    }
}
