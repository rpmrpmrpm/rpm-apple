import Foundation

/// "Show less from this user" on the Feed tab: of each person the reader sees less of, only one entry in ``every``
/// stays, counted from their newest. The others are left out on this phone; nothing is sent to the server. It is the
/// Android app's `thinned()`.
///
/// The people are kept in the defaults under the key the Android app uses (``key``), one user id per line.
public enum RPMFeedThinning {
    /// One in this many of a person's entries stays on the feed once the reader sees less of them.
    public static let every = 4

    /// The defaults key that holds the people seen less of (`feed.less`).
    public static let key = "feed.less"

    /// The entries of `items` that stay, in their own order. An entry by somebody in `less` stays when it is that
    /// person's first, fifth, ninth and so on, counted in the order of `items` (newest first on the feed). Everybody
    /// else's entries all stay.
    ///
    /// - Parameter author: the user id of an entry's writer.
    public static func thinned<Item>(_ items: [Item], less: Set<String>, author: (Item) -> String) -> [Item] {
        guard !less.isEmpty else { return items }
        var seen: [String: Int] = [:]
        return items.filter { item in
            let writer = author(item)
            guard less.contains(writer) else { return true }
            let count = seen[writer, default: 0]
            seen[writer] = count + 1
            return count % every == 0
        }
    }

    /// The people seen less of, read back from the defaults value. Nil or an empty string is nobody. Blank lines are
    /// left out.
    public static func people(stored: String?) -> Set<String> {
        let lines = (stored ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return Set(lines.filter { !$0.isEmpty })
    }

    /// The value kept in the defaults for `people`: one user id per line, sorted, so the same people always give the
    /// same value.
    public static func stored(_ people: Set<String>) -> String {
        people.sorted().joined(separator: "\n")
    }
}

extension RPMFeedItem {
    /// Who wrote the entry: the post's owner, or the review's author.
    public var authorId: String {
        switch self {
        case .post(let post): post.ownerId
        case .review(let shown): shown.review.userId
        }
    }
}

extension Array where Element == RPMFeedItem {
    /// The feed with less of the people in `less` (``RPMFeedThinning``).
    public func thinned(less: Set<String>) -> [RPMFeedItem] {
        RPMFeedThinning.thinned(self, less: less, author: \.authorId)
    }
}
