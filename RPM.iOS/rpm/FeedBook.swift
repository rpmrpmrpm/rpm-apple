import Foundation
import Observation
import RPMKit
import RPMUI
import RPMLibrary

/// Everyone's posts and album reviews, newest first: the Feed tab. It is the Android app's `FeedBook`.
///
/// While the server has no feed (404, or the 401 it answers for a route it does not have), a test build shows the
/// sample's posts and reviews, with the reader's own sample posts among them (``RPMProfileSample/everyone``).
///
/// The people the reader sees less of ("Show less from this user", ``lessFrom``) are kept on this phone only, and the
/// feed shown keeps one in four of their entries (``shown``, ``RPMFeedThinning``).
@MainActor
@Observable
final class FeedBook {
    /// The reader's name, id, photo and supporter's mark, as their sample posts carry them.
    struct Me {
        let name: String
        let userId: String
        let hasAvatar: Bool
        let supporter: Bool
    }

    private let community: RPMCommunityClient
    private let sample: (() -> RPMProfileSample?)?

    /// The reader as their own page shows them, for their sample posts: read before the sample is built.
    private let me: @MainActor () async -> Me?

    init(community: RPMCommunityClient, sample: (() -> RPMProfileSample?)?, me: @escaping @MainActor () async -> Me?) {
        self.community = community
        self.sample = sample
        self.me = me
        lessFrom = RPMFeedThinning.people(stored: store.string(forKey: RPMFeedThinning.key))
    }

    private let store = UserDefaults.standard

    /// The people the reader sees less of, by user id (`feed.less`). Kept on this phone only; nothing is sent.
    private(set) var lessFrom: Set<String> = []

    /// The feed as the Feed tab shows it: ``items`` with less of the people in ``lessFrom``.
    var shown: [RPMFeedItem] { items.thinned(less: lessFrom) }

    private(set) var items: [RPMFeedItem] = []
    private(set) var next: Int64?
    private(set) var answered = false
    private(set) var trouble: String?
    private(set) var isSample = false

    private var newest = 0
    private var readingMore = false

    func read() async {
        newest += 1
        let ticket = newest
        do {
            let page = try await community.everyone()
            guard ticket == newest else { return }
            isSample = false
            items = page.items
            next = page.next
            answered = true
            trouble = nil
        } catch let missing where PersonPage.isMissingRoute(missing) {
            guard ticket == newest else { return }
            guard let shown = sample?() else {
                trouble = Loc.get("Rpm_Profile_Offline")
                return
            }
            isSample = true
            let reader = await me()
            let own: [RPMFeedItem] = shown.feed.items.compactMap { item in
                guard case .post(let post) = item else { return nil }
                return .post(post.by(ownerId: reader?.userId ?? "", name: reader?.name ?? "",
                                     hasAvatar: reader?.hasAvatar == true, supporter: reader?.supporter == true))
            }
            items = (shown.everyone + own).sorted { $0.createdAt > $1.createdAt }
            next = nil
            answered = true
            trouble = nil
        } catch {
            guard ticket == newest else { return }
            trouble = (error as? RPMError)?.userMessage(refused: Loc.get("Rpm_Profile_Offline")) ?? Loc.get("Rpm_Profile_Offline")
        }
    }

    /// Reads the next page. A page that comes back empty while more follow (everything on it was by someone blocked)
    /// is passed over, so the list never stops on it.
    func more() async {
        guard !readingMore else { return }
        readingMore = true
        defer { readingMore = false }
        let ticket = newest
        while let before = next {
            guard let page = try? await community.everyone(before: before), ticket == newest else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            next = page.next
            if !page.items.isEmpty { return }
        }
    }

    /// Votes on a post. On the sample feed it counts here only, so the keys can be tried.
    func vote(_ post: RPMPost, _ value: Int) async {
        let changed: RPMPost
        if isSample {
            changed = post.voted(value)
        } else {
            guard let said = try? await community.vote(on: post, value: value) else { return }
            changed = said
        }
        replace(.post(changed))
    }

    /// Votes on a review. On the sample feed nothing is sent, as the server has no such review.
    func voteReview(_ shown: RPMFeedReview, _ value: Int) async {
        guard !isSample,
              let changed = try? await community.vote(albumId: shown.review.albumId, userId: shown.review.userId, value: value)
        else { return }
        replace(.review(RPMFeedReview(review: changed, albumArtist: shown.albumArtist,
                                      albumTitle: shown.albumTitle, albumYear: shown.albumYear)))
    }

    /// Reports a post from its corner menu, or the person who wrote it (`aboutPerson`), with the reason picked on the
    /// report sheet and the reader's note. A report on the person carries the post that was in front of the reader, so
    /// whoever reads it sees what made the reader report them. Returns why the report failed, or nil when it was sent.
    /// On the sample feed nothing is sent.
    func report(_ post: RPMPost, aboutPerson: Bool, reason: RPMReportReason, note: String) async -> String? {
        guard !isSample else { return nil }
        let target: RPMReportTarget = aboutPerson
            ? .user(userId: post.ownerId, ownerId: post.ownerId, postId: post.postId)
            : .post(ownerId: post.ownerId, postId: post.postId)
        do {
            try await community.report(target, reason: reason, note: note)
            return nil
        } catch {
            return (error as? RPMError)?.userMessage(refused: Loc.get("Rpm_Profile_Offline")) ?? Loc.get("Rpm_Profile_Offline")
        }
    }

    // ── the post's menu ──

    /// Shows less from a person (`less`), or as much as before: Show less from this user, and its Undo.
    func showLess(_ userId: String, _ less: Bool) {
        if less { lessFrom.insert(userId) } else { lessFrom.remove(userId) }
        store.set(RPMFeedThinning.stored(lessFrom), forKey: RPMFeedThinning.key)
    }

    /// Blocks a person: their posts and reviews leave the feed at once. Returns why the block failed, or nil when it
    /// was taken. On the sample feed it is kept here only.
    func block(_ userId: String) async -> String? {
        if !isSample {
            do { try await community.block(userId) } catch { return message(error) }
        }
        items.removeAll { $0.authorId == userId }
        return nil
    }

    /// Takes a block back, from the bar's Undo, and reads the feed again so the person's posts return.
    func unblock(_ userId: String) async {
        if !isSample { try? await community.unblock(userId) }
        await read()
    }

    /// Deletes one of the reader's own posts: it leaves the feed at once. Returns why the delete failed, or nil when it
    /// is gone. On the sample feed it goes from here only.
    func delete(_ post: RPMPost) async -> String? {
        if !isSample {
            do { try await community.deletePost(post.postId) } catch { return message(error) }
        }
        items.removeAll { $0.id == RPMFeedItem.post(post).id }
        return nil
    }

    private func message(_ error: any Error) -> String {
        (error as? RPMError)?.userMessage(refused: Loc.get("Rpm_Profile_Offline")) ?? Loc.get("Rpm_Profile_Offline")
    }

    private func replace(_ item: RPMFeedItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
    }
}

extension AppModel {
    /// The reader's own copy of a reviewed album, matched by artist and title; nil when it is not in their collection.
    func album(for shown: RPMFeedReview) -> CloudAlbum? {
        let artist = Self.plain(shown.albumArtist)
        let title = Self.plain(shown.albumTitle)
        guard !title.isEmpty else { return nil }
        return albums.first { Self.plain($0.album) == title && Self.plain($0.artist) == artist }
    }

    /// The reader's own copy of a record, by its artist and title, as for a review.
    func album(artist: String, title: String) -> CloudAlbum? {
        let artist = Self.plain(artist)
        let title = Self.plain(title)
        guard !title.isEmpty else { return nil }
        return albums.first { Self.plain($0.album) == title && Self.plain($0.artist) == artist }
    }

    /// The reader's own copy of a song: its record, and where on it the song is. The song's artist may be the
    /// record's or the song's own, as on a compilation. Nil when it is not in the collection.
    func ownCopy(of song: RPMSong) -> (album: CloudAlbum, at: Int)? {
        let title = Self.plain(song.title)
        let artist = Self.plain(song.artist)
        let record = Self.plain(song.album)
        guard !title.isEmpty else { return nil }
        for album in albums where record.isEmpty || Self.plain(album.album) == record {
            let byRecord = Self.plain(album.artist) == artist
            if let at = album.tracks.firstIndex(where: {
                Self.plain($0.title) == title && (byRecord || Self.plain($0.artist) == artist)
            }) {
                return (album, at)
            }
        }
        return nil
    }

    private static func plain(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
