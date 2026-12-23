import SwiftUI
import RPMKit
import RPMUI
import RPMAudio
import RPMLibrary

/// One person's page with everything that opens from it: a post's thread, a review read in full, the notifications,
/// the edit page, and the report panel. The reader's own page and anyone else's both rise over the app (see
/// `RootView`).
struct PersonScreen: View {
    let page: PersonPage
    let model: AppModel

    /// The reader's notifications; nil on someone else's page.
    let notices: Notices?

    let onBack: () -> Void
    let onOpenPerson: (String) -> Void
    let onOpenAlbum: (CloudAlbum) -> Void

    /// Opens a post on its owner's page, the reader's own or another person's.
    let onOpenPost: (RPMPost) -> Void

    /// The badges the reader's own collection unlocks, worked out on this phone. Empty on someone else's page.
    var ownBadges: [String] = []

    /// The photos the sample people borrow, by user id. Empty outside a sample.
    var faces: [String: URL] = [:]

    /// Finds a reviewed record's cover.
    let coverFor: ReviewCoverSource

    /// Opens the sheet that recommends something: with nil, its picker. Nil on someone else's page.
    var onRecommend: ((RPMRecommend?) -> Void)?

    /// Sends the reader's hearts once their favourites were turned on (the first publish), with their profile as the
    /// server now holds it.
    var onFavoritesShared: ((RPMProfile) async -> Void)?

    @State private var showingNotices = false

    /// Raised on every tap on a notification. See `open(_:)`.
    @State private var noteTicket = 0
    @State private var edit: ProfileEdit?
    @State private var readingReview: String?

    /// A photo of the artist the owner is playing, for a banner that follows what they play.
    @State private var playingPhoto: URL?
    @State private var reportingPost: RPMPost?
    @State private var reportingReply: RPMReply?

    /// A post, or a reply, the server held back because it may offend: the question waits for the writer.
    @State private var offending = false
    @State private var replyOffending = false

    /// A report on the page's owner that the report sheet is open for.
    @State private var reportingUser: PersonReport?

    /// One of the reader's own posts waiting on "Delete this post?": from its card, or from the open thread.
    @State private var deleting: RPMPost?
    @State private var deletingInThread: RPMPost?

    /// The bar at the foot that says a post was deleted, as on the Feed tab.
    @State private var notes = FeedNotes()

    /// Opens the page an @mention names; set by the root.
    @Environment(\.openMention) private var openMention

    var body: some View {
        asking(screen)
    }

    /// The question asked when the server holds back a post that may offend, and the report sheet for the page's
    /// owner. Apart from ``screen`` so the compiler checks the two in turn.
    private func asking(_ content: some View) -> some View {
        content
            .confirmationDialog(Loc.get("Feed_MayOffendTitle"), isPresented: $offending, titleVisibility: .visible) {
                Button(Loc.get("Feed_PostAnyway"), role: .destructive) {
                    Task { await page.post(song: playing, ask: false) }
                }
                // Back to the box, with the text kept.
                Button(Loc.get("Feed_EditPost"), role: .cancel) {}
            } message: {
                Text(Loc.get("Feed_MayOffendBody"))
            }
            .overlay {
                if let report = reportingUser {
                    // The owner's name, or on a post whose page is not read yet the name on the post.
                    let name = page.profile?.displayName ?? report.from?.authorShown ?? ""
                    ReportSheet(person: name, sent: Loc.get("Feed_ReportedUser", name),
                                onSend: { reason, note in
                                    await page.reportPerson(from: report.from, reason: reason, note: note)
                                },
                                onClose: { reportingUser = nil })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: reportingUser)
            // Every delete of the reader's own post asks first: it cannot be taken back, and takes the replies with it.
            .alert(Loc.get("Feed_DeleteTitle"), isPresented: Binding(get: { deleting != nil },
                                                                     set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { post in
                Button(Loc.get("Feed_Delete"), role: .destructive) { delete(post) }
                Button(Loc.get("Common_Cancel"), role: .cancel) {}
            } message: { _ in
                Text(Loc.get("Feed_DeleteBody"))
            }
            .overlay { FeedNoteBar(notes: notes) }
    }

    /// Deletes one of the reader's own posts, once they said so, and says it went in the bar. A failure is said by the
    /// page's alert (``PersonPage/editTrouble``).
    private func delete(_ post: RPMPost) {
        Task {
            if await page.delete(post) { notes.say(Loc.get("Feed_Deleted")) }
        }
    }

    private var screen: some View {
        @Bindable var bound = page

        return ProfilePage(profile: page.profile, isOwn: page.isOwn, photo: photo,
                    banner: follows ? playingPhoto : page.banner,
                    feed: page.feed, answered: page.answered, trouble: page.trouble,
                    hasMore: page.next != nil, unread: notices?.unread ?? 0,
                    playing: playing, sending: page.sending,
                    draft: $bound.draft, withSong: $bound.withSong,
                    coverFor: coverFor,
                    actions: actions, isSample: page.isSample, supporter: supporter,
                    online: online, glow: glow,
                    tab: $bound.tab, tabs: page.tabs)
            // Each tab is read the first time it is shown.
            .task(id: page.tab) { await page.readTab(page.tab) }
            .task(id: page.profile?.listening?.artist) {
                guard let listening = page.profile?.listening else { playingPhoto = nil; return }
                playingPhoto = try? await model.cloud.artistPictures(artist: listening.artist,
                                                                     album: listening.album).backdrops.first
            }
            .task(id: page.userId) {
                await page.read()
                if let post = page.pendingPost {
                    page.pendingPost = nil
                    await page.open(post)
                }
                // The badges are sent from the root once the page is read (`BadgesAsked` in
                // `RootView`), which reads the count again after them.
                await notices?.readUnread()
                openWhereTheScriptAsked()
            }
            .overlay {
                if let post = reportingPost {
                    ReportSheet(onSend: { reason, note in await page.report(post, reason: reason, note: note) },
                                onClose: { reportingPost = nil })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: reportingPost)
            .alert(page.editTrouble ?? "", isPresented: Binding(
                get: { page.editTrouble != nil && edit == nil },
                set: { if !$0 { page.editTrouble = nil } })) {
                Button(Loc.get("Common_Cancel"), role: .cancel) {}
            }
            .sheet(isPresented: Binding(get: { page.openPost != nil },
                                        set: { if !$0 { page.closeThread() } })) {
                thread
            }
            .sheet(isPresented: $showingNotices) { notifications }
            // A post still being read for a notification is not opened after the page has gone.
            .onDisappear { noteTicket += 1 }
            .sheet(isPresented: Binding(get: { readingReview != nil }, set: { if !$0 { readingReview = nil } })) {
                review
            }
            .fullScreenCover(isPresented: Binding(get: { edit != nil }, set: { if !$0 { edit = nil } })) {
                editPage
            }
    }

    /// Opens the notifications or the edit page on the reader's own page, so that a script can show them. The
    /// simulator accepts no taps. Debug only: a release build does not read this.
    private func openWhereTheScriptAsked() {
        #if DEBUG
        guard page.isOwn else { return }
        switch ProcessInfo.processInfo.environment["RPM_PROFILE_OPEN"] {
        case "notifications": openNotices()
        case "edit": edit = ProfileEdit(profile: page.profile, isSample: page.isSample)
        default: break
        }
        #endif
    }

    /// The owner's photo: their own, or on a sample person's page the photo they borrow.
    private var photo: URL? { page.photo ?? faces[page.userId] }

    /// Whether the banner is the playing artist's photo: when the owner chose that, and on the sample page unless a
    /// photo was chosen there.
    private var follows: Bool {
        page.profile?.bannerFollowsListening == true || (page.isSample && page.profile?.bannerSource != "photo")
    }

    /// Whether the page's owner wears the supporter's mark. The reader's own profile does not say;
    /// their plan does. The sample page shows it, so the look can be seen.
    private var supporter: Bool {
        page.profile?.supporter == true || (page.isOwn && model.quota?.wearsMark == true) || page.isSample
    }

    /// The dot left of the name. On the reader's own page it follows their own switch at once: on is green (they are
    /// here), off is no dot. On anyone else's page it is what the server says; nil when they do not show it.
    private var online: Bool? {
        if page.isOwn { return model.sharesPresence ? true : nil }
        return page.profile?.online
    }

    /// Whether the photo sparkles, for a supporter. The reader's own page follows their own switch at once.
    private var glow: Bool {
        page.isOwn ? model.profileGlow : (page.profile?.glow ?? true)
    }

    /// The song on this phone now, for the post box's switch.
    private var playing: RPMSong? {
        guard let track = model.player.current, let title = track.title, !title.isEmpty else { return nil }
        return RPMSong(artist: track.artist ?? "", title: title, album: track.album ?? "", albumId: nil)
    }

    private var actions: ProfileActions {
        var actions = ProfileActions()
        actions.onBack = onBack
        actions.onNotifications = { openNotices() }
        actions.onEditPage = { edit = ProfileEdit(profile: page.profile, isSample: page.isSample) }
        actions.onFriend = { step in Task { await page.friend(step) } }
        actions.onBlock = { Task { await page.block() } }
        actions.onUnblock = { Task { await page.unblock() } }
        actions.onSend = {
            Task { if await page.post(song: playing) == .mayOffend { offending = true } }
        }
        actions.onVote = { post, value in Task { await page.vote(post, value) } }
        actions.onVoteReview = { review, value in Task { await page.voteReview(review, value) } }
        actions.onOpenPost = { post in Task { await page.open(post) } }
        actions.onDeletePost = { deleting = $0 }
        actions.onReportPost = { reportingPost = $0 }
        actions.onReportUser = { reportingUser = PersonReport(from: nil) }
        actions.onReportPostAuthor = { post in reportingUser = PersonReport(from: post) }
        actions.onReadReview = { readingReview = RPMFeedItem.review($0).id }
        actions.onMore = { Task { await page.more() } }
        actions.onRefresh = { await page.refresh() }
        actions.onMoreTab = { tab in Task { await page.moreOfTab(tab) } }
        actions.onMoreFavorites = { kind in Task { await page.moreFavorites(kind) } }
        actions.onShareFavorites = { on in
            Task {
                // On: the hearts are sent before the tab is read again, so it shows them.
                if let mine = await page.shareFavorites(on) { await onFavoritesShared?(mine) }
                await page.readTab(.favorites, again: true)
            }
        }
        actions.onOpenReply = { item in Task { await page.open(item.post) } }
        actions.onVoteReply = { item, value in Task { await page.voteReply(item, value) } }
        if page.isOwn, let onRecommend { actions.onRecommendSomething = { onRecommend(nil) } }
        return actions
    }

    // ── the edit page ──

    @ViewBuilder
    private var editPage: some View {
        if let edit {
            EditPage(edit: edit, profile: page.profile, photo: photo, banner: page.banner, playingPhoto: playingPhoto,
                     unlocked: Array(Set(page.profile?.badges ?? []).union(ownBadges)),
                     trouble: page.editTrouble, saving: page.saving,
                     checkUsername: { await page.checkUsername($0) },
                     onSave: { Task { if await page.save(edit, ownBadges: ownBadges) { self.edit = nil } } },
                     onClose: {
                         page.editTrouble = nil
                         self.edit = nil
                     })
        }
    }

    // ── a review read in full ──

    @ViewBuilder
    private var review: some View {
        // Looked up in the lists each time, so a vote on it shows at once. It can be on the Reviews tab only.
        if let id = readingReview, case .review(let shown)? = page.feedItem(id: id) {
            let album = model.album(for: shown)
            ReviewPage(shown: shown, isOwn: page.isOwn, author: nil, coverFor: coverFor,
                       ground: page.profile?.pageGround ?? "",
                       onVote: { value in Task { await page.voteReview(shown.review, value) } },
                       onOpenAlbum: album.map { found in { readingReview = nil; onOpenAlbum(found) } },
                       onClose: { readingReview = nil })
        }
    }

    // ── the thread ──

    @ViewBuilder
    private var thread: some View {
        @Bindable var bound = page

        if let post = page.openPost {
            ThreadPage(post: post, lines: page.replyLines, answered: page.threadAnswered,
                       trouble: page.threadTrouble, sending: page.replying,
                       draft: $bound.replyDraft, replyingTo: page.replyingTo,
                       // A post opened from the Replies tab can be on someone else's page: its owner decides there.
                       readerId: model.who?.userId ?? "", isPageOwner: page.isOwn && post.ownerId == page.userId,
                       pictureOf: { model.community.avatar(userId: $0, hasAvatar: $1) ?? faces[$0] },
                       ownerPhoto: post.ownerId == page.userId
                           ? photo : model.community.avatar(userId: post.ownerId, hasAvatar: post.hasAvatar),
                       actions: threadActions,
                       ground: page.profile?.pageGround ?? "",
                       ownerSupporter: post.ownerId == page.userId ? supporter : post.authorSupporter)
                .environment(\.openMention, threadMention)
                .confirmationDialog(Loc.get("Feed_MayOffendTitle"), isPresented: $replyOffending,
                                    titleVisibility: .visible) {
                    Button(Loc.get("Feed_PostAnyway"), role: .destructive) {
                        Task { await page.sendReply(ask: false) }
                    }
                    // Back to the box, with the text kept.
                    Button(Loc.get("Feed_EditPost"), role: .cancel) {}
                } message: {
                    Text(Loc.get("Feed_MayOffendBody"))
                }
                .overlay {
                    if let reply = reportingReply {
                        ReportSheet(onSend: { reason, note in
                                        await page.reportReply(reply, reason: reason, note: note)
                                    },
                                    onClose: { reportingReply = nil })
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: reportingReply)
                // Asked in the thread's own sheet: a question asked from the page under it would not show.
                .alert(Loc.get("Feed_DeleteTitle"), isPresented: Binding(get: { deletingInThread != nil },
                                                                         set: { if !$0 { deletingInThread = nil } }),
                       presenting: deletingInThread) { post in
                    Button(Loc.get("Feed_Delete"), role: .destructive) { delete(post) }
                    Button(Loc.get("Common_Cancel"), role: .cancel) {}
                } message: { _ in
                    Text(Loc.get("Feed_DeleteBody"))
                }
        }
    }

    /// A mention tapped in the thread: the thread closes first, as for a name tapped there, and the page opens once
    /// the sheet has gone.
    private var threadMention: ((String) -> Void)? {
        guard let openMention else { return nil }
        return { username in
            page.closeThread()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                openMention(username)
            }
        }
    }

    private var threadActions: ThreadActions {
        var actions = ThreadActions()
        actions.onClose = { page.closeThread() }
        actions.onSend = {
            Task { if await page.sendReply() == .mayOffend { replyOffending = true } }
        }
        actions.onReplyTo = { page.replyingTo = $0 }
        actions.onVotePost = { value in
            if let post = page.openPost { Task { await page.vote(post, value) } }
        }
        actions.onVote = { reply, value in Task { await page.voteReply(reply, value) } }
        actions.onDelete = { reply in Task { await page.deleteReply(reply) } }
        actions.onReport = { reportingReply = $0 }
        // The ⋯ beside the cross, on the reader's own post only (the thread page checks whose post it is).
        actions.onDeletePost = page.isOwn ? { deletingInThread = page.openPost } : nil
        actions.onOpenPerson = { userId in
            guard userId != page.userId else { return }
            page.closeThread()
            openAfterSheet(userId)
        }
        return actions
    }

    // ── notifications ──

    @ViewBuilder
    private var notifications: some View {
        if let notices {
            NotificationsPage(items: notices.items, answered: notices.answered, trouble: notices.trouble,
                              hasMore: notices.next != nil,
                              pictureOf: { model.community.avatar(userId: $0, hasAvatar: $1) ?? faces[$0] },
                              actions: noticeActions(notices))
                .task { await notices.read() }
        }
    }

    /// Opens the notifications. A post still being read for an earlier tap is not opened over them.
    private func openNotices() {
        noteTicket += 1
        showingNotices = true
    }

    private func noticeActions(_ notices: Notices) -> NotificationsActions {
        var actions = NotificationsActions()
        actions.onClose = { showingNotices = false }
        actions.onAccept = { userId in Task { await notices.answer(userId, accept: true) } }
        actions.onDecline = { userId in Task { await notices.answer(userId, accept: false) } }
        actions.onMore = { Task { await notices.more() } }
        actions.onOpen = { note in open(note) }
        return actions
    }

    /// Opens a person's page once the sheet that asked for it has gone. SwiftUI shows one sheet at
    /// a time from one place, and a page asked for while another sheet closes is dropped.
    private func openAfterSheet(_ userId: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            onOpenPerson(userId)
        }
    }

    /// Opens what a notification is about (``RPMNotification/target(me:)``).
    ///
    /// A reply, a vote or a mention opens its post, read by its ids, on whoever's page it is. What opens after the
    /// read, also when it fails, is decided by ``PostOpening``. A badge opens the edit page, where it can be chosen;
    /// the friend kinds open the person.
    ///
    /// **Only the latest tap opens anything.** Each tap takes a ticket, and an answer for an older ticket is dropped,
    /// so a slow answer cannot open a post over the one the user tapped after it. Opening the notifications again and
    /// leaving the page also take a ticket.
    private func open(_ note: RPMNotification) {
        showingNotices = false
        noteTicket += 1
        let ticket = noteTicket
        let me = model.who?.userId ?? page.userId
        switch note.target(me: me) {
        case .post(let ownerId, let postId, let otherwise):
            // The sample page's notifications name sample posts, which only the sample page holds.
            if page.isSample {
                if let held = held(postId) { Task { await page.open(held) } }
                return
            }
            Task { @MainActor in
                // The sheet has to be gone before another page can open. See `openAfterSheet(_:)`.
                try? await Task.sleep(for: .milliseconds(400))
                let read: Result<RPMPost?, Error>
                do {
                    read = .success(try await model.community.post(ownerId: ownerId, postId: postId))
                } catch {
                    read = .failure(error)
                }
                guard ticket == noteTicket else { return }
                switch PostOpening(read: read, ownerId: ownerId, otherwise: otherwise, me: me,
                                   loaded: held(postId)) {
                case .post(let post): onOpenPost(post)
                case .person(let userId): onOpenPerson(userId)
                case .nothing: break
                }
            }
        case .editPage:
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                edit = ProfileEdit(profile: page.profile, isSample: page.isSample)
            }
        case .person(let userId):
            openAfterSheet(userId)
        case .nothing:
            break
        }
    }

    /// The post with this id, when the part of this page that has been read holds it.
    private func held(_ postId: String) -> RPMPost? {
        page.feed.lazy.compactMap { item -> RPMPost? in
            if case .post(let post) = item, post.postId == postId { return post }
            return nil
        }.first
    }
}

/// A report on a person's page owner that the report sheet is open for: from the menu key, or from one of their
/// posts (`from`), which goes with the report.
private struct PersonReport: Equatable {
    let from: RPMPost?
}
