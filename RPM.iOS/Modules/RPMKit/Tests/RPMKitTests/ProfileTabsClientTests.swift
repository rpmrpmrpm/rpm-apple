import Testing
import Foundation
@testable import RPMKit

// The profile page's tabs: recommendations, the replies a person wrote, and the favourites they share.

private let api = URL(string: "https://api.example.com")!

private func community(
    _ handler: @escaping @Sendable (URLRequest) -> (HTTPURLResponse, Data)
) -> RPMCommunityClient {
    RPMCommunityClient(transport: Transport(
        base: api, tokens: FixedTokens(token: "t"), reach: openLine(),
        session: stubbedSession(handler)))
}

/// Keeps the last request a stubbed session saw.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: URLRequest?
    var request: URLRequest? { lock.withLock { kept } }
    func keep(_ request: URLRequest) { lock.withLock { kept = request } }
}

// ── recommendations ──

/// A recommendation is a post with `recommend` set. A kind this build does not know (a playlist) leaves the whole
/// entry out, and the rest of the page reads.
@Test func recommendationsReadAsPostsAndUnknownKindsAreLeftOut() throws {
    let page = try fixture("profile-recommendations", as: RPMFeedPage.self)
    #expect(page.items.count == 4)
    #expect(page.next == 1_790_000_100_000)
    #expect(page.items.map(\.isRecommendation) == [true, true, true, false])
    #expect(page.items[0].id == "post:1790000500000-0a1b2c3d")

    guard case .post(let song) = page.items[0], case .song(let what)? = song.recommend else {
        Issue.record("first item is not a song recommendation"); return
    }
    #expect(what.title == "Once in a Lifetime")
    #expect(what.albumId == "a-remain")
    #expect(song.body == "Play it loud.")

    guard case .post(let album) = page.items[1], case .album(let record)? = album.recommend else {
        Issue.record("second item is not an album recommendation"); return
    }
    #expect(record.year == 1980)
    #expect(record.albumKey == "3f1c9a")
    #expect(album.body.isEmpty)

    guard case .post(let station) = page.items[2], case .station(let tuned)? = station.recommend else {
        Issue.record("third item is not a station recommendation"); return
    }
    #expect(tuned.name == "Radio Paradise")
    #expect(tuned.bitrateKbps == 320)
}

/// A recommendation reads back as it was written, and the album key that the server sets is never sent.
@Test func aRecommendationWritesItsKindAndItsObject() throws {
    let album = RPMRecommend.album(RPMAlbumRef(artist: "Can", title: "Tago Mago", year: 1971))
    let data = try RPMJSON.encoder.encode(album)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["kind"] as? String == "album")
    let inner = try #require(object["album"] as? [String: Any])
    #expect(inner["title"] as? String == "Tago Mago")
    #expect(inner["year"] as? Int == 1971)
    #expect(inner["albumKey"] == nil)
    #expect(try RPMJSON.decoder.decode(RPMRecommend.self, from: data) == album)

    let unknown = #"{"kind":"playlist","playlist":{"playlistId":"p"}}"#
    #expect(throws: (any Error).self) { try RPMJSON.decoder.decode(RPMRecommend.self, from: Data(unknown.utf8)) }
}

/// A recommendation is sent as a post, with the note as its body and no song.
@Test func aRecommendationIsSentAsAPost() async throws {
    let seen = Seen()
    let client = community { request in
        seen.keep(request)
        return ok(request, #"{"ownerId":"u1","postId":"p9","body":"","recommend":{"kind":"song","song":{"artist":"A","title":"T","album":"L"}}}"#)
    }

    let song = RPMSong(artist: "A", title: "T", album: "L", albumId: nil)
    let post = try await client.post("", song: nil, recommend: .song(song), check: true)
    #expect(post.recommend == .song(song))

    let request = try #require(seen.request)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/profile/posts")
    let body = try #require(JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any])
    #expect(body["body"] as? String == "")
    #expect(body["song"] == nil)
    #expect(body["check"] as? Bool == true)
    let recommend = try #require(body["recommend"] as? [String: Any])
    #expect(recommend["kind"] as? String == "song")
    #expect((recommend["song"] as? [String: Any])?["title"] as? String == "T")
}

/// The tabs name their part of the feed; All posts asks as the page always did.
@Test func theFeedNamesTheTabItIsFor() async throws {
    let seen = Seen()
    let client = community { request in
        seen.keep(request)
        return ok(request, #"{"items":[],"next":null}"#)
    }

    _ = try await client.feed(userId: "u-ana", show: .reviews)
    #expect(seen.request?.url?.query == "limit=20&show=reviews")
    _ = try await client.feed(userId: "u-ana", before: 9, show: .recommendations)
    #expect(seen.request?.url?.query == "limit=20&show=recommendations&before=9")
    _ = try await client.feed(userId: "u-ana", show: .all)
    #expect(seen.request?.url?.query == "limit=20")
}

/// A server that ignores `show` answers the whole feed: the Reviews tab keeps only the reviews.
@Test func theReviewsTabKeepsOnlyReviewsFromAWholeFeed() throws {
    let page = try fixture("profile-feed", as: RPMFeedPage.self)
    #expect(page.items.filter(\.isReview).count == 1)
    #expect(page.items.filter(\.isRecommendation).isEmpty)
}

/// An entry that is not an object is left out, and the rest of the page reads.
@Test func aFeedEntryThatDoesNotReadIsLeftOut() throws {
    let json = #"{"items":[7,{"kind":"post","post":{"ownerId":"u1"}},{"kind":"post","post":{"ownerId":"u1","postId":"p1"}}]}"#
    let page = try RPMJSON.decoder.decode(RPMFeedPage.self, from: Data(json.utf8))
    #expect(page.items.map(\.id) == ["post:p1"])
}

// ── replies by a person ──

/// The replies a person wrote, each with its post, and the name on the "Replied to" line. A row without its post is
/// left out.
@Test func repliesByAPersonReadWithTheirPosts() async throws {
    let page = try fixture("profile-replies-by", as: RPMAuthoredReplyPage.self)
    #expect(page.items.count == 2)
    #expect(page.next == 1_790_000_400_000)

    let first = page.items[0]
    #expect(first.ownerId == "u-bo")
    #expect(first.reply.body == "Same here.")
    #expect(first.reply.myVote == 1)
    #expect(first.parent == nil)
    #expect(first.answering == "bo")

    let nested = page.items[1]
    #expect(nested.answering == "di")
    if case .album(let record)? = nested.post.recommend {
        #expect(record.title == "Remain in Light")
    } else {
        Issue.record("the post's recommendation did not read")
    }
    #expect(first.id != nested.id)

    let seen = Seen()
    let client = community { request in
        seen.keep(request)
        return ok(request, #"{"items":[]}"#)
    }
    let empty = try await client.replies(by: "u 1", before: 5)
    #expect(empty.items.isEmpty)
    #expect(empty.next == nil)
    #expect(seen.request?.url?.absoluteString.hasSuffix("/profiles/u%201/replies?limit=20&before=5") == true)
}

// ── favourites ──

/// The three sections read in one answer; a station that cannot be played is left out of its section.
@Test func favouritesReadInThreeSections() throws {
    let favorites = try fixture("profile-favorites", as: RPMFavorites.self)
    #expect(favorites.shown)
    #expect(favorites.songs.items.map(\.title) == ["Once in a Lifetime", "Vitamin C"])
    #expect(favorites.songs.next == 1_790_000_200_000)
    #expect(favorites.albums.items.first?.year == 1980)
    #expect(favorites.albums.next == nil)
    #expect(favorites.stations.items.map(\.station.name) == ["Radio Paradise"])
    #expect(!favorites.isEmpty)
    #expect(favorites.songs.items[0].item == .song(RPMSong(artist: "Talking Heads", title: "Once in a Lifetime",
                                                           album: "Remain in Light", albumId: "a-remain")))

    let hidden = try RPMJSON.decoder.decode(RPMFavorites.self, from: Data(#"{"shown":false}"#.utf8))
    #expect(!hidden.shown)
    #expect(hidden.isEmpty)
}

/// Show all reads the section's own route, and the next page is added after the first without repeats.
@Test func showAllReadsOneSection() async throws {
    let seen = Seen()
    let client = community { request in
        seen.keep(request)
        return ok(request, #"{"items":[{"artist":"Can","title":"Vitamin C","album":"Ege Bamyasi","addedAt":1},{"artist":"Can","title":"Spoon","album":"Ege Bamyasi","addedAt":0}],"next":null}"#)
    }

    let first = try fixture("profile-favorites", as: RPMFavorites.self).songs
    let more: RPMFavoritePage<RPMFavoriteSong> = try await client.favorites(of: "u-ana", before: first.next)
    #expect(seen.request?.url?.path == "/profiles/u-ana/favorites/songs")
    #expect(seen.request?.url?.query == "limit=30&before=1790000200000")

    let whole = first.adding(more)
    #expect(whole.items.map(\.title) == ["Once in a Lifetime", "Vitamin C", "Spoon"])
    #expect(whole.next == nil)
}

/// The switch and the hearts use their own routes; a heart is sent with its names and its two times.
@Test func theFavouritesSwitchAndHeartsUseTheirRoutes() async throws {
    let seen = Seen()
    let client = community { request in
        seen.keep(request)
        let body = request.url?.path == "/profile/favorites-sharing"
            ? #"{"userId":"u1","sharesFavorites":true,"favoritesSince":77}"# : ""
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(body.utf8))
    }

    let mine = try await client.setSharesFavorites(true)
    #expect(mine.sharesFavorites)
    #expect(mine.favoritesSince == 77)
    #expect(seen.request?.httpMethod == "PUT")

    let song = RPMSong(artist: "A", title: "T", album: "L", albumId: nil)
    try await client.sendFavorites([.song(song, on: true, changedAt: 5, addedAt: 4)])
    let request = try #require(seen.request)
    #expect(request.url?.path == "/profile/favorites")
    let body = try #require(JSONSerialization.jsonObject(with: request.bodyData) as? [String: Any])
    let item = try #require((body["items"] as? [[String: Any]])?.first)
    #expect(item["kind"] as? String == "song")
    #expect(item["on"] as? Bool == true)
    #expect(item["changedAt"] as? Int == 5)
    #expect(item["addedAt"] as? Int == 4)
    #expect(item["album"] as? String == "L")
    #expect(item["year"] == nil)
}

/// A profile from a server without the switch reads as not sharing.
@Test func aProfileWithoutTheFavouritesSwitchDoesNotShare() throws {
    let profile = try fixture("profile-page", as: RPMProfile.self)
    #expect(!profile.sharesFavorites)
    #expect(profile.favoritesSince == 0)
}

/// Two changes to one heart are the same subject, whatever the case of the names.
@Test func aHeartsSubjectIgnoresCase() {
    let song = RPMSong(artist: "Can", title: "Spoon", album: "Ege Bamyasi", albumId: nil)
    let loud = RPMSong(artist: "CAN", title: "spoon", album: "ege bamyasi", albumId: nil)
    let on = RPMFavoriteChange.song(song, on: true, changedAt: 1, addedAt: 1)
    let off = RPMFavoriteChange.song(loud, on: false, changedAt: 2, addedAt: 0)
    #expect(on.subject == off.subject)
    let album = RPMFavoriteChange.album(RPMAlbumRef(artist: "Can", title: "Spoon", year: 0), on: true,
                                        changedAt: 1, addedAt: 1)
    #expect(album.subject != on.subject)
}
