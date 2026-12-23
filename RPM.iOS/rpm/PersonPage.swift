import Foundation
import Observation
import RPMKit
import RPMUI

/// One person's page: their profile, their feed, and the thread that is open on it. The reader's own page opens from
/// the Feed tab's profile key; a name tapped on a post or a review opens one for that person.
///
/// **The newest read wins, not the last one to answer**, as on ``ArtistPosts``: each read of the
/// page takes a number, and its answer is used only while no newer read has started.
@MainActor
@Observable
final class PersonPage: Identifiable {
    private let community: RPMCommunityClient
    let userId: String
    let isOwn: Bool

    nonisolated var id: String { userId }

    /// The sample page for a server that has no profile pages yet; nil in a listener's build.
    private let sample: (() -> RPMProfileSample?)?

    init(community: RPMCommunityClient, userId: String, isOwn: Bool,
         sample: (() -> RPMProfileSample?)? = nil) {
        self.community = community
        self.userId = userId
        self.isOwn = isOwn
        self.sample = sample
    }

    /// Whether the page shows the sample: read from a server that has no feed route yet, the reader's own page with
    /// the sample's posts, or a sample person's page. Writes then fail as they would, except the page's look (the
    /// banner's source, the background and the badge), which is kept here so it can be tried.
    private(set) var isSample = false
    private var sampled: RPMProfileSample?

    /// Whether an error means the server has no such route: 404, or the 401 the live server
    /// answers for a route it does not have, even to a caller whose own profile was just read.
    static func isMissingRoute(_ error: any Error) -> Bool {
        switch error as? RPMError {
        case .unauthorized: true
        case .refused(status: 404, _): true
        default: false
        }
    }

    private(set) var profile: RPMProfile?
    private(set) var feed: [RPMFeedItem] = []

    /// The `before` of the next feed page; nil when there is no more.
    private(set) var next: Int64?

    /// Whether the feed has been read. False while it is read and after a failed read.
    private(set) var answered = false
    private(set) var trouble: String?
    private(set) var sending = false
    var draft = ""
    var withSong = false

    /// A post to open with its replies once the page is read: a post tapped on the Feed tab.
    var pendingPost: RPMPost?

    /// Whether the edit page opens once the page is read: a badge notification tapped, in the bell or as a push.
    /// The page opens it when this and ``answered`` are both true, and clears it first.
    var pendingEdit = false

    private var newest = 0
    private var readingMore = false

    // ── the tabs ──

    /// The tab shown. Every page opens on All posts.
    var tab = ProfileTab.all

    /// What the tabs other than All posts hold. Each is read the first time its tab is shown, and kept while the page
    /// is open.
    private(set) var tabs = ProfileTabsShown()

    /// A number per tab, as ``newest`` for the page: an answer is used only while no newer read of its tab started.
    private var tabTickets: [ProfileTab: Int] = [:]

    /// The tabs reading their next page now.
    private var tabsReadingMore: Set<ProfileTab> = []
    private var favoritesReadingMore: Set<RPMFavoriteKind> = []

    var photo: URL? { profile.flatMap(community.avatar(for:)) }
    var banner: URL? { profile.flatMap(community.banner(for:)) }

    // ── reading ──

    /// Reads the profile and the first page of the feed.
    func read() async {
        newest += 1
        let ticket = newest
        do {
            async let first = community.feed(userId: userId)
            let found: RPMProfile?
            if isOwn {
                found = try await community.profile()
            } else {
                found = try await community.publicProfile(userId: userId)
            }
            let page: RPMFeedPage
            do {
                page = try await first
            } catch let missing where Self.isMissingRoute(missing) {
                guard let shown = sampled ?? sample?() else { throw missing }
                sampled = shown
                guard ticket == newest else { return }
                if !isOwn {
                    // A sample person's page: their sample profile, and their posts and reviews from the sample feed.
                    guard let person = shown.people[userId] else { throw missing }
                    isSample = true
                    profile = person
                    feed = shown.everyone.filter { item in
                        switch item {
                        case .post(let post): post.ownerId == userId
                        case .review(let review): review.review.userId == userId
                        }
                    }
                    next = nil
                    answered = true
                    trouble = nil
                    return
                }
                isSample = true
                // What was chosen on the sample page stays: the server cannot keep it yet.
                let kept = profile
                profile = found.map { own in
                    own.filled(from: shown).with(
                        pageGround: kept.map(\.pageGround).flatMap { $0.isEmpty ? nil : $0 },
                        bannerSource: kept.map(\.bannerSource).flatMap { $0.isEmpty ? nil : $0 },
                        badges: kept?.badges,
                        badge: kept.flatMap { $0.badgeColour.isEmpty ? nil : $0.badge },
                        badgeColour: kept.map(\.badgeColour).flatMap { $0.isEmpty ? nil : $0 })
                }
                feed = shown.feed.items
                next = nil
                answered = true
                trouble = nil
                return
            }
            guard ticket == newest else { return }
            isSample = false
            profile = found
            feed = page.items
            next = page.next
            answered = true
            trouble = nil
        } catch {
            guard ticket == newest else { return }
            trouble = message(error)
        }
    }

    func more() async {
        guard let next, !readingMore else { return }
        readingMore = true
        defer { readingMore = false }
        let ticket = newest
        guard let page = try? await community.feed(userId: userId, before: next), ticket == newest else { return }
        // A post written while the page was read can appear on two pages; keep the first.
        let known = Set(feed.map(\.id))
        feed += page.items.filter { !known.contains($0.id) }
        self.next = page.next
    }

    /// Reads the profile and the shown tab again: pull to refresh.
    func refresh() async {
        await read()
        await readTab(tab, again: true)
    }

    /// Reads a tab the first time it is shown, or again with `again`. All posts is the page's own feed (``read()``).
    func readTab(_ which: ProfileTab, again: Bool = false) async {
        switch which {
        case .all: break
        case .reviews: await fill(which, \.tabs.reviews, again: again, read: reviewsPage)
        case .recommendations: await fill(which, \.tabs.recommendations, again: again, read: recommendationsPage)
        case .replies: await fill(which, \.tabs.replies, again: again, read: repliesPage)
        case .favorites: await readFavorites(again: again)
        }
    }

    /// Reads the next page of a tab, at the foot of its list.
    func moreOfTab(_ which: ProfileTab) async {
        switch which {
        case .all: await more()
        case .reviews: await extend(which, \.tabs.reviews, read: reviewsPage)
        case .recommendations: await extend(which, \.tabs.recommendations, read: recommendationsPage)
        case .replies: await extend(which, \.tabs.replies, read: repliesPage)
        case .favorites: break
        }
    }

    /// Forgets what every tab holds, so each is read again when it is shown: after a block, or an unblock.
    private func forgetTabs() {
        tabTickets = [:]
        tabs = ProfileTabsShown()
    }

    // A server that does not know `show` answers the whole feed: only the tab's own part of it is kept.

    private func reviewsPage(_ before: Int64?) async throws -> (items: [RPMFeedItem], next: Int64?) {
        let page = try await community.feed(userId: userId, before: before, show: .reviews)
        return (page.items.filter(\.isReview), page.next)
    }

    private func recommendationsPage(_ before: Int64?) async throws -> (items: [RPMFeedItem], next: Int64?) {
        let page = try await community.feed(userId: userId, before: before, show: .recommendations)
        return (page.items.filter(\.isRecommendation), page.next)
    }

    private func repliesPage(_ before: Int64?) async throws -> (items: [RPMAuthoredReply], next: Int64?) {
        let page = try await community.replies(by: userId, before: before)
        return (page.items, page.next)
    }

    /// Reads the first page of one tab's list.
    private func fill<Item>(_ which: ProfileTab, _ shelf: ReferenceWritableKeyPath<PersonPage, ProfileShelf<Item>>,
                            again: Bool,
                            read: @MainActor (Int64?) async throws -> (items: [Item], next: Int64?)) async {
        guard again || !self[keyPath: shelf].answered else { return }
        let ticket = (tabTickets[which] ?? 0) + 1
        tabTickets[which] = ticket
        do {
            let page = try await read(nil)
            guard tabTickets[which] == ticket else { return }
            self[keyPath: shelf] = ProfileShelf(items: page.items, next: page.next, answered: true)
        } catch {
            guard tabTickets[which] == ticket else { return }
            self[keyPath: shelf].trouble = tabMessage(error)
        }
    }

    /// Reads the next page of one tab's list. A page with nothing to keep (a server that ignored `show`) is passed
    /// over, a few pages at most, so the wheel at the foot does not wait for nothing.
    private func extend<Item: Identifiable>(_ which: ProfileTab,
                                            _ shelf: ReferenceWritableKeyPath<PersonPage, ProfileShelf<Item>>,
                                            read: @MainActor (Int64?) async throws -> (items: [Item], next: Int64?)) async {
        guard !tabsReadingMore.contains(which) else { return }
        tabsReadingMore.insert(which)
        defer { tabsReadingMore.remove(which) }
        let ticket = tabTickets[which] ?? 0
        for _ in 0..<5 {
            guard let before = self[keyPath: shelf].next,
                  let page = try? await read(before), tabTickets[which] == ticket else { return }
            // An entry written while the list was read can appear on two pages; keep the first.
            let known = Set(self[keyPath: shelf].items.map(\.id))
            let fresh = page.items.filter { !known.contains($0.id) }
            self[keyPath: shelf].items += fresh
            self[keyPath: shelf].next = page.next
            if !fresh.isEmpty { return }
        }
    }

    /// Why a tab could not be read: a server without its route, or an answer this build cannot read, is "not ready
    /// yet"; anything else is said as for the page.
    private func tabMessage(_ error: any Error) -> String {
        if Self.isMissingRoute(error) { return Loc.get("Rpm_Profile_TabNotReady") }
        if case .decoding? = error as? RPMError { return Loc.get("Rpm_Profile_TabNotReady") }
        if case .refused(status: let status, _)? = error as? RPMError, status >= 500 {
            return Loc.get("Rpm_Profile_TabNotReady")
        }
        return message(error)
    }

    // ── favourites ──

    private func readFavorites(again: Bool) async {
        guard again || !tabs.favoritesAnswered else { return }
        let ticket = (tabTickets[.favorites] ?? 0) + 1
        tabTickets[.favorites] = ticket
        do {
            let found = try await community.favorites(of: userId)
            guard tabTickets[.favorites] == ticket else { return }
            tabs.favorites = found
            tabs.favoritesAnswered = true
            tabs.favoritesTrouble = nil
        } catch {
            guard tabTickets[.favorites] == ticket else { return }
            tabs.favoritesTrouble = tabMessage(error)
        }
    }

    /// Reads the next page of one favourites section, for Show all.
    func moreFavorites(_ kind: RPMFavoriteKind) async {
        guard let shown = tabs.favorites, !favoritesReadingMore.contains(kind) else { return }
        favoritesReadingMore.insert(kind)
        defer { favoritesReadingMore.remove(kind) }
        let ticket = tabTickets[.favorites] ?? 0
        do {
            switch kind {
            case .songs:
                guard let before = shown.songs.next else { return }
                let page: RPMFavoritePage<RPMFavoriteSong> = try await community.favorites(of: userId, before: before)
                guard tabTickets[.favorites] == ticket else { return }
                tabs.favorites?.songs = shown.songs.adding(page)
            case .albums:
                guard let before = shown.albums.next else { return }
                let page: RPMFavoritePage<RPMFavoriteAlbum> = try await community.favorites(of: userId, before: before)
                guard tabTickets[.favorites] == ticket else { return }
                tabs.favorites?.albums = shown.albums.adding(page)
            case .stations:
                guard let before = shown.stations.next else { return }
                let page: RPMFavoritePage<RPMFavoriteStation> = try await community.favorites(of: userId,
                                                                                              before: before)
                guard tabTickets[.favorites] == ticket else { return }
                tabs.favorites?.stations = shown.stations.adding(page)
            }
        } catch {
            // The wheel stays; it asks again when it is shown again.
        }
    }

    /// Turns the own page's favourites on or off. Returns the own profile as the server now holds it, so the caller
    /// can send the hearts (the first publish); nil when the switch could not be changed, and ``editTrouble`` says
    /// why. The tab is read again either way.
    func shareFavorites(_ on: Bool) async -> RPMProfile? {
        guard isOwn, !tabs.switching else { return nil }
        tabs.switching = true
        defer { tabs.switching = false }
        do {
            return try await community.setSharesFavorites(on)
        } catch {
            editTrouble = tabMessage(error)
            return nil
        }
    }

    // ── replies ──

    func voteReply(_ item: RPMAuthoredReply, _ value: Int) async {
        guard let changed = try? await community.vote(ownerId: item.ownerId, on: item.reply, value: value),
              let index = tabs.replies.items.firstIndex(where: { $0.id == item.id })
        else { return }
        tabs.replies.items[index] = item.with(reply: changed)
    }

    // ── recommendations ──

    /// A recommendation the reader just sent from anywhere in the app: it stands at the top of All posts and of
    /// Recommendations, where they were read.
    func added(_ post: RPMPost) {
        let item = RPMFeedItem.post(post)
        if answered, !feed.contains(where: { $0.id == item.id }) { feed.insert(item, at: 0) }
        if tabs.recommendations.answered, !tabs.recommendations.items.contains(where: { $0.id == item.id }) {
            tabs.recommendations.items.insert(item, at: 0)
        }
    }

    /// A post, a recommendation or a review by its id, in whichever list holds it: for a review opened in full.
    func feedItem(id: String) -> RPMFeedItem? {
        feed.first(where: { $0.id == id }) ?? tabs.reviews.items.first(where: { $0.id == id })
            ?? tabs.recommendations.items.first(where: { $0.id == id })
    }

    /// Applies a change to every list of posts and reviews: All posts, Reviews and Recommendations.
    private func everyFeed(_ change: (inout [RPMFeedItem]) -> Void) {
        change(&feed)
        change(&tabs.reviews.items)
        change(&tabs.recommendations.items)
    }

    // ── the owner's posts ──

    /// Posts the draft. With `ask`, a post the server finds may offend is not posted: the answer is
    /// ``PostResult/mayOffend``, the draft stays, and the page asks the writer, who can post it anyway (`ask` false)
    /// or change it.
    @discardableResult
    func post(song: RPMSong?, ask: Bool = true) async -> PostResult {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOwn, !body.isEmpty, !sending else { return .nothing }
        sending = true
        defer { sending = false }
        do {
            try await community.post(body, song: withSong ? song : nil, check: ask)
            // Only the text that was sent is removed. Anything typed while it was on its way stays.
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == body { draft = "" }
            withSong = false
        } catch {
            if RPMCommunityClient.isMayOffend(error) { return .mayOffend }
            editTrouble = message(error)
            return .failed
        }
        await read()
        return .posted
    }

    /// Deletes one of the owner's posts, and closes its thread when it is open. Returns true when it is gone;
    /// otherwise ``editTrouble`` says why. On the sample page it goes from here only.
    @discardableResult
    func delete(_ post: RPMPost) async -> Bool {
        if !isSample {
            do { try await community.deletePost(post.postId) } catch { editTrouble = message(error); return false }
        }
        let id = RPMFeedItem.post(post).id
        everyFeed { items in items.removeAll { $0.id == id } }
        if openPost?.postId == post.postId { closeThread() }
        return true
    }

    func vote(_ post: RPMPost, _ value: Int) async {
        guard let changed = try? await community.vote(on: post, value: value) else { return }
        replace(.post(changed))
        if openPost?.postId == changed.postId { openPost = changed }
    }

    func voteReview(_ review: RPMReview, _ value: Int) async {
        guard let changed = try? await community.vote(albumId: review.albumId, userId: review.userId, value: value)
        else { return }
        // In All posts and in Reviews: the review can be in both.
        everyFeed { items in
            guard let index = items.firstIndex(where: {
                      if case .review(let shown) = $0 { shown.review.albumId == review.albumId && shown.review.userId == review.userId } else { false }
                  }),
                  case .review(let shown) = items[index]
            else { return }
            items[index] = .review(RPMFeedReview(review: changed, albumArtist: shown.albumArtist,
                                                 albumTitle: shown.albumTitle, albumYear: shown.albumYear))
        }
    }

    private func replace(_ item: RPMFeedItem) {
        everyFeed { items in
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        }
    }

    /// Reports one of the owner's posts, with the reason picked on the report sheet and the reader's note. Returns why
    /// the report failed, or nil when it was sent.
    func report(_ post: RPMPost, reason: RPMReportReason, note: String) async -> String? {
        do {
            try await community.report(.post(ownerId: post.ownerId, postId: post.postId), reason: reason, note: note)
            return nil
        } catch {
            return message(error)
        }
    }

    // ── the person ──

    /// Reports this person, not one thing they wrote, with the reason picked on the report sheet and the reader's
    /// note. `post` is the post that made the reader report them, when the report comes from a post's menu; it goes
    /// with the report. Returns why the report failed, or nil when it was sent. On a sample page nothing is sent.
    func reportPerson(from post: RPMPost?, reason: RPMReportReason, note: String) async -> String? {
        guard !isOwn else { return nil }
        guard !isSample else { return nil }
        do {
            try await community.report(.user(userId: userId, ownerId: post?.ownerId, postId: post?.postId),
                                       reason: reason, note: note)
            return nil
        } catch {
            return message(error)
        }
    }

    func friend(_ step: FriendStep) async {
        do {
            switch step {
            case .add: try await community.requestFriend(userId)
            case .accept: try await community.acceptFriend(userId)
            case .cancel, .decline, .remove: try await community.removeFriend(userId)
            }
        } catch {
            editTrouble = message(error)
            return
        }
        await read()
    }

    func block() async {
        do { try await community.block(userId) } catch { editTrouble = message(error); return }
        forgetTabs()
        await read()
        await readTab(tab)
    }

    func unblock() async {
        do { try await community.unblock(userId) } catch { editTrouble = message(error); return }
        forgetTabs()
        await read()
        await readTab(tab)
    }

    // ── the owner's page ──

    /// Why the last change failed: a post, a delete, a friend step, a block, the photo, the banner
    /// or the name. The page shows it in an alert. ``trouble`` is only for a page that could not be
    /// read, and takes the place of the feed.
    var editTrouble: String?
    private(set) var saving = false

    /// The username this page set, so a save that fails later on (the display name, a photo) does not send it again
    /// when it is tried once more: the server would refuse it, as the reader has one now.
    private var usernameSaved = ""

    /// Saves everything changed on the edit page: the username, the display name, the description, the photo, the
    /// banner and where it comes from, the background, and the badge with its colour. Each part is sent only when it
    /// changed. Returns true when all of it was saved; otherwise ``editTrouble`` says why, and the edit page stays open
    /// with the changes, to try again.
    ///
    /// The username goes first: somebody else can take it while the page is open, and it can never be changed after.
    /// The description comes after the names. A name or a description the server refuses gets its own sentence
    /// (``RPMNameTrouble``).
    ///
    /// On the sample page the banner's source, the background and the badge are kept here only, as the server cannot
    /// keep them yet; ``read()`` keeps them over the sample.
    ///
    /// - Parameter ownBadges: the badges this phone worked out, sent with the badge so one unlocked since the last
    ///   send can be chosen at once.
    func save(_ edit: ProfileEdit, ownBadges: [String]) async -> Bool {
        guard let shown = profile, !saving else { return false }
        saving = true
        defer { saving = false }
        do {
            let username = edit.normalUsername
            if shown.username.isEmpty && !username.isEmpty && username != usernameSaved {
                do {
                    try await community.setUsername(username)
                    usernameSaved = username
                } catch {
                    editTrouble = RPMNameTrouble.usernameKey(error).map { Loc.get($0) } ?? message(error)
                    return false
                }
            }
            if edit.trimmedName != edit.nameAtStart {
                do {
                    try await community.setDisplayName(edit.trimmedName)
                } catch {
                    editTrouble = RPMNameTrouble.displayNameKey(error).map { Loc.get($0) } ?? message(error)
                    return false
                }
            }
            if edit.bioChanged {
                do {
                    try await community.setBio(edit.cleanBio)
                } catch {
                    editTrouble = RPMNameTrouble.bioKey(error).map { Loc.get($0) } ?? message(error)
                    return false
                }
            }
            if let photo = edit.photo {
                try await community.setAvatar(photo, contentType: "image/jpeg")
            } else if edit.dropPhoto {
                try await community.deleteAvatar()
            }
            if let banner = edit.banner {
                try await community.setBanner(banner, contentType: "image/jpeg")
            } else if edit.dropBanner {
                try await community.deleteBanner()
            }
            var badges = shown.badges
            for id in ownBadges where !badges.contains(id) { badges.append(id) }
            if isSample {
                profile = profile?.with(pageGround: edit.ground.wire, bannerSource: edit.follows ? "listening" : "photo",
                                        badges: badges, badge: edit.badge, badgeColour: edit.colour)
            } else {
                if edit.follows != edit.followsAtStart { try await community.setBannerSource(listening: edit.follows) }
                if edit.ground != edit.groundAtStart { try await community.setPageGround(edit.ground) }
                if edit.badge != edit.badgeAtStart || edit.colour != edit.colourAtStart {
                    try await community.setBadges(badges, badge: edit.badge, badgeColour: edit.colour)
                }
            }
            editTrouble = nil
        } catch {
            editTrouble = message(error)
            return false
        }
        await read()
        return true
    }

    /// Whether the reader could take `username` now, for the edit page while it is typed. Nil when it could not be
    /// asked: the save then decides.
    func checkUsername(_ username: String) async -> RPMNameAvailability? {
        await community.usernameAvailable(username)
    }

    /// Sends the badges this phone worked out when the server does not hold them all yet. The server notifies the
    /// reader of each new one. Only on the reader's own page, once it is read: the badge shown and its colour go with
    /// them. Returns the badges the server took that it did not hold before, oldest first: empty when there were none.
    /// The caller reads the notification count again and celebrates them (``BadgeUnlocked``).
    @discardableResult
    func reportBadges(_ unlocked: [String]) async -> [String] {
        guard let shown = profile, isOwn, !isSample, !unlocked.allSatisfy(shown.badges.contains) else { return [] }
        guard let stored = try? await community.setBadges(unlocked, badge: shown.badge, badgeColour: shown.badgeColour)
        else { return [] }
        profile = profile?.with(badges: stored.badges)
        return stored.badges.filter { !shown.badges.contains($0) }
    }

    /// Shows `badge` under the reader's name, in the colour the page has now. Only on the reader's own page. Returns
    /// true when the server took it.
    @discardableResult
    func wear(_ badge: String) async -> Bool {
        guard let shown = profile, isOwn, !isSample else { return false }
        guard let stored = try? await community.setBadges(shown.badges, badge: badge, badgeColour: shown.badgeColour)
        else { return false }
        profile = profile?.with(badges: stored.badges, badge: stored.badge, badgeColour: stored.badgeColour)
        return true
    }

    // ── the open thread ──

    private(set) var openPost: RPMPost?
    private(set) var replies: [RPMReply] = []
    private(set) var threadAnswered = false
    private(set) var threadTrouble: String?
    private(set) var replying = false
    var replyDraft = ""

    /// The reply the box answers; nil for the post itself.
    var replyingTo: RPMReply?

    private var threadTicket = 0

    var replyLines: [RPMReplyTree.Line] {
        guard let openPost else { return [] }
        return RPMReplyTree(postId: openPost.postId, replies: replies).lines
    }

    func open(_ post: RPMPost) async {
        openPost = post
        replies = []
        threadAnswered = false
        threadTrouble = nil
        replyingTo = nil
        await readThread()
    }

    func closeThread() {
        openPost = nil
        replies = []
        replyingTo = nil
    }

    private func readThread() async {
        guard let post = openPost else { return }
        if isSample {
            replies = sampled?.replies[post.postId] ?? []
            threadAnswered = true
            return
        }
        threadTicket += 1
        let ticket = threadTicket
        do {
            let said = try await community.replies(ownerId: post.ownerId, postId: post.postId)
            guard ticket == threadTicket, openPost?.postId == post.postId else { return }
            replies = said
            threadAnswered = true
            threadTrouble = nil
        } catch {
            guard ticket == threadTicket else { return }
            threadTrouble = message(error)
        }
    }

    /// Sends the reply box's draft. With `ask`, as for a post: a reply the server finds may offend is not posted, the
    /// draft stays, and the answer is ``PostResult/mayOffend``.
    @discardableResult
    func sendReply(ask: Bool = true) async -> PostResult {
        guard let post = openPost, !replying else { return .nothing }
        let body = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return .nothing }
        replying = true
        defer { replying = false }
        do {
            try await community.reply(ownerId: post.ownerId, postId: post.postId,
                                      parentId: replyingTo?.replyId, body: body, check: ask)
            if replyDraft.trimmingCharacters(in: .whitespacesAndNewlines) == body { replyDraft = "" }
            replyingTo = nil
        } catch {
            if RPMCommunityClient.isMayOffend(error) { return .mayOffend }
            threadTrouble = message(error)
            return .failed
        }
        await readThread()
        refreshFeed()
        return .posted
    }

    func voteReply(_ reply: RPMReply, _ value: Int) async {
        guard let post = openPost,
              let changed = try? await community.vote(ownerId: post.ownerId, on: reply, value: value),
              let index = replies.firstIndex(where: { $0.replyId == changed.replyId })
        else { return }
        replies[index] = changed
    }

    func deleteReply(_ reply: RPMReply) async {
        guard let post = openPost else { return }
        do {
            try await community.deleteReply(ownerId: post.ownerId, postId: post.postId, replyId: reply.replyId)
        } catch {
            threadTrouble = message(error)
            return
        }
        await readThread()
        refreshFeed()
    }

    /// Reports a reply in the open thread, with the reason picked on the report sheet and the reader's note. Returns
    /// why the report failed, or nil when it was sent.
    func reportReply(_ reply: RPMReply, reason: RPMReportReason, note: String) async -> String? {
        guard let post = openPost else { return nil }
        do {
            try await community.report(.reply(ownerId: post.ownerId, postId: post.postId, replyId: reply.replyId),
                                       reason: reason, note: note)
            return nil
        } catch {
            return message(error)
        }
    }

    /// Reads the page again after a reply was added or removed, so the post's count is right. The
    /// feed has no read of a single post, so the first page is read again.
    private func refreshFeed() {
        Task { await read() }
    }

    private func message(_ error: any Error) -> String {
        (error as? RPMError)?.userMessage(refused: Loc.get("Rpm_Profile_Offline"))
            ?? Loc.get("Rpm_Profile_Offline")
    }
}

/// The reader's notifications, and the count on the badge.
@MainActor
@Observable
final class Notices {
    private let community: RPMCommunityClient
    private let sample: (() -> RPMProfileSample?)?

    init(community: RPMCommunityClient, sample: (() -> RPMProfileSample?)? = nil) {
        self.community = community
        self.sample = sample
    }

    private(set) var unread = 0
    private(set) var items: [RPMNotification] = []
    private(set) var next: String?
    private(set) var answered = false
    private(set) var trouble: String?

    /// Whether the list is on screen. A push that arrives then shows no banner, and the list reads again.
    var onScreen = false

    /// Whether the sample's notifications were shown: its count then stays read, as real ones do.
    private var sampleSeen = false

    /// Reads the count for the badge. A failure keeps the last count.
    func readUnread() async {
        do {
            unread = try await community.unreadNotifications()
        } catch let missing where PersonPage.isMissingRoute(missing) {
            // A server with no notifications yet: the sample's count, so the badge can be seen.
            if let shown = sample?() { unread = sampleSeen ? 0 : shown.notifications.unread }
        } catch {
            // The last count stays.
        }
    }

    /// Reads the first page, then marks everything on it as read: the list is on screen.
    func read() async {
        do {
            let page: RPMNotificationPage
            do {
                page = try await community.notifications()
            } catch let missing where PersonPage.isMissingRoute(missing) {
                guard let shown = sample?() else { throw missing }
                items = shown.notifications.items
                next = nil
                answered = true
                trouble = nil
                unread = 0
                sampleSeen = true
                return
            }
            items = page.items
            next = page.next
            answered = true
            trouble = nil
            if let newest = page.items.first, page.unread > 0 {
                try? await community.markNotificationsRead(upTo: newest.id)
                unread = 0
            }
        } catch {
            trouble = (error as? RPMError)?.userMessage(refused: Loc.get("Rpm_Profile_Offline"))
                ?? Loc.get("Rpm_Profile_Offline")
        }
    }

    private var readingMore = false

    func more() async {
        guard let next, !readingMore else { return }
        readingMore = true
        defer { readingMore = false }
        guard let page = try? await community.notifications(before: next) else { return }
        let known = Set(items.map(\.id))
        items += page.items.filter { !known.contains($0.id) }
        self.next = page.next
    }

    func answer(_ userId: String, accept: Bool) async {
        if accept { try? await community.acceptFriend(userId) } else { try? await community.removeFriend(userId) }
        items.removeAll { $0.kind == .friendRequest && $0.fromUserId == userId }
    }
}

/// Sends what is playing to the reader's profile, as "listening to".
///
/// At most one send a minute: a song that changes faster waits, and only the newest one is sent.
/// The same song noted again within 20 minutes is not sent again. After that it is, because the
/// server stops showing a song 30 minutes after it was sent.
@MainActor
final class ListeningShare {
    private let community: RPMCommunityClient
    private var sentKey: String?
    private var sentAt: Date?
    private var waiting: Task<Void, Never>?

    init(community: RPMCommunityClient) { self.community = community }

    func note(_ track: CloudTrack?) {
        waiting?.cancel()
        waiting = nil

        guard let track, let title = track.title, !title.isEmpty else {
            guard sentKey != nil else { return }
            sentKey = nil
            sentAt = nil
            Task { try? await community.clearListening() }
            return
        }

        let song = RPMSong(artist: track.artist ?? "", title: title, album: track.album ?? "", albumId: nil)
        let key = song.artist + "\u{1F}" + song.title
        let now = Date()
        if key == sentKey, let sentAt, now.timeIntervalSince(sentAt) < 20 * 60 { return }

        let wait = sentAt.map { max(0, 60 - now.timeIntervalSince($0)) } ?? 0
        waiting = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self else { return }
            self.sentKey = key
            self.sentAt = Date()
            try? await self.community.setListening(song)
        }
    }
}

/// Tells the server the reader is here, for the green dot beside their name: once straight away and then every two
/// minutes, while they are signed in with the dot on, and the app is in the foreground or playing. Otherwise it is
/// quiet, and the server lets the dot go grey five minutes after the last beat. A failed beat is not tried again before
/// the next one.
@MainActor
final class PresenceBeat {
    private let community: RPMCommunityClient
    private var beating: Task<Void, Never>?

    /// Signed in with the dot on.
    private var on = false

    /// The app is on the screen. A scene that is only inactive (the control centre pulled down) still counts.
    private var foreground = true
    private var playing = false

    /// How often the server hears from the reader. The server counts them online for five minutes after each.
    static let every: Duration = .seconds(120)

    /// The most a sign-out waits for the server to forget the reader was seen.
    static let signOutWait: Duration = .seconds(2)

    init(community: RPMCommunityClient) { self.community = community }

    func set(on: Bool) {
        self.on = on
        settle()
    }

    func set(foreground: Bool) {
        self.foreground = foreground
        settle()
    }

    func set(playing: Bool) {
        self.playing = playing
        settle()
    }

    /// Signed out: the heartbeat stops and the server forgets when the reader was seen, so the dot greys at once. It
    /// waits at most ``signOutWait``, so the sign-out never hangs on it.
    func signedOut() async {
        set(on: false)
        let clearing = Task { [community] in try? await community.clearPresence() }
        let cap = Task {
            try? await Task.sleep(for: Self.signOutWait)
            clearing.cancel()
        }
        await clearing.value
        cap.cancel()
    }

    private func settle() {
        let wanted = on && (foreground || playing)
        if wanted, beating == nil {
            beating = Task { [community] in
                while !Task.isCancelled {
                    try? await community.notePresence()
                    try? await Task.sleep(for: Self.every)
                }
            }
        } else if !wanted, let beating {
            beating.cancel()
            self.beating = nil
        }
    }
}
