import Foundation

/// The profile page's calls: the banner, what is playing, a page's feed, posts, replies, votes,
/// friends, notifications and blocks. Reads of a page work without a token; everything else needs
/// one.
extension RPMCommunityClient {
    // Profile

    /// The address of somebody's banner, as an absolute URL, with the stamp in it as for
    /// ``avatar(for:)``. Nil when they have none.
    public func banner(for profile: RPMProfile) -> URL? {
        guard profile.hasBanner, !profile.userId.isEmpty else { return nil }

        var path = "profiles/\(escaped(profile.userId))/banner"
        if profile.bannerUpdatedAt > 0 { path += "?v=\(profile.bannerUpdatedAt)" }

        return URL(string: path, relativeTo: transport.base)?.absoluteURL
    }

    /// The address of a person's photo when only their id is known, as on a reply or a
    /// notification. Without the stamp, so the server's short cache applies. Nil when they have none.
    public func avatar(userId: String, hasAvatar: Bool) -> URL? {
        guard hasAvatar, !userId.isEmpty else { return nil }
        return URL(string: "profiles/\(escaped(userId))/avatar", relativeTo: transport.base)?.absoluteURL
    }

    /// Sets the caller's photo. JPEG, PNG or WebP, at most 512 KB.
    @discardableResult
    public func setAvatar(_ bytes: Data, contentType: String) async throws -> RPMProfile {
        try await transport.upload("POST", "profile/avatar", bytes: bytes, contentType: contentType,
                                   as: RPMProfile.self)
    }

    public func deleteAvatar() async throws {
        try await transport.sendVoid("DELETE", "profile/avatar")
    }

    /// Sets the caller's banner. JPEG, PNG or WebP, at most 2 MB.
    @discardableResult
    public func setBanner(_ bytes: Data, contentType: String) async throws -> RPMProfile {
        try await transport.upload("POST", "profile/banner", bytes: bytes, contentType: contentType,
                                   as: RPMProfile.self)
    }

    public func deleteBanner() async throws {
        try await transport.sendVoid("DELETE", "profile/banner")
    }

    /// Turns sharing of what is playing on or off for every device of this account. Off also
    /// clears what is shown now.
    public func setSharesListening(_ on: Bool) async throws {
        struct Body: Encodable { let sharesListening: Bool }
        try await transport.sendVoid("PUT", "profile/sharing", body: Body(sharesListening: on))
    }

    /// What the caller is playing now. The server ignores it while sharing is off.
    public func setListening(_ song: RPMSong) async throws {
        try await transport.sendVoid("PUT", "profile/listening", body: song)
    }

    public func clearListening() async throws {
        try await transport.sendVoid("DELETE", "profile/listening")
    }

    /// Turns the dot beside the caller's name on or off (``RPMProfile/sharesPresence``). On also marks the caller
    /// online now; off clears when they were last seen, so the dot goes at once.
    public func setSharesPresence(_ on: Bool) async throws {
        struct Body: Encodable { let sharesPresence: Bool }
        try await transport.sendVoid("PUT", "profile/presence-sharing", body: Body(sharesPresence: on))
    }

    /// The heartbeat: the caller is here, with rpm running. The server keeps it only while the dot is on, so it may be
    /// sent without knowing the switch.
    public func notePresence() async throws {
        try await transport.sendVoid("PUT", "profile/presence")
    }

    /// The caller is gone: signed out. The dot turns grey at once rather than after five minutes.
    public func clearPresence() async throws {
        try await transport.sendVoid("DELETE", "profile/presence")
    }

    /// Turns the sparkles around a supporter's photo on or off (``RPMProfile/glow``).
    public func setGlow(_ on: Bool) async throws {
        struct Body: Encodable { let glow: Bool }
        try await transport.sendVoid("PUT", "profile/glow", body: Body(glow: on))
    }

    /// What the caller's page is drawn on. See ``RPMPageGround``.
    public func setPageGround(_ ground: RPMPageGround) async throws {
        struct Body: Encodable { let ground: String }
        try await transport.sendVoid("PUT", "profile/ground", body: Body(ground: ground.wire))
    }

    /// Where the caller's banner comes from: a photo of the artist they are playing, or their banner photo.
    public func setBannerSource(listening: Bool) async throws {
        struct Body: Encodable { let source: String }
        try await transport.sendVoid("PUT", "profile/banner-source", body: Body(source: listening ? "listening" : "photo"))
    }

    /// Sends the badges this phone worked out (``RPMProfileBadges/unlocked(albums:tracks:genreAlbums:)``) and the
    /// one to show. The server adds `unlocked` to what it holds, never removes one, and notifies the caller of each
    /// one it did not hold yet.
    ///
    /// The server answers with the badges alone (`{ badges, badge, badgeColour }`), not the whole profile: read as a
    /// profile, the answer had no `userId`, and every badge save said the server sent something unreadable.
    @discardableResult
    public func setBadges(_ unlocked: [String], badge: String, badgeColour: String) async throws -> RPMBadgesAnswer {
        struct Body: Encodable { let unlocked: [String]; let badge: String; let badgeColour: String }
        return try await transport.send("PUT", "profile/badges",
                                        body: Body(unlocked: unlocked, badge: badge, badgeColour: badgeColour),
                                        as: RPMBadgesAnswer.self)
    }

    /// Sets the caller's @username, once and for good. Send it as ``RPMUsername/normal(_:)`` gives it. The server
    /// refuses with 409 when somebody has it or the caller already has one, and with 400 for a name that is not a
    /// username or not allowed. See ``RPMNameTrouble/usernameKey(_:)``.
    @discardableResult
    public func setUsername(_ username: String) async throws -> RPMProfile {
        struct Body: Encodable { let username: String }
        return try await transport.send("PUT", "profile/username", body: Body(username: username),
                                        as: RPMProfile.self)
    }

    /// Sets the description under the caller's badges (``RPMProfile/bio``); an empty one removes it. Returns it as
    /// the server keeps it (``RPMBio/clean(_:)``). The server refuses with 400 a description longer than
    /// ``RPMBio/most`` characters or ``RPMBio/lines`` lines, or one with a word that is not allowed. See
    /// ``RPMNameTrouble/bioKey(_:)``.
    @discardableResult
    public func setBio(_ bio: String) async throws -> String {
        struct Body: Encodable { let bio: String }
        struct Kept: Decodable { let bio: String? }
        return try await transport.send("PUT", "profile/bio", body: Body(bio: bio), as: Kept.self).bio ?? ""
    }

    /// Whether the caller could take `username` now. Nil when it could not be asked, for example from a server
    /// without the route: the save then decides, and the edit page does not stop the reader.
    public func usernameAvailable(_ username: String) async -> RPMNameAvailability? {
        try? await transport.get("profile/username-available?username=" + escaped(username),
                                 as: RPMNameAvailability.self)
    }

    /// Whose @username this is, for a tapped mention. Nil when it is nobody's (404), or could not be asked.
    public func person(username: String) async -> RPMPersonByUsername? {
        guard !username.isEmpty else { return nil }
        return try? await transport.get("people/by-username/" + escaped(username), as: RPMPersonByUsername.self)
    }

    /// The size of the caller's collection, for the counts on their page.
    public func setCounts(albums: Int, tracks: Int) async throws {
        struct Body: Encodable { let albums: Int; let tracks: Int }
        try await transport.sendVoid("PUT", "profile/counts", body: Body(albums: albums, tracks: tracks))
    }

    // Feed and posts

    /// A page of a person's feed: their posts and reviews, newest first.
    ///
    /// A server that does not know `show` answers the whole feed, so a caller asking for one part keeps only that
    /// part of the answer (``RPMFeedItem/isReview``, ``RPMFeedItem/isRecommendation``).
    ///
    /// - Parameters:
    ///   - before: the `next` of the page before; nil for the first page.
    ///   - show: which part of the feed; ``RPMFeedShow/all`` is not named in the address.
    public func feed(userId: String, before: Int64? = nil, limit: Int = 20,
                     show: RPMFeedShow = .all) async throws -> RPMFeedPage {
        var path = "profiles/\(escaped(userId))/feed?limit=\(limit)"
        if show != .all { path += "&show=" + show.rawValue }
        if let before { path += "&before=\(before)" }
        return try await transport.get(path, as: RPMFeedPage.self)
    }

    /// A page of the replies a person wrote, newest first, each with the post it is under.
    ///
    /// - Parameter before: the `next` of the page before; nil for the first page.
    public func replies(by userId: String, before: Int64? = nil, limit: Int = 20) async throws -> RPMAuthoredReplyPage {
        var path = "profiles/\(escaped(userId))/replies?limit=\(limit)"
        if let before { path += "&before=\(before)" }
        return try await transport.get(path, as: RPMAuthoredReplyPage.self)
    }

    // Favourites

    /// The first page of each of a person's favourites sections, and whether they share them at all.
    public func favorites(of userId: String) async throws -> RPMFavorites {
        try await transport.get("profiles/\(escaped(userId))/favorites", as: RPMFavorites.self)
    }

    /// The next page of one favourites section, for Show all. The section is the one `Item` belongs to:
    /// `let page: RPMFavoritePage<RPMFavoriteSong> = try await favorites(of: id, before: next)`.
    ///
    /// - Parameter before: the `next` of the page before.
    public func favorites<Item: RPMFavoriteItem>(of userId: String, before: Int64?,
                                                 limit: Int = 30) async throws -> RPMFavoritePage<Item> {
        var path = "profiles/\(escaped(userId))/favorites/\(Item.kind.rawValue)?limit=\(limit)"
        if let before { path += "&before=\(before)" }
        return try await transport.get(path, as: RPMFavoritePage<Item>.self)
    }

    /// Turns the caller's Favourites tab on or off. Off also takes every published heart off the server. Answers the
    /// caller's own profile, with ``RPMProfile/favoritesSince`` set when it was turned on.
    @discardableResult
    public func setSharesFavorites(_ on: Bool) async throws -> RPMProfile {
        struct Body: Encodable { let sharesFavorites: Bool }
        return try await transport.send("PUT", "profile/favorites-sharing", body: Body(sharesFavorites: on),
                                        as: RPMProfile.self)
    }

    /// Sends hearts put on and taken off, at most ``favoritesBatch`` at a time. The server keeps nothing while the
    /// caller's switch is off.
    public func sendFavorites(_ items: [RPMFavoriteChange]) async throws {
        struct Body: Encodable { let items: [RPMFavoriteChange] }
        try await transport.sendVoid("PUT", "profile/favorites", body: Body(items: items))
    }

    /// The most hearts one ``sendFavorites(_:)`` takes. The server refuses a longer list whole.
    public static let favoritesBatch = 200

    /// A page of everyone's posts and album reviews, newest first: the Feed tab. A page can come back empty
    /// while `next` is set, when everything on it was by someone blocked: keep reading.
    ///
    /// - Parameter before: the `next` of the page before; nil for the first page.
    public func everyone(before: Int64? = nil, limit: Int = 20) async throws -> RPMFeedPage {
        var path = "feed?limit=\(limit)"
        if let before { path += "&before=\(before)" }
        return try await transport.get(path, as: RPMFeedPage.self)
    }

    /// Posts on the caller's own page.
    ///
    /// - Parameter check: when true, a post the server finds may offend is not posted. The server answers 422
    ///   (``mayOffend``) and the app asks the writer first; "Post anyway" sends it again without the check.
    ///
    /// - Parameter recommend: makes the post a recommendation, with `body` as its note, which may be empty. A post
    ///   has a song or a recommendation, not both.
    @discardableResult
    public func post(_ body: String, song: RPMSong?, recommend: RPMRecommend? = nil,
                     check: Bool = false) async throws -> RPMPost {
        struct Body: Encodable { let body: String; let song: RPMSong?; let recommend: RPMRecommend?; let check: Bool? }
        return try await transport.send("POST", "profile/posts",
                                        body: Body(body: body, song: song, recommend: recommend,
                                                   check: check ? true : nil),
                                        as: RPMPost.self)
    }

    /// What the server answers a checked post or reply that may offend: it was not posted.
    public static let mayOffend = 422

    /// Whether `error` is the server holding back a checked post or reply that may offend (``mayOffend``).
    public static func isMayOffend(_ error: any Error) -> Bool {
        guard let refused = error as? RPMError, case .refused(status: Self.mayOffend, _) = refused else { return false }
        return true
    }

    public func deletePost(_ postId: String) async throws {
        try await transport.sendVoid("DELETE", "profile/posts/\(escaped(postId))")
    }

    /// - Parameter value: 1 up, -1 down, 0 to take the vote back.
    @discardableResult
    public func vote(on post: RPMPost, value: Int) async throws -> RPMPost {
        struct Body: Encodable { let value: Int }
        return try await transport.send(
            "POST", "\(postPath(post.ownerId, post.postId))/vote", body: Body(value: value), as: RPMPost.self)
    }

    /// One post by its ids, on anybody's page and however old: the post a notification names.
    ///
    /// Nil when the post is gone: deleted, on another owner's page, or hidden because the reader and the owner
    /// block each other. Any other answer is thrown, so a failure is never read as a post that is gone.
    public func post(ownerId: String, postId: String) async throws -> RPMPost? {
        do {
            return try await transport.get(postPath(ownerId, postId), as: RPMPost.self)
        } catch RPMError.refused(status: 404, _) {
            return nil
        }
    }

    // Replies

    /// Every reply under a post, oldest first. See ``RPMReplyTree`` for the thread.
    public func replies(ownerId: String, postId: String) async throws -> [RPMReply] {
        try await transport.get("\(postPath(ownerId, postId))/replies", as: RPMRepliesPage.self).items
    }

    /// - Parameters:
    ///   - parentId: the reply this answers; nil for a reply to the post itself.
    ///   - check: as on ``post(_:song:recommend:check:)``: a reply that may offend is not posted, and the server answers 422.
    @discardableResult
    public func reply(ownerId: String, postId: String, parentId: String?, body: String,
                      check: Bool = false) async throws -> RPMReply {
        struct Body: Encodable { let body: String; let parentId: String?; let check: Bool? }
        return try await transport.send(
            "POST", "\(postPath(ownerId, postId))/replies",
            body: Body(body: body, parentId: parentId, check: check ? true : nil),
            as: RPMReply.self)
    }

    public func deleteReply(ownerId: String, postId: String, replyId: String) async throws {
        try await transport.sendVoid("DELETE", "\(postPath(ownerId, postId))/replies/\(escaped(replyId))")
    }

    @discardableResult
    public func vote(ownerId: String, on reply: RPMReply, value: Int) async throws -> RPMReply {
        struct Body: Encodable { let value: Int }
        return try await transport.send(
            "POST", "\(postPath(ownerId, reply.postId))/replies/\(escaped(reply.replyId))/vote",
            body: Body(value: value), as: RPMReply.self)
    }

    private func postPath(_ ownerId: String, _ postId: String) -> String {
        "profiles/\(escaped(ownerId))/posts/\(escaped(postId))"
    }

    // Friends

    /// Asks to be friends. If that person already asked the caller, this accepts instead.
    public func requestFriend(_ userId: String) async throws {
        try await transport.sendVoid("POST", "friends/\(escaped(userId))")
    }

    public func acceptFriend(_ userId: String) async throws {
        try await transport.sendVoid("POST", "friends/\(escaped(userId))/accept")
    }

    /// Cancels the caller's request, declines theirs, or ends a friendship.
    public func removeFriend(_ userId: String) async throws {
        try await transport.sendVoid("DELETE", "friends/\(escaped(userId))")
    }

    public func friends() async throws -> RPMFriends {
        try await transport.get("friends", as: RPMFriends.self)
    }

    // Notifications

    /// A page of the caller's notifications, newest first.
    public func notifications(before: String? = nil) async throws -> RPMNotificationPage {
        var path = "notifications"
        if let before { path += "?before=" + escaped(before) }
        return try await transport.get(path, as: RPMNotificationPage.self)
    }

    public func unreadNotifications() async throws -> Int {
        try await transport.get("notifications/unread", as: RPMUnread.self).unread
    }

    /// Marks this notification and every older one as read.
    public func markNotificationsRead(upTo id: String) async throws {
        struct Body: Encodable { let upTo: String }
        try await transport.sendVoid("POST", "notifications/read", body: Body(upTo: id))
    }

    // Push

    /// Tells the server this phone's device token belongs to the account signed in.
    ///
    /// - Parameter environment: `production` or `sandbox`, the APNs server the token is from.
    public func registerPushDevice(token: String, environment: String, appVersion: String) async throws {
        struct Body: Encodable { let token, platform, environment, appVersion: String }
        try await transport.sendVoid("PUT", "push/device", body: Body(
            token: token, platform: "ios", environment: environment, appVersion: appVersion))
    }

    /// Tells the server to forget a device token. Sent without a sign-in, because the token can be
    /// another account's, and because it is removed after a sign-out too, when there is no session.
    public func removePushDevice(token: String) async throws {
        try await transport.sendWithoutSignIn("DELETE", "push/device/\(escaped(token))")
    }

    // Blocks

    /// Blocks a person. It also ends a friendship or a request between the two.
    public func block(_ userId: String) async throws {
        try await transport.sendVoid("POST", "blocks/\(escaped(userId))")
    }

    public func unblock(_ userId: String) async throws {
        try await transport.sendVoid("DELETE", "blocks/\(escaped(userId))")
    }

    public func blocked() async throws -> [RPMPerson] {
        try await transport.get("blocks", as: RPMPeople.self).items
    }
}

/// The replies of one post as a tree, built from each reply's `parentId`.
///
/// The server sends every reply of a post in one flat list, oldest first. A reply whose parent is
/// missing from the list (deleted with nothing under it) is shown at the top level, so no reply
/// is lost.
public struct RPMReplyTree: Sendable {
    /// One reply and how deep it is: 0 for a reply to the post.
    public struct Line: Sendable, Identifiable {
        public let reply: RPMReply
        public let depth: Int
        public var id: String { reply.replyId }
    }

    /// Every reply in reading order: each one followed by the replies under it.
    public let lines: [Line]

    public init(postId: String, replies: [RPMReply]) {
        let known = Set(replies.map(\.replyId))
        var children: [String: [RPMReply]] = [:]
        for reply in replies {
            let parent = known.contains(reply.parentId) ? reply.parentId : postId
            children[parent, default: []].append(reply)
        }

        var lines: [Line] = []
        // An explicit stack and not recursion: a thread can be deep.
        var stack: [(RPMReply, Int)] = (children[postId] ?? []).reversed().map { ($0, 0) }
        var seen = Set<String>()
        while let (reply, depth) = stack.popLast() {
            guard seen.insert(reply.replyId).inserted else { continue }
            lines.append(Line(reply: reply, depth: depth))
            for child in (children[reply.replyId] ?? []).reversed() {
                stack.append((child, depth + 1))
            }
        }
        self.lines = lines
    }
}
