import SwiftUI
import RPMKit

/// The tabs of a profile page, under the header and above the feed. The Android app's `ProfileTab` has the same tabs
/// in the same order.
public enum ProfileTab: String, CaseIterable, Sendable, PageTab {
    /// Posts and reviews mixed, newest first, with the post box on the reader's own page.
    case all

    /// Only the person's album reviews.
    case reviews

    /// The songs, albums and stations the person hearted, when they share them.
    case favorites

    /// The replies the person wrote, each with the post it answers.
    case replies

    /// The songs, albums and stations the person recommends.
    case recommendations

    public var label: String {
        switch self {
        case .all: Loc.get("Rpm_Profile_TabAll")
        case .reviews: Loc.get("Rpm_Profile_TabReviews")
        case .favorites: Loc.get("Rpm_Profile_TabFavorites")
        case .replies: Loc.get("Rpm_Profile_TabReplies")
        case .recommendations: Loc.get("Rpm_Profile_TabRecommendations")
        }
    }

    var mark: some View {
        Text(glyph).font(RPMFont.icon(14))
    }

    private var glyph: String {
        switch self {
        case .all: Glyph.feed
        case .reviews: Glyph.star
        case .favorites: Glyph.heart
        case .replies: Glyph.reply
        case .recommendations: Glyph.bullhorn
        }
    }
}

/// One tab's list as the page holds it: what was read, the `before` of the next page, and whether it was read.
public struct ProfileShelf<Item> {
    public var items: [Item]

    /// The `before` of the next page; nil when there is no more.
    public var next: Int64?

    /// Whether the list was read. False while it is read and after a failed read, so a list that could not be read
    /// is not shown as an empty one.
    public var answered: Bool

    /// Why the list could not be read; it takes the place of the list.
    public var trouble: String?

    public var hasMore: Bool { next != nil }

    public init(items: [Item] = [], next: Int64? = nil, answered: Bool = false, trouble: String? = nil) {
        self.items = items
        self.next = next
        self.answered = answered
        self.trouble = trouble
    }
}

/// What the tabs other than All posts show. All posts is the page's own feed.
public struct ProfileTabsShown {
    public var reviews = ProfileShelf<RPMFeedItem>()
    public var recommendations = ProfileShelf<RPMFeedItem>()
    public var replies = ProfileShelf<RPMAuthoredReply>()

    /// The favourites, read in one answer; its sections page on their own.
    public var favorites: RPMFavorites?
    public var favoritesAnswered = false
    public var favoritesTrouble: String?

    /// The own page's switch is on its way to the server.
    public var switching = false

    public init() {}
}

// ── what the rows of a recommendation do ──

/// Finds a record's cover by its artist and title: the reader's own copy's, or one found on the internet. Nil when
/// there is none.
public typealias AlbumCoverSource = @MainActor (_ artist: String, _ album: String, _ edge: CGFloat) async -> Image?

/// What a tap on a recommended or hearted song, album or station does: play the song or the station, or open the
/// reader's own copy of the album. Nil when it can do nothing here, and the row then has no press state.
public typealias RecommendedTap = @MainActor (RPMRecommend) -> (() -> Void)?

private struct AlbumCoverKey: EnvironmentKey {
    static var defaultValue: AlbumCoverSource? { nil }
}

private struct RecommendedTapKey: EnvironmentKey {
    static var defaultValue: RecommendedTap? { nil }
}

extension EnvironmentValues {
    /// The covers of recommended and hearted songs and albums. Set by the app where profile pages and the Feed tab are
    /// shown; without it the rows show the record mark.
    public var albumCover: AlbumCoverSource? {
        get { self[AlbumCoverKey.self] }
        set { self[AlbumCoverKey.self] = newValue }
    }

    /// What a recommended or hearted row does when it is tapped. See ``RecommendedTap``.
    public var recommendedTap: RecommendedTap? {
        get { self[RecommendedTapKey.self] }
        set { self[RecommendedTapKey.self] = newValue }
    }
}
