import Foundation

// The names a person has in the community: the @username, chosen once and unique, and the display name, which
// anybody can share and which changes at most once every ``RPMProfile/nameEvery``. Also the @mentions in a post,
// which name people by their username. The Android app's `PersonProfile.normalUsername`, `isUsername` and
// `mentionsIn` hold the same rules; change both.

/// The rules of a @username, as the server holds them: 3 to 15 of a-z, 0-9, "_" and ".", starting with a letter or
/// a digit, and not ending in ".".
public enum RPMUsername {
    /// The longest username, and the shortest.
    public static let most = 15
    public static let least = 3

    /// A username as it is stored and sent: trimmed, without a leading "@", lower case.
    public static func normal(_ typed: String) -> String {
        var text = Substring(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        while text.first == "@" { text = text.dropFirst() }
        return text.lowercased()
    }

    /// Whether `normal` (already ``normal(_:)``) can be a username.
    public static func isValid(_ normal: String) -> Bool {
        guard (least...most).contains(normal.count),
              normal.allSatisfy(allowed),
              let first = normal.first, first != "_", first != ".",
              normal.last != "."
        else { return false }
        return true
    }

    /// What the username field keeps of what was typed: lower case, only the allowed characters, at most ``most``.
    public static func typed(_ text: String) -> String {
        String(text.lowercased().filter(allowed).prefix(most))
    }

    private static let letters: ClosedRange<Character> = "a"..."z"
    private static let digits: ClosedRange<Character> = "0"..."9"

    /// a-z, 0-9, "_" and ".". Only these ASCII characters: not an accented letter or another script's digit. The
    /// ASCII test comes first: "a" with a combining accent sorts between "a" and "z" too.
    private static func allowed(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return letters.contains(character) || digits.contains(character) || character == "_" || character == "."
    }
}

/// One @mention in a text: where it is, the "@" included, and the username it names, lower case.
public struct RPMMention: Hashable, Sendable {
    public let range: Range<String.Index>
    public let username: String
}

/// The @mentions in a post or a reply.
public enum RPMMentions {
    /// "@" and a name, not inside a word or an e-mail address. The same pattern as the server's and the Android
    /// app's, character for character.
    private static let at = Pattern(#"(?<![A-Za-z0-9_.@])@([A-Za-z0-9][A-Za-z0-9_.]*)"#)

    /// The @mentions in `text`, as the server reads them. A full stop after a name ends a sentence and is not part
    /// of the name; a name that cannot be a username is left as words.
    public static func find(in text: String) -> [RPMMention] {
        at.matches(text).compactMap { match -> RPMMention? in
            guard var name = match.groups.first ?? nil else { return nil }
            while name.hasSuffix(".") { name.removeLast() }
            let username = name.lowercased()
            guard RPMUsername.isValid(username) else { return nil }
            // The name is ASCII, so its count is the same in characters and in the text's own steps.
            let start = match.range.lowerBound
            let end = text.index(start, offsetBy: 1 + name.count)
            return RPMMention(range: start..<end, username: username)
        }
    }
}

/// Whether a username can be taken (`GET profile/username-available`).
public struct RPMNameAvailability: Decodable, Hashable, Sendable {
    public let available: Bool

    /// Why it cannot: "invalid", "taken" or "offensive". Nil when it can.
    public let reason: String?

    public init(available: Bool, reason: String?) {
        self.available = available
        self.reason = reason
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        reason    = try c.decodeIfPresent(String.self, forKey: .reason)
    }

    private enum CodingKeys: String, CodingKey { case available, reason }
}

/// Whose @username this is (`GET people/by-username/{username}`), for a tapped mention.
public struct RPMPersonByUsername: Decodable, Hashable, Sendable {
    public let userId: String
    public let username: String
    public let displayName: String
    public let hasAvatar: Bool

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId      = try c.decode(String.self, forKey: .userId)
        username    = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        hasAvatar   = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
    }

    private enum CodingKeys: String, CodingKey { case userId, username, displayName, hasAvatar }
}

/// What is known of a username while it is typed on the edit page.
public enum RPMUsernameCheck: Sendable, Equatable {
    /// Nothing typed.
    case unchecked

    /// Typed, but it is not a username (``RPMUsername/isValid(_:)``), or the server says so.
    case invalid

    /// Waiting for the server.
    case checking
    case free
    case taken

    /// Not allowed: the server finds it offensive.
    case offensive

    /// The server could not be asked. The save decides.
    case unknown

    /// What the server's answer means; nil (it could not be asked) is ``unknown``.
    public init(_ said: RPMNameAvailability?) {
        guard let said else { self = .unknown; return }
        if said.available {
            self = .free
        } else {
            switch said.reason {
            case "offensive": self = .offensive
            case "invalid": self = .invalid
            default: self = .taken
            }
        }
    }

    /// Whether a username in this state can be sent with the save: it is free, or it could not be checked and the
    /// server decides.
    public var takeable: Bool { self == .free || self == .unknown }
}

/// The sentences for a name the server refused on save, by the status it answered. Each returns a string key, or
/// nil for a failure that is not about the name (the page then says it could not save). They return keys, not
/// sentences, so a test can read them without the string table, as ``RPMWallEntry/lineKey`` does.
public enum RPMNameTrouble {
    /// A refused `PUT profile/username`: 409 is taken (or the reader already has one), 400 is not allowed.
    public static func usernameKey(_ error: any Error) -> String? {
        switch error as? RPMError {
        case .refused(status: 409, _): "Profile_NameTaken"
        case .refused(status: 400, _): "Profile_NameNotAllowed"
        default: nil
        }
    }

    /// A refused display name (`PUT profile`). Display names are not unique, so 409 is not "taken": it means the
    /// name was changed less than ``RPMProfile/nameEvery`` ago. 400 is a length outside 2 to 40, or a name not
    /// allowed; the edit page already holds the length, so it says not allowed.
    public static func displayNameKey(_ error: any Error) -> String? {
        switch error as? RPMError {
        case .refused(status: 409, _): "Profile_NameTooSoon"
        case .refused(status: 400, _): "Profile_NameNotAllowed"
        default: nil
        }
    }

    /// A refused description (`PUT profile/bio`). 400 is a description too long or not allowed; the edit page already
    /// holds the length (``RPMBio``), so it says not allowed.
    public static func bioKey(_ error: any Error) -> String? {
        switch error as? RPMError {
        case .refused(status: 400, _): "Profile_NameNotAllowed"
        default: nil
        }
    }
}
