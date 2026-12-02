import Foundation

/// RPM's shared entry for one record.
///
/// The id is minted server-side from what the tags say, so an album has to be
/// resolved before anything else can be asked about it. A client that already
/// holds an id skips straight to the reviews.
public struct RPMAlbum: Codable, Hashable, Sendable, Identifiable {
    public let albumId: String
    public let artist: String
    public let title: String
    public let year: Int
    public let catno: String?
    public let discogsReleaseId: String?
    public let reviewCount: Int
    public let commentCount: Int
    public let averageRating: Double
    public let ratingCount: Int
    public let musicBrainzReleaseId: String?
    public let barcode: String?

    /// Every pressing of one album shares this, which is what "read what people
    /// wrote about every pressing" is asked with.
    public let groupId: String?

    public var id: String { albumId }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albumId              = try c.decode(String.self, forKey: .albumId)
        artist               = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        title                = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        year                 = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        catno                = try c.decodeIfPresent(String.self, forKey: .catno)
        discogsReleaseId     = try c.decodeIfPresent(String.self, forKey: .discogsReleaseId)
        reviewCount          = try c.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        commentCount         = try c.decodeIfPresent(Int.self, forKey: .commentCount) ?? 0
        averageRating        = try c.decodeIfPresent(Double.self, forKey: .averageRating) ?? 0
        ratingCount          = try c.decodeIfPresent(Int.self, forKey: .ratingCount) ?? 0
        musicBrainzReleaseId = try c.decodeIfPresent(String.self, forKey: .musicBrainzReleaseId)
        barcode              = try c.decodeIfPresent(String.self, forKey: .barcode)
        groupId              = try c.decodeIfPresent(String.self, forKey: .groupId)
    }
}

/// One catalogue id an album answers to.
public struct RPMAlbumAlias: Codable, Hashable, Sendable {
    public let namespace: String
    public let value: String
    public let createdAt: Int64
}

/// What somebody wrote about a record.
public struct RPMReview: Codable, Hashable, Sendable {
    public let albumId: String
    public let userId: String
    public let authorName: String
    public let hasAvatar: Bool

    /// Halves of a star, doubled: 1 to 10.
    public let rating: Int

    public let body: String
    public let createdAt: Int64
    public let updatedAt: Int64
    public let ups: Int
    public let downs: Int
    public let score: Int

    /// This reader's own vote: 1 up, -1 down, 0 none.
    public let myVote: Int

    /// The author's account was deleted: the name is empty and ``authorShown`` says
    /// "Deleted user". False when the server does not send the field.
    public let authorDeleted: Bool

    /// The author supports rpm: their name is drawn in gold. False when the server does not send the field.
    public let authorSupporter: Bool

    /// The author is one of rpm's developers (``RPMProfile/developer``): their name is drawn in the developers'
    /// colour, with the code mark. False when the server does not send the field.
    public let authorDeveloper: Bool

    /// The name to draw.
    public var authorShown: String { authorDeleted ? Loc.get("Community_DeletedUser") : authorName }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authorSupporter = try c.decodeIfPresent(Bool.self, forKey: .authorSupporter) ?? false
        authorDeveloper = try c.decodeIfPresent(Bool.self, forKey: .authorDeveloper) ?? false
        albumId    = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        userId     = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName) ?? ""
        hasAvatar  = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        rating     = try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        body       = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        createdAt  = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt  = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        ups        = try c.decodeIfPresent(Int.self, forKey: .ups) ?? 0
        downs      = try c.decodeIfPresent(Int.self, forKey: .downs) ?? 0
        score      = try c.decodeIfPresent(Int.self, forKey: .score) ?? 0
        myVote     = try c.decodeIfPresent(Int.self, forKey: .myVote) ?? 0
        authorDeleted = try c.decodeIfPresent(Bool.self, forKey: .authorDeleted) ?? false
    }
}

public struct RPMReviewPage: Codable, Sendable {
    public let items: [RPMReview]
    public let page: Int
    public let pageSize: Int
    public let total: Int
    public let sort: String

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items    = try c.decodeIfPresent([RPMReview].self, forKey: .items) ?? []
        page     = try c.decodeIfPresent(Int.self, forKey: .page) ?? 0
        pageSize = try c.decodeIfPresent(Int.self, forKey: .pageSize) ?? 0
        total    = try c.decodeIfPresent(Int.self, forKey: .total) ?? 0
        sort     = try c.decodeIfPresent(String.self, forKey: .sort) ?? ""
    }
}

public struct RPMComment: Codable, Hashable, Sendable, Identifiable {
    public let albumId: String
    public let commentId: String
    public let userId: String
    public let authorName: String
    public let hasAvatar: Bool
    public let body: String
    public let createdAt: Int64

    /// As on ``RPMReview/authorDeleted``.
    public let authorDeleted: Bool

    /// The name to draw.
    public var authorShown: String { authorDeleted ? Loc.get("Community_DeletedUser") : authorName }

    public var id: String { commentId }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albumId    = try c.decodeIfPresent(String.self, forKey: .albumId) ?? ""
        commentId  = try c.decode(String.self, forKey: .commentId)
        userId     = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName) ?? ""
        hasAvatar  = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        body       = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        createdAt  = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        authorDeleted = try c.decodeIfPresent(Bool.self, forKey: .authorDeleted) ?? false
    }
}

public struct RPMProfile: Codable, Hashable, Sendable {
    public let userId: String
    public let displayName: String
    public let hasAvatar: Bool
    public let avatarUpdatedAt: Int64

    /// MILLISECONDS, not seconds. The rest of this API stamps in unix seconds
    /// and this one field does not: a fresh account reads 1787870345843.
    /// Treating it as seconds dates every profile to the year 58,600.
    public let createdAt: Int64

    /// Whether this person supports rpm, for the mark beside their name.
    /// Defaults to false, so a profile without the field reports nobody and does
    /// not fail to parse. The server omits it entirely on a fresh profile.
    public let supporter: Bool

    // The fields below belong to the profile page. Every one is optional on the wire, so a profile
    // from a server without the page still reads, and shows no banner, no song and no counts.

    public let hasBanner: Bool
    public let bannerUpdatedAt: Int64

    /// What this person is playing now. Nil when nothing is, when it is older than the server's
    /// limit, or when they have turned sharing off.
    public private(set) var listening: RPMListening?

    /// How many albums and tracks are in their collection, as their app last reported.
    public private(set) var counts: RPMCounts?

    /// Where the caller stands with this person.
    public let friendship: RPMFriendship

    /// The caller has blocked this person.
    public let blocked: Bool

    /// Whether the person shares what they are listening to. Only the caller's own profile
    /// (`GET profile`) carries it; on anyone else's it reads true.
    public let sharesListening: Bool

    /// What the owner's page is drawn on, as the server stores it. See ``RPMPageGround``.
    public private(set) var pageGround: String

    /// Where the banner comes from: `photo` (the banner photo, or none) or `listening` (a photo of the artist the
    /// owner is playing). Empty reads as `photo`.
    public private(set) var bannerSource: String

    /// The badges unlocked, by id, oldest first. See ``RPMProfileBadges``.
    public private(set) var badges: [String]

    /// The badge shown under the name, or empty.
    public private(set) var badge: String

    /// The badge's colour, `#RRGGBB`, or empty for the first of ``RPMProfileBadges/colours``.
    public private(set) var badgeColour: String

    /// The @username, lower case, without the "@". It is unique, chosen once and never changed, and it is what
    /// other people write after "@" to name this person in a post. Empty until it is chosen. See ``RPMUsername``.
    public let username: String

    /// When the display name was last changed, in MILLISECONDS; 0 when it never was. Only the caller's own profile
    /// carries it. The name can be changed once every ``nameEvery``.
    public let displayNameChangedAt: Int64

    /// One of rpm's developers. Only the admin site makes somebody one; nothing in the app sets it.
    public let developer: Bool

    /// What the person wrote about themselves, shown under the badges on their page; empty when they wrote nothing.
    /// Up to ``RPMBio/most`` characters on up to ``RPMBio/lines`` lines, as the server keeps it (``RPMBio/clean(_:)``).
    public let bio: String

    /// Whether the person shows the songs, albums and stations they hearted on their page (the Favourites tab). Off
    /// until they turn it on; a profile from a server without the switch reads false.
    public let sharesFavorites: Bool

    /// When the switch was last turned on, in MILLISECONDS; 0 while it is off. Only the caller's own profile carries
    /// it. A phone that has not sent its hearts under this time sends them all (the first publish).
    public let favoritesSince: Int64

    /// Whether the person shows when they are online: the dot beside their name. Off until they turn it on; only the
    /// caller's own profile (`GET profile`) carries it, and a profile without it reads false.
    public let sharesPresence: Bool

    /// Whether the person is online now: signed in with rpm running, seen by the server in the last five minutes. Nil
    /// when they do not share it (or a block stands between the two), and on a server without the dot: no dot then.
    public let online: Bool?

    /// Whether a supporter's photo sparkles on their page. On unless they turned it off; a profile without it reads
    /// true. The gold ring stays either way.
    public let glow: Bool

    /// Whether the banner is a photo of the artist the owner is playing.
    public var bannerFollowsListening: Bool { bannerSource == "listening" }

    /// How long a display name stands before it can be changed again, in milliseconds: 14 days, as the server holds
    /// it.
    public static let nameEvery: Int64 = 14 * 24 * 60 * 60 * 1000

    /// When the display name may be changed again, in milliseconds; 0 when it may be changed now. The first change
    /// from the name the server made up is free: ``displayNameChangedAt`` is 0 then.
    public var nameNextChangeAt: Int64 {
        displayNameChangedAt > 0 ? displayNameChangedAt + Self.nameEvery : 0
    }

    /// Whether the display name was changed less than ``nameEvery`` before `now`, and stays as it is until
    /// ``nameNextChangeAt``.
    public func nameLocked(now: Date = Date()) -> Bool {
        nameNextChangeAt > Int64(now.timeIntervalSince1970 * 1000)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId          = try c.decode(String.self, forKey: .userId)
        displayName     = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        hasAvatar       = try c.decodeIfPresent(Bool.self, forKey: .hasAvatar) ?? false
        avatarUpdatedAt = try c.decodeIfPresent(Int64.self, forKey: .avatarUpdatedAt) ?? 0
        createdAt       = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        supporter       = try c.decodeIfPresent(Bool.self, forKey: .supporter) ?? false
        hasBanner       = try c.decodeIfPresent(Bool.self, forKey: .hasBanner) ?? false
        bannerUpdatedAt = try c.decodeIfPresent(Int64.self, forKey: .bannerUpdatedAt) ?? 0
        listening       = try c.decodeIfPresent(RPMListening.self, forKey: .listening)
        counts          = try c.decodeIfPresent(RPMCounts.self, forKey: .counts)
        friendship      = try c.decodeIfPresent(RPMFriendship.self, forKey: .friendship) ?? .none
        blocked         = try c.decodeIfPresent(Bool.self, forKey: .blocked) ?? false
        sharesListening = try c.decodeIfPresent(Bool.self, forKey: .sharesListening) ?? true
        pageGround      = try c.decodeIfPresent(String.self, forKey: .pageGround) ?? ""
        bannerSource    = try c.decodeIfPresent(String.self, forKey: .bannerSource) ?? ""
        badges          = try c.decodeIfPresent([String].self, forKey: .badges) ?? []
        badge           = try c.decodeIfPresent(String.self, forKey: .badge) ?? ""
        badgeColour     = try c.decodeIfPresent(String.self, forKey: .badgeColour) ?? ""
        username        = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayNameChangedAt = try c.decodeIfPresent(Int64.self, forKey: .displayNameChangedAt) ?? 0
        developer       = try c.decodeIfPresent(Bool.self, forKey: .developer) ?? false
        bio             = try c.decodeIfPresent(String.self, forKey: .bio) ?? ""
        sharesFavorites = try c.decodeIfPresent(Bool.self, forKey: .sharesFavorites) ?? false
        favoritesSince  = try c.decodeIfPresent(Int64.self, forKey: .favoritesSince) ?? 0
        sharesPresence  = try c.decodeIfPresent(Bool.self, forKey: .sharesPresence) ?? false
        online          = try c.decodeIfPresent(Bool.self, forKey: .online)
        glow            = try c.decodeIfPresent(Bool.self, forKey: .glow) ?? true
    }

    /// The same profile with the page's look changed: what the sample page keeps, as the server cannot. A nil
    /// value keeps what there is.
    public func with(pageGround: String? = nil, bannerSource: String? = nil, badges: [String]? = nil,
                     badge: String? = nil, badgeColour: String? = nil) -> RPMProfile {
        var copy = self
        if let pageGround { copy.pageGround = pageGround }
        if let bannerSource { copy.bannerSource = bannerSource }
        if let badges { copy.badges = badges }
        if let badge { copy.badge = badge }
        if let badgeColour { copy.badgeColour = badgeColour }
        return copy
    }

    /// The same profile with the sample's counts and song where it has none of its own. See ``RPMProfileSample``.
    public func filled(from sample: RPMProfileSample) -> RPMProfile {
        var copy = self
        if copy.counts == nil { copy.counts = sample.counts }
        if copy.listening == nil { copy.listening = sample.listening }
        if copy.badge.isEmpty { copy.badge = sample.badge }
        if copy.badgeColour.isEmpty { copy.badgeColour = sample.badgeColour }
        return copy
    }
}

/// How a review list is ordered. The values are the sort tabs on the album page.
public enum RPMReviewSort: String, Sendable, CaseIterable {
    case votes, date, length, positive, negative
}

/// `cloud/devices` answers `{"devices":[...]}`, not a bare array.
struct DevicesResponse: Decodable {
    let devices: [CloudDevice]?
}
