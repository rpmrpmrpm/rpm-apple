import Foundation
import RPMKit
import RPMLibrary
import RPMUI

/// Sends the reader's hearts to their profile page, for its Favourites tab, while they share their favourites
/// (``RPMProfile/sharesFavorites``). Nothing is sent while the switch is off.
///
/// **Two kinds of send.** Each heart put on or taken off on this phone waits in a queue, kept in the defaults so a
/// heart changed offline is sent later, and goes out at once with any others waiting. **The first publish** sends every
/// heart of the collection, once for each time the switch was turned on (``RPMProfile/favoritesSince``), from this
/// phone or from another device. The server keeps the newest change of each heart, so a heart sent twice is harmless.
///
/// Stations are not sent: the server reads the saved stations it already holds. The Android phone's publisher is the
/// same.
@MainActor
final class FavoritesPublisher {
    private let community: RPMCommunityClient
    private let store: UserDefaults

    init(community: RPMCommunityClient, store: UserDefaults = .standard) {
        self.community = community
        self.store = store
    }

    /// The account the queue is for, and whether it shares its favourites, as its own profile last said.
    private var userId = ""
    private var shares = false

    /// The hearts changed on this phone that the server has not taken yet, oldest first, one per heart.
    private var waiting: [RPMFavoriteChange] = []
    private var sending = false
    private var publishing = false

    /// The own profile as it was last taken, and when. A read of the collection asks again only after a while: the
    /// collection's size changes many times while it is read.
    private(set) var profile: RPMProfile?
    private var profileAt = Date.distantPast

    /// The profile last taken for `userId`, while it is recent.
    func recentProfile(of userId: String) -> RPMProfile? {
        guard let profile, profile.userId == userId, Date().timeIntervalSince(profileAt) < 10 * 60 else { return nil }
        return profile
    }

    private static func queueKey(_ userId: String) -> String { "profile.favorites.queue." + userId }
    private static func publishedKey(_ userId: String) -> String { "profile.favorites.published-for." + userId }

    /// Takes the reader's own profile as the server holds it. Returns whether the first publish is due: the switch is
    /// on, and this phone has not sent every heart since it was turned on.
    ///
    /// - Parameter fresh: false for the profile ``recentProfile(of:)`` gave back, which keeps its age.
    func note(_ profile: RPMProfile, fresh: Bool = true) -> Bool {
        if fresh {
            self.profile = profile
            profileAt = Date()
        }
        if profile.userId != userId {
            userId = profile.userId
            waiting = readQueue()
        }
        shares = profile.sharesFavorites
        guard shares else {
            // Off: the server took every heart off the page, and keeps none sent now.
            waiting = []
            writeQueue()
            return false
        }
        return store.string(forKey: Self.publishedKey(userId)) != String(profile.favoritesSince)
    }

    /// A heart put on or taken off on this phone. A newer change of the same heart replaces one still waiting.
    func changed(_ change: RPMFavoriteChange) {
        guard shares, !userId.isEmpty else { return }
        waiting.removeAll { $0.subject == change.subject }
        waiting.append(change)
        writeQueue()
        Task { await flush() }
    }

    /// Sends what waits, in batches the server takes. A failure keeps the rest for the next change or the next read
    /// of the profile.
    func flush() async {
        guard shares, !sending, !waiting.isEmpty else { return }
        sending = true
        defer { sending = false }
        while shares, !waiting.isEmpty {
            let batch = Array(waiting.prefix(RPMCommunityClient.favoritesBatch))
            do { try await community.sendFavorites(batch) } catch { return }
            // Only what was sent is taken off: a change made while it was on its way stays.
            waiting.removeAll { batch.contains($0) }
            writeQueue()
        }
    }

    /// The first publish: every heart of the collection, in batches. Noted as done for `since` only when every batch
    /// was taken, so a publish cut short starts again next time.
    func publishAll(_ hearts: [RPMFavoriteChange], since: Int64) async {
        guard shares, !publishing, !userId.isEmpty else { return }
        publishing = true
        defer { publishing = false }
        let account = userId
        let size = RPMCommunityClient.favoritesBatch
        for start in stride(from: 0, to: hearts.count, by: size) {
            let part = Array(hearts[start..<min(start + size, hearts.count)])
            do { try await community.sendFavorites(part) } catch { return }
            guard shares, userId == account else { return }
        }
        store.set(String(since), forKey: Self.publishedKey(account))
    }

    private func readQueue() -> [RPMFavoriteChange] {
        guard let data = store.data(forKey: Self.queueKey(userId)) else { return [] }
        return (try? JSONDecoder().decode([RPMFavoriteChange].self, from: data)) ?? []
    }

    private func writeQueue() {
        guard !userId.isEmpty else { return }
        if let data = try? JSONEncoder().encode(waiting) { store.set(data, forKey: Self.queueKey(userId)) }
    }
}

extension AppModel {
    /// Now, in milliseconds, as the community API counts time.
    static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Reads the reader's own profile, or takes the one given, and sends the hearts that are due: all of them after
    /// the switch was turned on, then the ones changed since. The first publish needs the reader's own collection on
    /// screen: a borrowed one is someone else's, and the starter tracks are nobody's.
    func publishFavorites(_ given: RPMProfile? = nil) async {
        guard let who else { return }
        let mine: RPMProfile
        var fresh = true
        if let given {
            mine = given
        } else if let recent = favoritesPublish.recentProfile(of: who.userId) {
            mine = recent
            fresh = false
        } else {
            guard let read = try? await community.profile() else { return }
            mine = read
        }
        guard mine.userId == who.userId else { return }
        let due = favoritesPublish.note(mine, fresh: fresh)
        if due, viewing.isOwn, !albums.isEmpty, !StarterTracks.isStarterShelf(albums) {
            await favoritesPublish.publishAll(allHearts(), since: mine.favoritesSince)
        }
        await favoritesPublish.flush()
    }

    /// Every song and record of the reader's own collection that has a heart.
    private func allHearts() -> [RPMFavoriteChange] {
        let now = Self.nowMillis
        let marks = session.library.marks
        let songs = marks.marked(in: albums).compactMap { track -> RPMFavoriteChange? in
            guard case .song(let song)? = RPMRecommend.of(track) else { return nil }
            let ticks = marks.markedAt(track.rpmId)
            let added = ticks > 0 ? Int64(UtcTicks.date(ticks).timeIntervalSince1970 * 1000) : now
            return .song(song, on: true, changedAt: now, addedAt: added)
        }
        // A record's mark keeps no time on this phone: it is sent as hearted now.
        let records = albums.filter { isMarked($0) }.compactMap { album -> RPMFavoriteChange? in
            guard case .album(let ref)? = RPMRecommend.of(album) else { return nil }
            return .album(ref, on: true, changedAt: now, addedAt: now)
        }
        return songs + records
    }

    /// Queues a song's heart for the profile page, after the store took it.
    func publishHeart(_ track: CloudTrack, _ on: Bool) {
        guard case .song(let song)? = RPMRecommend.of(track) else { return }
        let now = Self.nowMillis
        favoritesPublish.changed(.song(song, on: on, changedAt: now, addedAt: on ? now : 0))
    }

    /// Queues a record's heart for the profile page, after the store took it.
    func publishHeart(_ album: CloudAlbum, _ on: Bool) {
        guard case .album(let ref)? = RPMRecommend.of(album) else { return }
        let now = Self.nowMillis
        favoritesPublish.changed(.album(ref, on: on, changedAt: now, addedAt: on ? now : 0))
    }
}
