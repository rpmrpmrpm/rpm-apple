import Foundation

// The wire types of the profile page's tabs: recommendations, the replies a person wrote, and the favourites they
// share. Times are Unix MILLISECONDS, as everywhere in the community API.
//
// Every field that is not needed to draw a row is read with a default, as the other community types are. A row that
// cannot be drawn (an unknown kind of recommendation, a station without a stream) is left out of its list, and the
// rest of the list still reads.

/// Which part of a person's feed is asked for: `GET profiles/{id}/feed?show=`.
public enum RPMFeedShow: String, Sendable, CaseIterable {
    /// Posts and reviews mixed, as the page shows them under All posts.
    case all

    /// Only the person's album reviews.
    case reviews

    /// Only the posts that recommend something.
    case recommendations
}

/// An album named by its artist and title, as a recommendation carries it.
public struct RPMAlbumRef: Codable, Hashable, Sendable {
    /// The album artist.
    public let artist: String
    public let title: String

    /// 0 when it is not known.
    public let year: Int

    /// The community's id of the album (`RpmAlbums`), when the app knew it.
    public let albumId: String?

    /// The album key every app uses for covers and marks. The server sets it; the apps never send it.
    public let albumKey: String?

    public init(artist: String, title: String, year: Int, albumId: String? = nil, albumKey: String? = nil) {
        self.artist = artist
        self.title = title
        self.year = year
        self.albumId = albumId
        self.albumKey = albumKey
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist   = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        title    = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        year     = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        albumId  = try c.decodeIfPresent(String.self, forKey: .albumId)
        albumKey = try c.decodeIfPresent(String.self, forKey: .albumKey)
    }
}

/// What a recommendation points at: a song, an album or a radio station.
///
/// **A kind this build does not know fails to decode**, and so does the post that carries it. The feed then leaves
/// the whole entry out (``RPMFeedPage``), so an old app never draws a recommendation of nothing. The server also knows
/// a `playlist` kind, which is closed for now; this build does not draw it.
public enum RPMRecommend: Hashable, Sendable {
    case song(RPMSong)
    case album(RPMAlbumRef)
    case station(CloudListenedStation)

    /// The kind as the server names it.
    public var kind: String {
        switch self {
        case .song: "song"
        case .album: "album"
        case .station: "station"
        }
    }

    /// A key for a list of these: the kind and the names, folded to lower case, or a station's id.
    public var key: String {
        switch self {
        case .song(let song):
            "song:" + [song.artist, song.title, song.album].map { $0.lowercased() }.joined(separator: "\u{1F}")
        case .album(let album):
            "album:" + [album.artist, album.title].map { $0.lowercased() }.joined(separator: "\u{1F}")
        case .station(let station):
            "station:" + station.uuid.lowercased()
        }
    }
}

extension RPMRecommend: Codable {
    private enum CodingKeys: String, CodingKey { case kind, song, album, station }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        switch kind {
        case "song": self = .song(try c.decode(RPMSong.self, forKey: .song))
        case "album": self = .album(try c.decode(RPMAlbumRef.self, forKey: .album))
        case "station": self = .station(try c.decode(CloudListenedStation.self, forKey: .station))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c,
                                                   debugDescription: "unknown recommendation kind '\(kind)'")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case .song(let song): try c.encode(song, forKey: .song)
        case .album(let album): try c.encode(album, forKey: .album)
        case .station(let station): try c.encode(station, forKey: .station)
        }
    }
}

/// An entry of a list that is read one entry at a time: an entry that does not decode is nil, and the list keeps the
/// others.
struct RPMLenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

// ── the replies a person wrote ──

/// The author of the reply that a reply answers.
public struct RPMReplyParent: Decodable, Hashable, Sendable {
    public let userId: String
    public let authorName: String
    public let authorDeleted: Bool

    public var authorShown: String { authorDeleted ? Loc.get("Community_DeletedUser") : authorName }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId        = try c.decodeIfPresent(String.self, forKey: .userId) ?? ""
        authorName    = try c.decodeIfPresent(String.self, forKey: .authorName) ?? ""
        authorDeleted = try c.decodeIfPresent(Bool.self, forKey: .authorDeleted) ?? false
    }

    private enum CodingKeys: String, CodingKey { case userId, authorName, authorDeleted }
}

/// A reply a person wrote, with the post it is under: one row of the Replies tab.
public struct RPMAuthoredReply: Hashable, Sendable, Identifiable {
    public let reply: RPMReply

    /// The page the thread is on: the post's owner.
    public let ownerId: String
    public let post: RPMPost

    /// Who wrote the reply this one answers; nil for a reply to the post itself.
    public let parent: RPMReplyParent?

    public var id: String { post.postId + ":" + reply.replyId }

    /// The name on the "Replied to" line: the author of the reply it answers, or of the post.
    public var answering: String { parent?.authorShown ?? post.authorShown }

    public init(reply: RPMReply, ownerId: String, post: RPMPost, parent: RPMReplyParent?) {
        self.reply = reply
        self.ownerId = ownerId
        self.post = post
        self.parent = parent
    }

    /// The same row with the reply changed, after a vote.
    public func with(reply: RPMReply) -> RPMAuthoredReply {
        RPMAuthoredReply(reply: reply, ownerId: ownerId, post: post, parent: parent)
    }
}

/// A page of the replies a person wrote, newest first. A row without its reply or its post is left out.
public struct RPMAuthoredReplyPage: Decodable, Sendable {
    public let items: [RPMAuthoredReply]

    /// The `before` for the next page; nil at the end.
    public let next: Int64?

    private struct Entry: Decodable {
        let item: RPMAuthoredReply?

        private enum CodingKeys: String, CodingKey { case reply, ownerId, post, parent }

        init(from decoder: any Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self),
                  let reply = try? c.decodeIfPresent(RPMReply.self, forKey: .reply),
                  let post = try? c.decodeIfPresent(RPMPost.self, forKey: .post)
            else {
                item = nil
                return
            }
            // `try?` on an optional gives one optional: nil when the field is missing or does not read.
            let owner: String? = try? c.decodeIfPresent(String.self, forKey: .ownerId)
            let parent: RPMReplyParent? = try? c.decodeIfPresent(RPMReplyParent.self, forKey: .parent)
            item = RPMAuthoredReply(reply: reply, ownerId: owner ?? post.ownerId, post: post, parent: parent)
        }
    }

    private enum CodingKeys: String, CodingKey { case items, next }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([Entry].self, forKey: .items)?.compactMap(\.item) ?? []
        next = try c.decodeIfPresent(Int64.self, forKey: .next)
    }

    public init(items: [RPMAuthoredReply], next: Int64?) {
        self.items = items
        self.next = next
    }
}

// ── favourites ──

/// The three sections of the Favourites tab, by the name the server's `favorites/{kind}` route takes.
public enum RPMFavoriteKind: String, Sendable, CaseIterable {
    case songs, albums, stations
}

/// One entry of a favourites section.
public protocol RPMFavoriteItem: Decodable, Hashable, Sendable {
    /// The section the entry is in.
    static var kind: RPMFavoriteKind { get }

    /// A key for a list of these.
    var key: String { get }

    /// When it was hearted, in milliseconds; the order of the section.
    var addedAt: Int64 { get }

    /// The entry as a recommendation draws it: the same row, the same tap.
    var item: RPMRecommend { get }
}

public struct RPMFavoriteSong: RPMFavoriteItem {
    public static let kind = RPMFavoriteKind.songs

    public let artist: String
    public let title: String
    public let album: String
    public let albumId: String?
    public let addedAt: Int64

    public var key: String { item.key }
    public var item: RPMRecommend { .song(RPMSong(artist: artist, title: title, album: album, albumId: albumId)) }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist  = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        title   = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        album   = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId)
        addedAt = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case artist, title, album, albumId, addedAt }
}

public struct RPMFavoriteAlbum: RPMFavoriteItem {
    public static let kind = RPMFavoriteKind.albums

    public let artist: String
    public let title: String
    public let year: Int
    public let albumId: String?
    public let albumKey: String
    public let addedAt: Int64

    public var key: String { albumKey.isEmpty ? item.key : "album:" + albumKey }
    public var item: RPMRecommend {
        .album(RPMAlbumRef(artist: artist, title: title, year: year, albumId: albumId,
                           albumKey: albumKey.isEmpty ? nil : albumKey))
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artist   = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        title    = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        year     = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        albumId  = try c.decodeIfPresent(String.self, forKey: .albumId)
        albumKey = try c.decodeIfPresent(String.self, forKey: .albumKey) ?? ""
        addedAt  = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case artist, title, year, albumId, albumKey, addedAt }
}

/// A saved station. A station that cannot be played (no id, name or stream) does not decode, and its section leaves it
/// out.
public struct RPMFavoriteStation: RPMFavoriteItem {
    public static let kind = RPMFavoriteKind.stations

    public let station: CloudListenedStation
    public let addedAt: Int64

    public var key: String { item.key }
    public var item: RPMRecommend { .station(station) }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        station = try c.decode(CloudListenedStation.self, forKey: .station)
        addedAt = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case station, addedAt }
}

/// A page of one favourites section, newest first.
public struct RPMFavoritePage<Item: RPMFavoriteItem>: Decodable, Sendable {
    public var items: [Item]

    /// The `before` for the next page; nil at the end.
    public var next: Int64?

    public init(items: [Item] = [], next: Int64? = nil) {
        self.items = items
        self.next = next
    }

    private enum CodingKeys: String, CodingKey { case items, next }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([RPMLenient<Item>].self, forKey: .items)?.compactMap(\.value) ?? []
        next = try c.decodeIfPresent(Int64.self, forKey: .next)
    }

    /// This page with the next one after it. An entry already on this page is not added twice.
    public func adding(_ more: RPMFavoritePage<Item>) -> RPMFavoritePage<Item> {
        let known = Set(items.map(\.key))
        return RPMFavoritePage(items: items + more.items.filter { !known.contains($0.key) }, next: more.next)
    }
}

/// What `GET profiles/{id}/favorites` answers: whether the person shares their favourites, and the first page of each
/// section.
public struct RPMFavorites: Decodable, Sendable {
    /// False when the owner has not turned sharing on, or when the reader and the owner block each other. The
    /// sections are empty then.
    public let shown: Bool
    public var songs: RPMFavoritePage<RPMFavoriteSong>
    public var albums: RPMFavoritePage<RPMFavoriteAlbum>
    public var stations: RPMFavoritePage<RPMFavoriteStation>

    public var isEmpty: Bool { songs.items.isEmpty && albums.items.isEmpty && stations.items.isEmpty }

    public init(shown: Bool, songs: RPMFavoritePage<RPMFavoriteSong> = .init(),
                albums: RPMFavoritePage<RPMFavoriteAlbum> = .init(),
                stations: RPMFavoritePage<RPMFavoriteStation> = .init()) {
        self.shown = shown
        self.songs = songs
        self.albums = albums
        self.stations = stations
    }

    private enum CodingKeys: String, CodingKey { case shown, songs, albums, stations }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shown    = try c.decodeIfPresent(Bool.self, forKey: .shown) ?? false
        songs    = try c.decodeIfPresent(RPMFavoritePage<RPMFavoriteSong>.self, forKey: .songs) ?? .init()
        albums   = try c.decodeIfPresent(RPMFavoritePage<RPMFavoriteAlbum>.self, forKey: .albums) ?? .init()
        stations = try c.decodeIfPresent(RPMFavoritePage<RPMFavoriteStation>.self, forKey: .stations) ?? .init()
    }
}

/// One heart put on or taken off, as `PUT profile/favorites` takes it. Kept on the phone until it is sent, so it is
/// `Codable` both ways.
public struct RPMFavoriteChange: Codable, Hashable, Sendable {
    /// `song` or `album`.
    public let kind: String
    public let on: Bool

    /// When the heart changed, by this phone's clock, in milliseconds. The newest change wins on the server.
    public let changedAt: Int64

    /// When it was hearted, in milliseconds.
    public let addedAt: Int64
    public let artist: String
    public let title: String
    public let album: String?
    public let year: Int?
    public let albumId: String?

    public static func song(_ song: RPMSong, on: Bool, changedAt: Int64, addedAt: Int64) -> RPMFavoriteChange {
        RPMFavoriteChange(kind: "song", on: on, changedAt: changedAt, addedAt: addedAt, artist: song.artist,
                          title: song.title, album: song.album, year: nil, albumId: song.albumId)
    }

    public static func album(_ album: RPMAlbumRef, on: Bool, changedAt: Int64, addedAt: Int64) -> RPMFavoriteChange {
        RPMFavoriteChange(kind: "album", on: on, changedAt: changedAt, addedAt: addedAt, artist: album.artist,
                          title: album.title, album: nil, year: album.year, albumId: album.albumId)
    }

    /// The same heart, for telling a newer change from an older one in a queue.
    public var subject: String { kind + "\u{1F}" + artist.lowercased() + "\u{1F}" + title.lowercased()
        + "\u{1F}" + (album ?? "").lowercased() }
}
