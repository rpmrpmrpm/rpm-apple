import StoreKit
import SwiftUI
import RPMSharedUI
import RPMUI
import RPMDesign
import RPMLibrary
import RPMArt
import RPMAudio
import RPMKit
import RPMRadio
import RPMSession
import RPMUpload

/// What the app opens on.
struct RootView: View {
    /// Created by the app delegate, not here. See `RPMDelegate`.
    @State private var model: AppModel

    @MainActor
    init(model: AppModel) {
        _model = State(initialValue: model)
        // Play next on a record puts its songs after the song playing, as on one song. A station's
        // menu saves it as its heart does, and only where the hearts may change it.
        _holds = State(initialValue: Holds(playNext: { [model] album in
            model.player.insertNext(album.tracks)
        }, savedStations: { [model] in
            model.savedStations
        }, toggleSaved: { [model] station in
            model.save(station)
        }))
        // The bars on the playing song move while it plays and stand still while it is paused. A
        // station's row has them while the station plays. Songs on the listener's own shelf that
        // are on the phone have the tick in lists with no download key of their own.
        _playingMark = State(initialValue: PlayingMark({ [model] in model.nowPlaying },
                                                       playing: { [model] in model.player.isPlaying },
                                                       station: { [model] in model.player.station?.uuid },
                                                       own: { [model] in model.viewing.isOwn },
                                                       track: { [model] in model.downloads.track($0) },
                                                       alone: { [model] in model.downloads.isAlone($0) }))
        // The download item of the song menus: one song downloaded on its own, as a record is.
        _songDownloads = State(initialValue: SongDownloads(offer: { [model] in model.downloads.offer(for: $0) },
                                                           download: { [model] in model.downloads.download($0) },
                                                           remove: { [model] in
                                                               model.downloads.remove([DownloadBook.songKey($0)])
                                                           }))
    }

    /// Quick selection's own picks, the pinned playlists and the long-press menus on records and
    /// lists, for every page. See ``Holds``.
    @State private var holds: Holds

    /// Which song has the playing mark, for every list. One object for the life of the screens, so
    /// the environment does not change when this body runs again. See ``PlayingMark``.
    @State private var playingMark: PlayingMark

    /// The download item of every song menu. One object for the life of the screens, as
    /// ``playingMark`` is. See ``SongDownloads``.
    @State private var songDownloads: SongDownloads
    @Environment(\.displayScale) private var displayScale

    /// Whether the app is in the foreground.
    ///
    /// **It is read for one reason**: a playlist can be changed on the computer as well as on
    /// the phone, so a phone that was in the background holds an old copy. Returning to the
    /// foreground is the moment to read the playlists again. See `AppModel.rereadPlaylists`,
    /// which does this without removing what is already on the screen.
    @Environment(\.scenePhase) private var phase

    /// What is open on the albums view of the library: records, and artists opened from a
    /// record's artist line. The steps hold names, not copies of the data. See ``LibraryStep``.
    @State private var opened: [LibraryStep] = []

    /// Whether the player is shown over everything, and its position while the user drags it
    /// down.
    ///
    /// **One value, held here and not in the sheet.** Whether the screen is up and where it is
    /// are one fact. If the sheet kept the position, the position would outlive the showing it
    /// belongs to, and a player that was put away at the bottom would come back invisible.
    /// ``ScreenPull/raise()`` is the only way to show the player and it sets the position, so
    /// that state cannot occur.
    @State private var playing = ScreenPull()

    /// The height of the bottom bar of the app, reported by the chrome itself. Every page
    /// receives it. See `footRoom` and ``PageFoot``.
    @State private var chrome: CGFloat = 0

    /// Whether the new-music card shows on the chrome. The pages are dimmed under it.
    @State private var newMusicShown = false

    /// The tab that is shown. The app opens on Home because it is the one screen that is about
    /// this listener and not about the way the collection is organised.
    ///
    /// Every change slides the pages (``slide(to:)``), wherever it comes from: the tab bar, the
    /// player's album and artist lines, the end of playback.
    private var tab: RPMTab {
        get { shownTab }
        nonmutating set { slide(to: newValue) }
    }

    /// The tab shown. Written only by ``slide(to:)``.
    @State private var shownTab: RPMTab = RootView.lastTab

    /// The tabs whose pages are still sliding off the screen. They are taken away when the slide
    /// ends.
    @State private var leavingTabs: Set<RPMTab> = []

    /// The tab shown before the last change: the side the new page comes in from.
    @State private var cameFrom: RPMTab = RootView.lastTab

    /// Whether the model was started: once for the life of the app, however often the screens are
    /// built.
    @MainActor private static var started = false

    /// Whether the crash reports were looked at, once for the life of the app.
    @MainActor private static var diagnosing = false

    /// The tab shown last, for as long as the app runs. The screens are built again when the user
    /// chooses another language (see `RPMApp`), and they open on this tab and not on Home, so the
    /// user stays on the settings where they made the choice.
    @MainActor private static var lastTab: RPMTab = .home

    /// Counts the changes of tab, so a slide that ends after a newer one began leaves the pages of
    /// the newer one alone.
    @State private var slides = 0

    /// The width the tabs' pages slide across, measured on the shell.
    @State private var pageWidth: CGFloat = 0

    /// Counts the taps on the Settings key while the settings are shown. Each one puts the section
    /// shown back at its top. See ``backToFirstPage(of:)``.
    @State private var settingsTops = 0

    /// Whether the music has been paused for a moment. The player's room and spectrum rest then
    /// (``SwiftUI/EnvironmentValues/roomsRest``): a still picture redrawn on every frame of the
    /// display only heats the phone.
    @State private var pausedAWhile = false

    /// The reader's own page. Made when the Feed tab is first shown; it rises over the app from the tab's profile key.
    @State private var me: PersonPage?

    /// A post from the Feed tab's box that the server found may offend, waiting on the writer.
    @State private var feedOffending = false

    /// The bar at the foot of the Feed tab that says what the reader just did there. The profile setup speaks through
    /// it too, when it ends.
    @State private var feedNotes = FeedNotes()

    /// One of the reader's own posts on the Feed tab, waiting on "Delete this post?".
    @State private var feedDeleting: RPMPost?

    /// Whether the profile setup is open over the app, from the last page of the Feed tab's introduction.
    @State private var settingUp = false

    /// Whether the reader's own page is open over the app.
    @State private var showingMe = false

    /// Other people's pages, opened from a name, newest last. They rise over the app, over the reader's own page
    /// too; the back key goes to the page before.
    @State private var people: [PersonPage] = []

    /// The reader's notifications, for the dot on the Feed tab's profile key and the list on their own page. Kept on
    /// the model, so that a push arriving while rpm is open can read whether the list is on screen.
    private var notices: Notices? {
        get { model.notices }
        nonmutating set { model.notices = newValue }
    }

    /// Raised by every ``openNotice(_:)``, and when what it would open over has changed: the notifications list
    /// appears, the reader's own page closes, or another account signs in. An answer for an older ticket opens nothing.
    @State private var noticeTicket = 0

    /// Everyone's posts and reviews, for the Feed tab.
    @State private var feed: FeedBook?

    /// A report from a post's menu on the Feed tab that the report sheet is open for.
    @State private var feedReport: FeedReport?

    /// The photos the sample people borrow: an artist's each, found once a sample is shown. Empty in a listener's
    /// build.
    @State private var sampleFaces: [String: URL] = [:]

    /// The covers the cover search found for reviewed records the reader does not have, by artist and title. A record
    /// with none found is kept as nil, so it is asked once.
    @State private var foundCovers: [String: URL?] = [:]

    /// The cover search of records the reader does not have, one at a time: it is a paid web search with a daily
    /// limit per account, and a Favourites tab can ask for two dozen covers at once.
    @State private var coverSearchLine = OneAtATime()

    /// The recommend sheet that is open: with an item from a menu, or the picker from the own Recommendations tab.
    @State private var recommendAsk: RecommendAsk?

    /// The review on the Feed tab read in full, by its feed id.
    @State private var feedReview: String?

    /// What is open on top of the home screen: records and lists that were tapped there. This is
    /// home's own stack, so a record opened from home slides in over it and slides back out to
    /// it, and the library's stacks are not changed.
    @State private var homePath: [HomeStep] = []

    enum HomeStep: Hashable {
        case album(String)
        case artist(String)
        case list(OpenList)
    }

    /// Whether the stage is shown, and the value that decides it.
    ///
    /// Turning the phone is not a navigation step: the stage appears over the current screen,
    /// and turning back leaves that screen as it was. `verticalSizeClass` is used and not the
    /// device orientation, because every iPhone gives the same value for it and it stays correct
    /// when the phone lies flat.
    @Environment(\.verticalSizeClass) private var vertical
    @State private var staged = false

    /// Whether the pages are laid out on their side, with the tabs in a rail at the leading edge.
    /// Measured from the app's own size (``SideLayout/applies(to:)``), and handed to every page as
    /// `sideLayout`.
    @State private var pagesSideways = false

    /// How the player looks on its side: the stage (Classic) or the player itself laid out for
    /// landscape (Modern). See ``LandscapePlayer`` and `onChange(of: onStage)`.
    @AppStorage(LandscapePlayer.key) private var landscapeStyle = LandscapePlayer.initial

    /// Whether the phone on its side shows the Modern player instead of the stage.
    private var sidewaysPlayer: Bool { onStage && landscapeStyle == .modern }

    /// The size class the phone was turned to, ``turnSettles`` after the turn. While it differs
    /// from ``vertical`` the phone is turning. See ``pagesHidden``.
    @State private var settledVertical: UserInterfaceSizeClass?

    /// How long the system's animation of a turn takes, with a margin.
    private static let turnSettles: Duration = .milliseconds(600)

    /// **Whether the pages under the player are hidden: while the phone turns with the player up.**
    ///
    /// The pages are laid out again for the new size during the turn, and they slide and jump
    /// while they do so. The player does not cover them all the way through the system's
    /// animation, so without this they show around it and through it. Hidden, they are neither
    /// seen nor drawn, and the player is the only thing that turns.
    ///
    /// The value turns true in the same update as the size, because ``vertical`` changes in it,
    /// and stays true until the turn has finished (``settledVertical``). Only while the player is
    /// up and at rest: a player that is put away or pulled down shows the page under it, and a
    /// player raised from the mini player on a phone already on its side rises over the pages.
    private var pagesHidden: Bool {
        playing.up && playing.putDown == 0 && vertical != settledVertical
    }

    /// Which lists are open on the playlists tab. This stack is separate, so that a playlist
    /// pushed here is not still on screen after the user goes to the records.
    @State private var lists: [OpenList] = []

    /// A list, identified by name and not by a copy of its data. The queue changes while its
    /// page is open, and a stored playlist can be read again under an open page. The page is
    /// therefore drawn from the model each time, and this value only says which list to draw.
    enum OpenList: Hashable {
        case queue
        case favorites
        case playlist(String)

        /// The songs played lately, newest first. There is only one such list.
        case history
    }

    /// The reviews of each open record, by album key, and the key of the record whose review
    /// sheet is shown. They are held here and not in the page, because a page pushed onto a
    /// stack is rebuilt when the library under it changes, and its state would be lost.
    ///
    /// **There is one wall per key, not one wall for the page opened last.** Several album pages
    /// exist at the same time: one under another in a stack (Similar albums opens a record from
    /// a record), and one on home, which stays built under the other tabs. With a single wall,
    /// the page underneath would show the reviews of the page above it, because its own task
    /// does not run again when it becomes visible. Each page reads the wall of its own record.
    @State private var walls: [String: ReviewWall] = [:]
    @State private var writing: String?

    /// The wall at the foot of each open artist page, by the artist's name, for the same reason
    /// as ``walls``: two pages of one artist can be on two stacks at once, and each reads its own.
    @State private var artistWalls: [String: ArtistPosts] = [:]

    /// The line on an artist's wall that the report card is open for.
    @State private var reporting: WallReport?

    /// The review on an album page that the report card is open for.
    @State private var reportingReview: ReviewReport?

    /// Whether the list of downloaded albums is up, over the settings tab.
    @State private var showingDownloads = false

    /// The subscription sheet (``SupporterSheet``) and the App Store's own page for the subscription.
    @State private var showingSupport = false
    @State private var managingSubscription = false

    /// The supporter pop-up (``SupporterNudgeCard``), and the subscription sheet opened from it. See ``considerNudge()``.
    @State private var nudging = false
    /// The badges the server has just taken new, to celebrate (``BadgeUnlocked``); empty when there are none.
    @State private var celebrating: [String] = []
    @State private var supportingFromNudge = false

    /// The upload sheet (``UploadSheet``), from the upload strip and the ring key. Get more storage in
    /// it closes it and opens the subscription sheet after it, because one sheet cannot open over the
    /// other from here.
    @State private var showingUpload = false
    @State private var storageAfterUpload = false
    /// "Choose what to upload" in the upload sheet: the picker over it, with the tracks that wait.
    @State private var choosing: WaitingPick?

    /// The Add music sheet (``AddMusicSheet``), from the collection's + key and its empty wall.
    @State private var addingMusic: AddMusicAsk?

    /// This process's launch number for the supporter pop-up, once ``countLaunch()`` has counted it. 0 before that.
    @MainActor private static var launchNumber = 0

    /// Whether the supporter pop-up has had its turn in this process: shown, or passed over. Static for the same reason
    /// as ``started``: the screens are built again when the user chooses another language.
    @MainActor private static var nudgeSettled = false

    /// How long the app must be up with nothing over it before the supporter pop-up shows.
    private static let nudgeSettles: Duration = .milliseconds(2500)

    /// How long a due supporter pop-up waits for the quota. A quota still not known after this (a failed read, no
    /// network) means no pop-up on this launch.
    private static let nudgeWaitsForPlan: Duration = .seconds(15)

    /// The open Send feedback sheet, with the screenshot taken just before it opened.
    @State private var feedback: FeedbackShot?

    /// Whether the wait mark is still shown over the wall. See the overlay below.
    @State private var covering = false

    /// Whether the home screen has drawn what it opens on: the banner's front card, with its
    /// sleeve drawn and its photograph requested. The page sets it and the launch hold reads it.
    /// It is cleared when the shell goes away, because a new shell is a new home screen.
    @State private var homeReady = false

    /// Whether the opening screen is still up. It is shown once per launch. See the overlay that
    /// draws it.
    ///
    /// **It starts from ``openingDone``, not from true.** A new language builds the screens again
    /// (see `RPMApp`), and that resets every `@State` here. The opening waits for the launch hold
    /// below, which runs only when the model starts showing the collection, and the model is already
    /// showing it. So an opening shown again would never hand over.
    @State private var opening = !RootView.openingDone

    /// Whether the shell has been shown with its home screen drawn, so the opening may hand over.
    /// Set when the launch hold below ends. A shell built again after the opening is shown at once.
    @State private var shellShown = RootView.openingDone

    /// Whether the opening screen has handed over, for as long as the app runs.
    @MainActor private static var openingDone = false

    /// The longest time that the launch keeps the wait mark for the home screen, after the wall's
    /// own 400 ms. A photograph is a network request, and a slow one must not block the app. After
    /// this time the page is shown, and the card fades its photograph in when it arrives.
    private static let homeWaitsAtMost: Duration = .milliseconds(2100)

    /// The wall, kept in the order in which it is shown.
    ///
    /// **It is held here and not on the page**, because a tab is built when the user opens it
    /// and discarded when the user leaves it. If the page held it, every return to the library
    /// would sort the whole collection again. See `SortedWall`.
    @State private var inOrder = SortedWall()

    /// The same library grouped by artist. It is held here for the same reason as `inOrder`: it
    /// needs a pass over every credit in the collection, and a tab is discarded each time the user
    /// leaves it. See `ReadArtists`.
    @State private var readArtists = ReadArtists()

    /// What is open on top of the radio tab's home: the tuner. The radio tab's own stack, so the
    /// tuner slides in over the home and back out to it, as a record does on home.
    @State private var radioPath: [RadioStep] = []

    enum RadioStep: Hashable {
        case tuner

        /// A station group's page, by the group's id. A group that is gone from the rules opens
        /// nothing. See ``StationGroupPage``.
        case group(String)
    }

    /// The genres wall, built once for each library. See ``ReadGenres``.
    @State private var readGenres = ReadGenres()

    /// What is open on the genres view of the library: a genre, and records opened from it.
    @State private var genrePath: [GenreStep] = []

    enum GenreStep: Hashable {
        case genre(String)
        case artist(String)
        case album(String)
        case list(OpenList)
    }

    /// The view of the library tab. It is stored between launches, as the wall's order is,
    /// because it is a way to view a collection and the user should not have to choose it again
    /// each time the app opens.
    @AppStorage("library.mode") private var mode: LibraryMode = .albums

    /// The karaoke switch. It has an effect only for a supporter. See `KaraokeSetting`.
    @AppStorage(KaraokeSetting.key) private var karaokeWanted = KaraokeSetting.initial

    /// What is open on the artists side of the library tab.
    ///
    /// This stack is separate, so that a page pushed under the artists is not still on screen
    /// after the user switches back to the records. It is one path and not two, because an
    /// artist opens a record, and going back from that record must return to the artist.
    @State private var browsing: [LibraryStep] = []

    /// A step on the albums or the artists stack: a record or an artist. Each step holds a name
    /// and not a copy of the data, so a library that refreshes under an open page redraws the page
    /// with the new rows and not with the copy that was pushed.
    enum LibraryStep: Hashable {
        case artist(String)
        case album(String)

        /// A genre or a list, which the records' search finds.
        case genre(String)
        case list(OpenList)
    }

    /// The app as the reader sees it: the screen for where the model stands, its overlays and what it gives the
    /// views below it. ``body`` adds what the app does over its life. The two are apart so that neither chain of
    /// modifiers is too long for the compiler to check in reasonable time.
    private var dressed: some View {
        Group {
            switch model.standing {
            case .starting:
                waiting(nil)

            case .signedOut:
                SignInView(model: model)

            case .loading:
                waiting(Loc.get("Rpm_Library_Reading"))

            case .showing:
                // See ``pagesHidden``. Nothing is animated in the hidden pages: they are laid out
                // again for the new size in one step, and are already still when they are shown.
                shell
                    .opacity(pagesHidden ? 0 : 1)
                    .allowsHitTesting(!pagesHidden)
                    .accessibilityHidden(pagesHidden)
                    .transaction { [hidden = pagesHidden] change in
                        if hidden {
                            change.animation = nil
                            change.disablesAnimations = true
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Whether the pages are laid out on their side, from the app's own size. See ``SideLayout``.
        .onGeometryChange(for: Bool.self, of: { SideLayout.applies(to: $0.size) }) { pagesSideways = $0 }
        // Start radio, on every song menu and home's radio entries. See `StartRadio`.
        .environment(\.startRadio, { [model] track in model.startRadio(track) })
        // Download song, on the song menus of the listener's own songs. See ``SongDownloads``.
        .environment(\.songDownloads, songDownloads)
        // Which song has the playing mark. Each list reads it where it draws the mark, so a change
        // of track does not run this body. See ``PlayingMark``.
        .environment(\.playingMark, playingMark)
        // The wait mark fades out while the wall fades in, as in the Uno app
        // (`LibraryPage.ShowMark`), and the records do not replace the mark in one frame. The
        // library data arrives before the wall is on the screen, because the grid still has to
        // lay out and the first sleeves still have to be drawn. If the wait mark were removed in
        // between, the screen would be blank.
        .overlay {
            if covering {
                ZStack {
                    VinylGround().ignoresSafeArea()
                    // The words are shown only over the user's own collection. The text says
                    // "your library", which is wrong for another user's collection. The record
                    // image alone shows that the app is waiting.
                    waiting(model.viewing.isOwn ? Loc.get("Rpm_Library_Reading") : nil)
                }
                .transition(.opacity)
                // Taps are blocked while the mark is shown. The screen under it is the collection
                // that is being replaced, and a tap would open one of its records.
                .allowsHitTesting(model.shelfArriving)
            }
        }
        // This background is for the two screens that are not a page: starting, and reading the
        // library. Every page has its own background, because a navigation stack paints over
        // anything placed under the app.
        .background { VinylGround() }
        // Shown over every screen, including the sign-in form and the wait mark. The missing
        // connection is the reason why all three can fail, and a notice that exists only on the
        // library would never be seen by a user who is signing in.
        .overlay(alignment: .top) {
            OfflineBar(showing: !model.reading.isOnline,
                       detail: model.standing == .showing ? Loc.get("Rpm_Net_OfflineDownloads") : nil)
        }
        // **The player is an overlay on the app, not a separate presentation.** The Uno app puts
        // the player over the shell with `Grid.RowSpan="2"`, which covers the tab bar and the mini
        // player that opened it. This overlay does the same: it is on the same screen, and the app
        // is still drawn underneath. A system `fullScreenCover` also covers the tab bar, but it
        // removes the app from the screen, so dragging the grip would show the window's black
        // background and not the library. The part that moves with the finger needs something
        // behind it. The stage is declared after this overlay, so it draws over the player.
        // `onStage` relies on this order: the player stays up under the stage, so turning the phone
        // back shows the upright player.
        .overlay {
            if playing.up {
                OwnReads { playerSheet }
                    // **This transition makes the whole movement of the player, in both
                    // directions.** The sheet moves itself only while a finger is on it
                    // (`NowPlayingSheet.putting`). When the finger lifts, the sheet hands over at
                    // its current position (`NowPlayingSheet.putAway`) and does not move again.
                    // This transition then continues downwards from that position, or from the
                    // top when a tap on the grip put the player away. Only one animation moves
                    // the player, so two animations never take it to different places with
                    // different timing, and no sheet animation has to finish before it closes.
                    // Its room rests under the stage, where nobody sees it.
                    .environment(\.roomsRest, pausedAWhile || staged)
                    .transition(.belowWindow)
            }
        }
        .animation(.spring(duration: 0.35), value: playing.up)
        // What the shell does when the player changes. In a view of its own, so the player's
        // changes do not run this body. See ``playerWatch``.
        .background { playerWatch }
        // The first-run hints, over the app and the player, under the stage. See `CoachLayer`.
        .overlayPreferenceValue(CoachTargetFrames.self) { frames in
            CoachLayer(frames: frames, playerUp: playing.up, allowed: coachAllowed)
        }
        // The welcome, on the very first launch, over the app it opens on. See `Welcome`.
        .overlay {
            if welcomeDue {
                Welcome(covers: covers,
                        pick: { welcomeSong() },
                        songsOnWall: model.viewing.isOwn ? model.albums.reduce(0) { $0 + $1.tracks.count } : 0,
                        upload: WelcomeUpload(music: model.phoneMusic, centre: model.uploads, quota: model.quota,
                                              start: { await model.upload($0, playlists: $1) },
                                              seen: { model.noteSeen($0) },
                                              openSheet: { showingUpload = true }),
                        support: welcomeSupport,
                        onPlay: { album, at in
                            FirstRun.shared.finishWelcome()
                            Task { await model.play(album, from: at, tapped: .song) }
                            playing.raise()
                        },
                        onDone: { FirstRun.shared.finishWelcome() })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.4), value: welcomeDue)
        // The supporter pop-up, over the app, on a launch that ``considerNudge()`` found due.
        .overlay {
            if nudging {
                SupporterNudgeCard(onSupport: {
                                       nudging = false
                                       supportingFromNudge = true
                                   },
                                   onClose: { nudging = false })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: nudging)
        // A badge just unlocked, celebrated when nothing is over the app, as the supporter pop-up waits; never with it.
        .overlay {
            if !celebrating.isEmpty, nudgeIdle {
                BadgeUnlocked(fresh: celebrating,
                              colour: me?.profile?.badgeColour ?? "",
                              onWear: { badge in
                                  celebrating = []
                                  Task { await me?.wear(badge) }
                              },
                              onClose: { celebrating = [] })
                    .transition(.opacity)
            }
        }
        // Shown over everything, including the tab bar and the mini player. The stage is the whole
        // screen while the phone is turned.
        .overlay {
            if staged {
                OwnReads { stageScreen }
                    .transition(.opacity)
            }
        }
        .onChange(of: onStage) { _, now in
            // **Modern: the player itself turns with the phone**, laid out for landscape
            // (`sidewaysPlayer`), and the stage is not shown.
            if now && landscapeStyle == .modern {
                withAnimation(.easeOut(duration: 0.25)) { staged = false }
                return
            }

            // Classic: the stage draws over the player, which stays up under it. Turning the
            // phone back shows the upright player; closing the stage puts the player away and
            // shows the pages on their side.
            withAnimation(.easeOut(duration: 0.25)) { staged = now }
        }
        // The size class the turn ends on, once the turn has finished. See ``pagesHidden``.
        .task(id: vertical) {
            guard settledVertical != nil else {
                settledVertical = vertical
                return
            }
            try? await Task.sleep(for: Self.turnSettles)
            guard !Task.isCancelled else { return }
            settledVertical = vertical
        }
        // The opening screen (`Opening`), over everything until the sign-in form is up or the home
        // screen has drawn what it opens on, then faded away. Once per launch: a later read of the
        // library (another collection, a retry) shows its own wait mark.
        .overlay {
            if opening {
                Opening(ready: model.standing == .signedOut || shellShown,
                        reading: model.standing == .loading ? Loc.get("Rpm_Library_Reading") : nil,
                        onSwept: {
                            Self.openingDone = true
                            withAnimation(.easeOut(duration: Opening.fade)) { opening = false }
                        })
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        // Passed to the views that fetch a picture from an address that the app does not own. They
        // read it to decide whether to make the request. They do not draw anything with it.
        //
        // **It is set below the overlays, not above them.** An overlay is outside the modifiers
        // that come before it, so a value set above the player's overlay does not reach the
        // player's station tile.
        .environment(\.rpmReach, model.reading)
        // The covers of the songs stations announce, for the station tiles. Set below the
        // overlays for the same reason.
        .environment(\.songCovers, model.songCovers)
        // What rpm has decided about stations, for every station logo. It is set below the overlays
        // for the same reason. A `StationFace` without it stops the app.
        .environment(model.radioState)
        // Quick selection's own picks and the pinned lists, for the long-press menus. Set below the
        // overlays for the same reason.
        .environment(holds)
        // What a recommendation on the Feed tab shows and does. The profile pages' cover sets them again.
        .environment(\.albumCover, albumCover)
        .environment(\.recommendedTap, recommendedTap)
        // The equaliser, for its card on the settings page.
        .environment(model.equalizer)
        // What moves and how much is drawn, from Low Power Mode. Read here, so a change of Low
        // Power Mode reaches every view at once. Set below the overlays for the same reason as
        // above: the player is one of them.
        .environment(\.motionPlan, MotionPlan(saving: PowerSaving.shared.isOn))
        // Whether the pages are on their side. Set below the overlays for the same reason: the
        // welcome is one of them.
        .environment(\.sideLayout, pagesSideways)
    }

    var body: some View {
        dressed
        // Once for the life of the app. The screens are built again when the user chooses another
        // language (see `RPMApp`), and the model has already started by then.
        .task {
            guard !Self.started else { return }
            Self.started = true

            LaunchClock.mark("root appeared")
            MainActorWatch.start()
            openWhereTheScriptAsked()
            await model.start()
        }
        // Decides the report scope, then sends or asks about the crashes that are waiting. Once for
        // the life of the app, as above.
        .task {
            guard !Self.diagnosing else { return }
            Self.diagnosing = true
            await model.diagnostics.start()
        }
        // A shake of the phone opens Send feedback over whatever is on screen.
        .onReceive(NotificationCenter.default.publisher(for: .rpmShake)) { _ in openFeedback() }
        // The reader's own page and other people's pages rise over the app in one cover: someone else's page over
        // the reader's own, newest on top, as the Android app lays them over each other. The profile setup rises in
        // the same cover, alone.
        .fullScreenCover(isPresented: Binding(get: { settingUp || showingMe || !people.isEmpty },
                                              set: { if !$0 { settingUp = false; showingMe = false; people = [] } })) {
            ZStack {
                if settingUp, let me {
                    profileSetup(me)
                }
                if showingMe, let me {
                    PersonScreen(page: me, model: model, notices: notices,
                                 onBack: { showingMe = false },
                                 onOpenPerson: { openPerson($0) },
                                 onOpenAlbum: { album in showingMe = false; people = []; openAlbum(album) },
                                 onOpenNotice: { openNotice($0) },
                                 ownBadges: ownBadges, faces: sampleFaces, coverFor: reviewCover,
                                 onRecommend: { recommendAsk = RecommendAsk(item: $0) },
                                 onFavoritesShared: { await model.publishFavorites($0) })
                }
                if let page = people.last {
                    PersonScreen(page: page, model: model, notices: nil,
                                 onBack: { people.back(from: page) },
                                 onOpenPerson: { openPerson($0) },
                                 onOpenAlbum: { album in showingMe = false; people = []; openAlbum(album) },
                                 onOpenNotice: { openNotice($0) },
                                 faces: sampleFaces, coverFor: reviewCover)
                        .id(page.userId)
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(.easeOut(duration: 0.3), value: people.count)
            // Set on the cover's own content, as on the Feed tab, so a mention on any page over the app opens.
            .environment(\.openMention, openMention)
            // The profile pages lay themselves out for a phone on its side, with the same margin at
            // the top as the pages under the cover.
            .pagesTopRoom()
            .environment(\.sideLayout, pagesSideways)
            // The same for the recommendations and the favourites: their covers, their taps, the long-press
            // menus of the stations, and what rpm has decided about stations, which every `StationFace` needs (a
            // recommended station on a page or in a thread draws one, and stops the app without it).
            .environment(\.albumCover, albumCover)
            .environment(\.recommendedTap, recommendedTap)
            .environment(holds)
            .environment(model.radioState)
            // Over the pages, the recommend sheet opens from here: a sheet asked for under the cover does not show.
            .sheet(item: Binding(get: { coverUp ? recommendAsk : nil }, set: { recommendAsk = $0 })) { ask in
                recommendSheet(ask)
            }
        }
        // Without a page over the app, from a song's, a record's or a station's menu, or from the player.
        .sheet(item: Binding(get: { coverUp ? nil : recommendAsk }, set: { recommendAsk = $0 })) { ask in
            recommendSheet(ask)
        }
        // The menus offer Recommend while the reader is signed in.
        .onChange(of: model.who?.userId, initial: true) { _, userId in
            if userId == nil {
                holds.recommend = nil
            } else {
                holds.recommend = { item in recommendAsk = RecommendAsk(item: item) }
            }
        }
        // The reader's hearts for their page's Favourites tab, while they share them: the first publish once the
        // collection is read, and what waits from earlier. Again when the collection or the account changes.
        .task(id: CountsAsked(albums: model.albums.count, own: model.viewing.isOwn, userId: model.who?.userId)) {
            await model.publishFavorites()
        }
        // The photos the sample people borrow, found once.
        .task(id: profileSample != nil) { await findSampleFaces() }
        // The size of the collection, for the counts on the reader's page. Sent again only when
        // it changes. The account and the shelf are in the key too: the collection can arrive
        // before the account is known, and the report is for the reader's own shelf only.
        .task(id: CountsAsked(albums: model.albums.count, own: model.viewing.isOwn,
                              userId: model.who?.userId)) { await model.reportCounts() }
        // The badges the collection unlocks, sent once the reader's own page is read, from here and
        // not only from the open page. A badge sent can be a notification, so the count for the
        // Feed tab's dot is read again after it. The badges are worked out in the task, not for its
        // key: they walk the genre wall.
        .task(id: BadgesAsked(albums: model.albums.count, own: model.viewing.isOwn,
                              reader: me?.profile?.userId)) {
            guard let me, me.profile != nil else { return }
            let fresh = await me.reportBadges(ownBadges)
            if !fresh.isEmpty {
                await notices?.readUnread()
                celebrating = fresh
            }
        }
        // Another account signed in: its pages are not the last account's. Push is registered for whoever is signed
        // in now, by any way of signing in or out.
        //
        // A sign-in after nobody was signed in takes no ticket: nothing can be opening (``openNotice(_:)`` needs a
        // reader). So a push tapped at a cold launch, which the task below opens on the same change, is opened
        // whichever of the two SwiftUI runs first.
        .onChange(of: model.who?.userId) { old, _ in
            if old != nil { noticeTicket += 1 }
            me = nil
            showingMe = false
            settingUp = false
            celebrating = []
            notices = nil
            feed = nil
            people = []
            Task { await model.push.refresh() }
        }
        // A notification's post still being read is not opened over the list opened after it, nor after the page it
        // would open on was closed.
        .onChange(of: notices?.onScreen == true) { _, shown in
            if shown { noticeTicket += 1 }
        }
        .onChange(of: showingMe) { _, shown in
            guard !shown else { return }
            noticeTicket += 1
            me?.pendingEdit = false
        }
        // A tapped push, once the account it was sent to is signed in and no sheet is open over the app. See
        // ``openTappedPush()``.
        .task(id: [model.tappedPush?.notification.id ?? "", model.who?.userId ?? "", sheetOverTheApp ? "sheet" : ""]) {
            openTappedPush()
        }
        .sheet(item: $feedback) { shot in
            FeedbackSheet(screenshot: shot.png, email: model.who?.email,
                          send: { await model.diagnostics.sendFeedback($0) },
                          tickets: model.who == nil ? nil : { await model.diagnostics.tickets() },
                          onClose: { feedback = nil })
        }
        .sheet(isPresented: $showingUpload, onDismiss: {
            guard storageAfterUpload else { return }
            storageAfterUpload = false
            supportingFromNudge = true
        }) {
            if let uploads = model.uploads {
                UploadSheet(centre: uploads, quota: model.quota,
                            getStorage: { storageAfterUpload = true },
                            // The picker lists the music library, so the key needs access to it.
                            choose: model.phoneMusic.access == .granted ? {
                                Task {
                                    let waiting = await uploads.engine.waitingTracks()
                                    choosing = WaitingPick(waiting: waiting, held: model.heldMusic)
                                }
                            } : nil,
                            showCollection: { tab = .library })
                .sheet(item: $choosing) { pick in
                    PhonePicker(music: model.phoneMusic, held: pick.held, mode: .replaceWaiting(pick.library),
                                leave: { choosing = nil },
                                upload: { tracks, playlists in
                                    // Noted before the first suspension, so a check meanwhile does not
                                    // offer these songs. The files that wait are kept: the picker does
                                    // not list them.
                                    model.noteSeen(model.phoneMusic.items ?? [])
                                    await model.choose(tracks + pick.files, playlists: playlists)
                                    choosing = nil
                                })
                    .uploadSheetFace()
                }
            }
        }
        .sheet(item: $addingMusic) { ask in
            AddMusicSheet(music: model.phoneMusic, quota: model.quota, held: ask.held,
                          uploadPicked: { tracks, playlists in
                              // Noted before the first suspension, so a check meanwhile does not offer
                              // these songs.
                              model.noteSeen(model.phoneMusic.items ?? [])
                              await model.upload(tracks, playlists: playlists)
                          },
                          uploadFiles: { await model.upload($0, playlists: []) })
        }
        // The subscription sheet from the supporter pop-up's Become a supporter, as from the settings page's key,
        // and from Get more storage in the upload sheet.
        .sheet(isPresented: $supportingFromNudge, onDismiss: { Task { await model.syncSupport() } }) {
            if let account = model.supporterAccount {
                SupporterSheet(account: account, onPurchase: { await model.purchased($0) })
            }
        }
        // The supporter pop-up: the launch is counted once the app shows, and a due launch waits until nothing is over
        // the app. See ``considerNudge()``.
        .task(id: NudgeAsked(showing: model.standing == .showing, idle: nudgeIdle)) { await considerNudge() }
        // The check for new music on the phone runs whenever what it reads changes. In a view of its own,
        // because it reads the collection, which changes as tracks land. See ``OwnReads``.
        .background {
            OwnReads {
                Color.clear.onChange(of: model.newMusicFacts, initial: true) { model.checkNewMusic() }
            }
        }
        .alert(Loc.get("Crash_PromptTitle"),
               isPresented: Binding(get: { model.diagnostics.asksAboutCrashes }, set: { _ in })) {
            Button(Loc.get("Crash_PromptSend")) { Task { await model.diagnostics.answer(send: true) } }
            Button(Loc.get("Crash_PromptDontSend"), role: .cancel) {
                Task { await model.diagnostics.answer(send: false) }
            }
        } message: {
            Text(Loc.get("Crash_PromptBody"))
        }
        // The online heartbeat beats while the app is on the screen (or playing; see `playerWatch`).
        .onChange(of: phase, initial: true) { _, now in
            model.presence.set(foreground: now != .background)
            model.sceneChanged(to: now)
        }
        // **Returning to the foreground reads the playlists again.** Only the playlists are read:
        // the wall has its own key, and reading a whole library is expensive, while reading the
        // playlists when nothing changed is one request. The read does not change the screen
        // while it runs, and does not change it if it fails.
        .onChange(of: phase) { _, now in
            if now == .active {
                CrashWatch.sceneBecameActive()
            } else {
                model.diagnostics.sceneLeftActive()
            }
            if now == .background { CrashWatch.sceneWentToBackground() }

            // When the app leaves the foreground, the current record is settled, so the last
            // thing that the user listened to is counted and is not lost with the session.
            guard now == .active else {
                if now == .background {
                    // The record on the deck is counted before the app is suspended, and the log
                    // is saved before iOS can end the process. Otherwise everything counted in
                    // this session would exist only in memory.
                    model.player.settlePlay()
                    Task { await model.plays.save() }
                }
                return
            }

            Task { await model.rereadPlaylists() }

            // Start the downloads that could not start while the app was in the background, such
            // as tracks that were not yet signed when the last batch finished.
            Task { await model.downloads.pump() }

            // Also read the play history, for the same reason as the playlists: it can change on
            // the computer as well as on the phone.
            Task { await model.syncPlays() }

            // A renewal, a refund or a purchase on another device can happen while the app is away.
            Task { await model.syncSupport() }
        }
        // **The wait mark is also shown over a switch to another collection**, for as long as the
        // model reports that the collection is arriving, plus half a second for the banner's first
        // pictures. Without it the new collection would appear in pieces: titles, then sleeves,
        // then the photo.
        .onChange(of: model.shelfArriving) { _, arriving in
            guard !arriving else {
                withAnimation(.easeIn(duration: 0.15)) { covering = true }
                return
            }

            Task {
                try? await Task.sleep(for: .milliseconds(500))

                // Another switch started during the hold, and that switch controls the cover now.
                guard !model.shelfArriving else { return }
                withAnimation(.easeOut(duration: 0.35)) { covering = false }
            }
        }
        // The wait mark is kept over the wall for its first frames, and then until the home screen
        // has drawn what it opens on, so the app shows a finished page and not one that is still
        // filling in. The home screen is worked out before the shell appears (see
        // `AppModel.show`), and the banner's front card fetches its sleeve and photograph under
        // this mark. The page reports when it has them. The wait is limited by `homeWaitsAtMost`.
        //
        // **The flag is polled and not awaited**, so it does not matter whether the page reports
        // that it is ready before or after the 400 ms: `homeReady` is a state that is read when
        // it is needed.
        .onChange(of: model.standing) { _, now in
            guard now == .showing else {
                homeReady = false
                return
            }

            covering = true
            Task {
                try? await Task.sleep(for: .milliseconds(400))

                let cap = ContinuousClock.now.advanced(by: Self.homeWaitsAtMost)
                while !homeReady, ContinuousClock.now < cap {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                withAnimation(.easeOut(duration: 0.35)) { covering = false }
                shellShown = true
            }
        }
        // **When offline, show all of the user's own records, with the ones that are not on the
        // phone greyed.** A borrowed collection cannot be read without a network, so the app
        // switches to the user's own. The value is the settled reading, the same one that the
        // offline bar draws, so a short Wi-Fi handover does not change the screen.
        .onChange(of: model.reading.isOnline) { _, online in
            guard !online, model.standing == .showing else { return }
            showWhatPlaysOffline()
        }
        // A downloaded playlist follows its list: a song added on the computer or on this phone is
        // downloaded, and a song taken out leaves the phone. See `AlbumDownloads.follow(_:)`.
        .onChange(of: model.playlists, initial: true) { _, lists in
            model.downloads.follow(lists)
        }
        // Debug only. See `AppModel.start()`. The key is not known until the library has loaded,
        // so it cannot be read with the other script values.
        .onChange(of: model.openedByScript) { if let key = $1 { opened = [.album(key)] } }
        // The language of the artist and album descriptions, chosen on the settings page. The
        // next page opened reads it. See ``ArticleLanguages``.
        .onChange(of: articleLanguage) { _, chosen in
            model.articles.languages = ArticleLanguages.wikipedias(chosen: chosen,
                                                                   phone: Locale.preferredLanguages)
        }
    }

    /// What the settings page stores for the descriptions' language. See ``ArticleLanguages``.
    @AppStorage(ArticleLanguages.key) private var articleLanguage = ""

    /// Called when the connection is lost. It shows the library tab, on the records, on the
    /// user's own shelf.
    ///
    /// The stacks are cleared only when the shelf changes. An open page of the user's own shelf
    /// stays open, because its record is still there and may be on the phone.
    private func showWhatPlaysOffline() {
        if !model.viewing.isOwn {
            opened = []
            lists = []
            browsing = []
            homePath = []
            genrePath = []
            Task { await model.open(.own) }
        }

        tab = .library
        mode = .albums
    }

    /// Whether the welcome shows: on the first launch with an account (``FirstRun``), over the
    /// reader's own collection, once the opening screen and the wait mark have gone.
    private var welcomeDue: Bool {
        !FirstRun.shared.welcomed && model.standing == .showing && model.viewing.isOwn
            && !covering && !opening
    }

    /// Whether the first-run hints may show now: after the welcome, over the reader's own
    /// collection, and not while the wait mark, the opening screen, the stage or a picker is up,
    /// nor while the phone is on its side (the Modern player has no grip to point at, and the
    /// hints point at the upright tab bar). They wait until the phone is upright again.
    private var coachAllowed: Bool {
        FirstRun.shared.welcomed && model.standing == .showing && model.viewing.isOwn
            && !covering && !opening && !staged && !onStage && !pagesSideways
            && !model.pickingLibrary && model.filing == nil
    }

    /// The welcome's supporter ask: for an account the quota says does not pay (a closed beta tester
    /// included, as on the settings page). Nil while the quota is not known, so a supporter is never
    /// asked because the quota has not arrived.
    private var welcomeSupport: Welcome.Support? {
        guard model.quota?.supporterOffer == .become, let account = model.supporterAccount else { return nil }
        return Welcome.Support(account: account,
                               purchase: { await model.purchased($0) },
                               closed: { Task { await model.syncSupport() } })
    }

    /// Whether the app is up with nothing over it, so the supporter pop-up may show: after the welcome, and not while the
    /// wait mark, the opening screen, the player, the stage, a picker, a card or a sheet is up.
    private var nudgeIdle: Bool {
        FirstRun.shared.welcomed && model.standing == .showing && !covering && !opening && !staged && !onStage
            && !playing.up && !model.pickingLibrary && model.filing == nil && model.queueQuestion == nil
            && !showingMe && people.isEmpty && !settingUp && feedback == nil && !showingSupport && !managingSubscription
            && !showingDownloads && writing == nil && reporting == nil && feedReview == nil
            && !model.diagnostics.asksAboutCrashes && !nudging && !supportingFromNudge
    }

    /// Decides once per process whether the supporter pop-up shows. The launch is counted as soon as the app shows
    /// (``countLaunch()``). On a due launch (``SupporterNudge/onLaunch(_:)``) it waits until the app has been idle for
    /// ``nudgeSettles``, then for the quota, and asks ``SupporterNudge/due(launch:supporter:)``. When the app stops
    /// being idle, the task is cancelled and the wait starts again the next time it is idle.
    private func considerNudge() async {
        guard model.standing == .showing else { return }
        let launch = Self.countLaunch()
        guard nudgeIdle, !Self.nudgeSettled else { return }
        guard SupporterNudge.onLaunch(launch) else {
            Self.nudgeSettled = true
            return
        }

        try? await Task.sleep(for: Self.nudgeSettles)
        guard !Task.isCancelled else { return }

        // The quota is nil while it is not read, and after a read that failed. Nil is "not known", never "free". It is
        // polled, as the launch hold polls `homeReady`.
        let cap = ContinuousClock.now.advanced(by: Self.nudgeWaitsForPlan)
        while model.quota == nil, ContinuousClock.now < cap {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }

        Self.nudgeSettled = true
        let plan = model.quota.map { SupporterNudge.Plan.of(supporter: $0.supporter, tester: $0.tester) }
        guard SupporterNudge.due(launch: launch, plan: plan),
              model.supporterAccount != nil else { return }
        nudging = true
    }

    /// Counts this launch for the supporter pop-up and gives its number: 1 for the first launch that reached the app.
    /// The count is kept in the defaults (``SupporterNudge/launchesKey``). It goes up once per process: every later call
    /// gives the same number, so screens built again (a new language, a sign-in after a sign-out) are not a new launch.
    @MainActor
    private static func countLaunch() -> Int {
        if launchNumber == 0 {
            let store = UserDefaults.standard
            launchNumber = store.integer(forKey: SupporterNudge.launchesKey) + 1
            store.set(launchNumber, forKey: SupporterNudge.launchesKey)
        }
        return launchNumber
    }

    /// The song the welcome plays: see ``WelcomeSong``. Only what can be played now: offline, a
    /// record on the phone.
    private func welcomeSong() -> (album: CloudAlbum, at: Int)? {
        let playable = PlayableHere(isOnline: model.reading.isOnline, onPhone: model.downloads.onPhone)
        return WelcomeSong.pick(model.albums, played: model.played,
                                isMarked: { model.isTrackMarked($0) },
                                canPlay: { playable.canPlay($0.key) })
    }

    /// Whether the stage, or the Modern player on its side, should be shown: the phone is turned,
    /// a record is loaded and the player is up. A stage with nothing loaded is a black screen with
    /// a wordmark. Turned with the player down, the pages are laid out on their side instead
    /// (``pagesSideways``).
    private var onStage: Bool { vertical == .compact && loadedNow && playing.up }

    /// Whether a record or a station is loaded. This is a condition for the stage, and it lets go
    /// of a portrait asked for by the stage's key when the music stops (``StageOrientation``).
    ///
    /// **Read only in ``playerWatch``.** It reads the player, which changes on every change of
    /// track. The shell reads ``loadedNow``, which changes only when this answer does.
    private var loaded: Bool {
        model.player.current != nil || model.player.station != nil
    }

    /// The last answer of ``loaded``, kept by ``playerWatch``.
    @State private var loadedNow = false

    /// Takes the screenshot first, while the screen the person is reporting is still showing, then
    /// opens the sheet over it. Every build offers this, from a shake and from the settings.
    private func openFeedback() {
        guard feedback == nil else { return }
        feedback = FeedbackShot(png: WindowShot.capture())
    }

    /// Opens a named screen, so that a script can show a page.
    ///
    /// The simulator accepts no synthetic taps, so a screen that is three steps deep can
    /// otherwise only be reached by hand. Debug only: a release build does not read this.
    private func openWhereTheScriptAsked() {
        #if DEBUG
        let asked = ProcessInfo.processInfo.environment

        if let name = asked["RPM_OPEN_TAB"], let want = RPMTab(rawValue: name) { tab = want }

        // RPM_SWITCH_TAB: another tab, opened after RPM_OPEN_AFTER seconds, as a press on the tab key
        // opens it. For looking at the change from one tab to another.
        if let name = asked["RPM_SWITCH_TAB"], let want = RPMTab(rawValue: name) {
            let wait = Double(asked["RPM_OPEN_AFTER"] ?? "") ?? 0
            Task {
                try? await Task.sleep(for: .seconds(wait))
                tab = want
            }
        }

        if asked["RPM_OPEN_PLAYER"] != nil { playing.raise() }
        if let key = asked["RPM_OPEN_ALBUM"], !key.isEmpty { opened = [.album(key)] }

        // The view of the library tab, and one artist's page on it. A script can ask for every
        // view and not only the artists, because the choice is stored between launches, and a
        // script that could only ask for the artists could not return to the records. The
        // artist is given by name and not by key, because the wall is built on names.
        if let want = asked["RPM_LIBRARY_MODE"], let picked = LibraryMode(rawValue: want) {
            mode = picked
        }

        if let name = asked["RPM_OPEN_ARTIST"], !name.isEmpty {
            mode = .artists
            // RPM_OPEN_AFTER: the page is pushed after this many seconds and slides in, as after a
            // tap. See the same switch in `AppModel`.
            if let wait = Double(asked["RPM_OPEN_AFTER"] ?? "") {
                Task {
                    try? await Task.sleep(for: .seconds(wait))
                    browsing = [.artist(name)]
                }
            } else {
                browsing = [.artist(name)]
            }
        }

        // A person's page over the app: "me" for the reader's own, or a user id. It waits for the
        // sign-in, because the reader's own page is known by the account's id.
        if let person = asked["RPM_OPEN_PROFILE"], !person.isEmpty {
            Task {
                while model.who == nil { try? await Task.sleep(for: .milliseconds(250)) }
                openPerson(person == "me" ? model.who?.userId ?? "" : person)
            }
        }

        switch asked["RPM_OPEN_LIST"] {
        case "queue": lists = [.queue]
        case "favorites": lists = [.favorites]
        case .some(let id) where !id.isEmpty: lists = [.playlist(id)]
        default: break
        }

        // Every vertical scroll view on the screen is scrolled by this amount after twelve seconds,
        // for a screenshot of a scrolled page. The simulator accepts no scroll gestures.
        if let asked = asked["RPM_SCROLL_BY"], let by = Double(asked) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { Self.scrollEverything(by: by) }
        }
        #endif
    }

    #if DEBUG
    private static func scrollEverything(by: Double) {
        func visit(_ view: UIView) {
            if let scroller = view as? UIScrollView,
               scroller.contentSize.height + scroller.adjustedContentInset.top
                   + scroller.adjustedContentInset.bottom > scroller.bounds.height,
               scroller.contentSize.width <= scroller.bounds.width + 1 {
                scroller.setContentOffset(
                    CGPoint(x: scroller.contentOffset.x, y: by - scroller.adjustedContentInset.top),
                    animated: false)
            }
            view.subviews.forEach(visit)
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach(visit)
        }
    }
    #endif

    // MARK: The app once there is something to show

    /// A screen, the player and the tab bar. The player and the tab bar below the screen are one
    /// stack, because they move together.
    private var shell: some View {
        ZStack {
            // **Home is built once and kept, under whichever tab is shown.** If it were rebuilt
            // each time, opening a record from it and returning would reset it: scrolled to the
            // top, on the first card, every row at its start. Kept, it stays where the user left
            // it. While another tab is shown, it receives no touches, is not read by VoiceOver,
            // and its animated rooms stop (`onScreen`), so it costs no frames.
            //
            // Its rooms rest while it is not shown, and under the player.
            //
            // **The offset is the only thing that shows or hides it.** Off the screen it stands
            // just past the edge, as every tab's page does (``TabSlide``), so it needs no opacity.
            // Do not add an opacity or an `animation(nil, value:)` here. The home screen is a
            // `NavigationStack`, which UIKit draws, and UIKit moves it with the animation that
            // reaches the stack itself. An `animation(nil, value:)` written before the offset
            // takes that animation away, and the page jumps off the screen instead of sliding.
            // An opacity that changes in the slide's animation fades the page instead.
            home
                .environment(\.roomsRest, tab != .home || playing.up)
                .offset(x: TabSlide.place(of: RPMTab.home.place, shown: tab.place) * pageWidth)
                .allowsHitTesting(tab == .home)
                .accessibilityHidden(tab != .home)

            // The other tabs' pages. Each is built when its tab is shown, slides in, and is taken
            // away once it has slid off the screen. See ``slide(to:)``.
            ForEach(pagesOnScreen, id: \.self) { which in
                tabPage(which)
                    .environment(\.roomsRest, which != tab || playing.up)
                    .offset(x: TabSlide.place(of: which.place, shown: tab.place) * pageWidth)
                    .transition(AnyTransition.offset(x: TabSlide.entry(from: cameFrom.place, to: which.place) * pageWidth))
                    .allowsHitTesting(which == tab)
                    .accessibilityHidden(which != tab)
            }
        }
        .background {
            GeometryReader { box in
                Color.clear.preference(key: ShellWidth.self, value: box.size.width)
            }
        }
        .onPreferenceChange(ShellWidth.self) { pageWidth = $0 }
        // The pages are dimmed under the new-music card, and take no tap until it is answered. Before
        // the inset of the chrome, so the dimming ends where the chrome begins.
        .overlay {
            if newMusicShown {
                Color.black.opacity(0.25)
                    .ignoresSafeArea(.container, edges: [.top, .horizontal])
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: newMusicShown)
        // `spacing: 0`, because the default spacing is eight points. With it, the content of the
        // pages that the shell's inset reaches would end eight points above the bar. That shows a
        // band of background over the bar on every screen outside a navigation stack.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OwnReads { chromeBar }
                // Asked before a tap replaces a queue that the user changed. iOS points the
                // dialog's arrow at the view it is attached to, so it is attached here: it opens
                // above the mini player and leaves the song that is playing in sight. One dialog
                // for the whole app, because a tap on every page reaches `AppModel.play`.
                .confirmationDialog(Loc.get("Rpm_Queue_DiscardTitle"),
                                    isPresented: Binding(get: { model.queueQuestion != nil },
                                                         set: { if !$0 { model.queueQuestion = nil } }),
                                    titleVisibility: .visible,
                                    presenting: model.queueQuestion) { question in
                    Button(Loc.get("Rpm_Queue_Discard"), role: .destructive) {
                        Task { await model.answer(question.discard()) }
                    }
                    Button(Loc.get("Rpm_Queue_PlayNowKeep")) {
                        Task { await model.answer(question.keepQueue()) }
                    }
                    Button(Loc.get("Common_Cancel"), role: .cancel) {}
                } message: { _ in
                    Text(Loc.get("Rpm_Queue_DiscardMessage"))
                }
        }
        .onPreferenceChange(ChromeHeight.self) { chrome = $0 }
        .onPreferenceChange(NewMusicShown.self) { newMusicShown = $0 }
        // On its side, the tabs stand in a rail at the leading edge, over the pages, which keep
        // clear of it. See ``SideLayout``.
        .tabRail(pagesSideways, showing: Binding(get: { tab }, set: { tab = $0 }),
                 onAgain: { backToFirstPage(of: $0) })
        // On its side the phone keeps nothing clear at the top, so the pages and the rail keep a
        // margin there of their own. Outside the rail, so the rail moves down with the pages.
        .pagesTopRoom()
        // Which records can be played now, for every tile and row that is greyed. See
        // ``PlayableHere``.
        .environment(\.rpmPlayable, PlayableHere(isOnline: model.reading.isOnline,
                                                  onPhone: model.downloads.onPhone))
        // **The app does not move when the keyboard opens.** By default SwiftUI treats the
        // keyboard as a safe area and lifts everything that is inset at the bottom above it. Then
        // opening the library's search box would move the tab bar, the mini player and the whole
        // page up the screen. Other iOS apps do not do this: the keyboard appears over the bottom
        // of the app. A list is responsible for keeping its own last rows visible. See
        // ``PageFoot``.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // Shown over everything in the app, as the Uno app attaches it to the shell. A song can be
        // filed from any list, and the picker stays after the row that opened it is gone.
        .overlay {
            if model.pickingLibrary {
                LibraryPicker(rows: model.shelfRows,
                              onOpen: { shelf in
                                  opened = []
                                  browsing = []
                                  lists = []
                                  homePath = []
                                  genrePath = []
                                  Task { await model.open(shelf) }
                              },
                              onClose: { model.pickingLibrary = false })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.pickingLibrary)
        .overlay {
            if let track = model.filing {
                PlaylistPickSheet(
                    track: track, playlists: model.playlists, shelf: model.viewing,
                    onAdd: { set, song, already in
                        await model.addToPlaylist(set, tracks: [song], whenAlreadyThere: already)
                    },
                    onMake: { name, folder, tracks in
                        await model.makePlaylist(name: name, in: folder, tracks: tracks)
                    },
                    onClose: { model.filing = nil })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.filing?.rpmId)
        .task(id: model.filing?.rpmId) {
            // The picker shows the playlist tree, and the tab that reads the playlists may not have
            // been opened. They are read once, when they are first needed.
            guard model.filing != nil else { return }
            await model.showPlaylists()
        }
    }

    /// The player over the app. Built in a view of its own, see the overlay that shows it.
    private var playerSheet: some View {
        NowPlayingSheet(player: model.player, art: model.playingArt,
                        marked: model.isTrackMarked(model.player.current),
                        lyrics: model.lyrics,
                        lookingUpLyrics: model.lookingUpLyrics,
                        onNeedLyrics: { await model.readLyrics() },
                        karaoke: karaokeWanted && model.isSupporter,
                        measured: model.measuredLines,
                        onNeedTiming: { await model.readMeasured() },
                        onWarmNext: { await model.warmNextTiming() },
                        onMark: { on in Task { await model.markTrack(on) } },
                        songMenu: songMenu,
                        pull: $playing,
                        // A starter track cannot go in a playlist: the cloud does not
                        // hold it (`StarterTracks`).
                        onFile: model.player.current
                            .flatMap { StarterTracks.isStarter($0.rpmId) ? nil : $0 }
                            .map { track in { model.filing = track } },
                        onAlbum: model.player.current.flatMap { track in
                            let key = AlbumGrouping.key(for: track)
                            guard model.albums.contains(where: { $0.key == key }) else { return nil }
                            // The mode is set as well as the tab: the record is pushed
                            // onto the albums stack, and the library has two other views
                            // whose stacks would not show it.
                            return { tab = .library; mode = .albums; opened = [.album(key)] }
                        },
                        // The artists view of the library, with the artist's page
                        // pushed on its own stack, as `RPM_OPEN_ARTIST` does.
                        onArtist: model.player.current.flatMap { track in
                            guard let who = readArtists.artist(of: track, in: model.albums)
                            else { return nil }
                            return { tab = .library; mode = .artists; browsing = [.artist(who.name)] }
                        },
                        playingOn: model.player.castingTo?.name,
                        onSpeakers: { close in
                            AnyView(SpeakerSheet(
                                speakers: model.speakers,
                                playingOn: model.player.castingTo,
                                looking: model.lookingForSpeakers,
                                trouble: model.castTrouble,
                                onPick: { speaker in
                                    Task { await model.cast(to: speaker); close() }
                                },
                                onHandset: { Task { await model.stopCasting(); close() } },
                                onAgain: { Task { await model.findSpeakers() } },
                                onClose: close)
                                // The search for speakers starts when the sheet opens
                                // and not when the app starts. It takes a few seconds, and
                                // there is no reason to spend them for a user who never
                                // opens the sheet.
                                .task { await model.findSpeakers() })
                        },
                        sideways: sidewaysPlayer)
    }

    /// The stage, over everything while the phone is turned. Built in a view of its own, because
    /// it reads the player.
    private var stageScreen: some View {
        StageView(player: model.player, playing: model.playing,
                  playingOn: model.player.castingTo?.name,
                  backdrops: model.backdrops,
                  onSpeakers: { close in
                      AnyView(SpeakerSheet(
                          speakers: model.speakers,
                          playingOn: model.player.castingTo,
                          looking: model.lookingForSpeakers,
                          trouble: model.castTrouble,
                          onPick: { speaker in
                              Task { await model.cast(to: speaker); close() }
                          },
                          onHandset: { Task { await model.stopCasting(); close() } },
                          onAgain: { Task { await model.findSpeakers() } },
                          onClose: close)
                          .task { await model.findSpeakers() })
                  },
                  // The stage goes with the player under it, and the pages show on their side.
                  onClose: { playing.putAway() })
    }

    /// "Upload new music without asking", on the new-music card and in Settings.
    private var withoutAsking: Binding<Bool> {
        Binding(get: { model.uploadsWithoutAsking }, set: { model.uploadsWithoutAsking = $0 })
    }

    /// The mini player and the tab bar. Built in a view of its own, because it reads the record
    /// that plays.
    private var chromeBar: some View {
        RPMChrome(player: model.player, art: model.playingArt,
                  showing: Binding(get: { tab }, set: { tab = $0 }),
                  upload: model.uploads,
                  newMusic: model.newMusic.isEmpty ? nil
                      : NewMusicOffer(music: model.phoneMusic, items: model.newMusic,
                                      upload: { await model.uploadNewMusic() },
                                      notNow: { model.notNow() },
                                      withoutAsking: withoutAsking),
                  onAgain: { backToFirstPage(of: $0) },
                  onOpen: { playing.raise() },
                  onUpload: { showingUpload = true })
    }

    /// What the shell does when the player changes: it rests the rooms after a pause, lets go of
    /// an asked-for portrait when the music stops, puts the player away when the music ends, and
    /// stops the opening sound.
    ///
    /// **In a view of its own, and not on ``body``.** These read the player, which changes on
    /// every change of track and on every play and pause. Read in ``body``, each change would run
    /// the whole root again, and with it every page open in its stacks. See ``OwnReads``.
    private var playerWatch: some View {
        OwnReads {
            Color.clear
                // The player's room and spectrum rest once the music has been paused for a
                // moment. Not at once: a track takes a second to open, and the light fades out
                // after a pause.
                .task(id: model.player.isPlaying) {
                    guard !model.player.isPlaying else {
                        pausedAWhile = false
                        return
                    }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    pausedAWhile = true
                }
                // When the music stops, a portrait asked for by the stage's key is let go, so the
                // app follows the phone again. See `StageOrientation`.
                //
                // The answer is also kept in `loadedNow`, which is what the shell reads.
                .onChange(of: loaded, initial: true) { _, now in
                    loadedNow = now
                    StageOrientation.allow(loaded: now)
                }
                // **When playback ends**, the player is put away and the tab shown is the one
                // that the music came from: the library for a record, the radio for a station.
                //
                // The value is read from the player and not set by the code that handles the stop
                // key. Playback can end in two ways, and only one of them is a key press. A queue
                // that plays to its end ends in the same way as the key, and a screen that reacted
                // only to the key would leave the mini player at the bottom of the app over a
                // record that has finished. See `Player.isOver`.
                .onChange(of: model.player.isOver) { _, over in
                    guard over else { return }

                    playing.putAway()

                    // The tab that the music came from. Home is never the result: the record has
                    // finished playing, and the place to see what played is the collection it
                    // came from.
                    tab = model.player.wasTheRadio ? .radio : .library
                }
                // The opening sound gives way to the music, as the desktop's does. The online heartbeat goes on in
                // the background while something plays.
                .onChange(of: model.player.isPlaying) { _, playing in
                    if playing { OpeningSound.stop() }
                    model.presence.set(playing: playing)
                }
        }
    }

    /// The page of a tab other than home. Home is built once in ``shell`` and is not built here.
    ///
    /// Each page is a property of its own, and so is each view of the library. In one expression
    /// they take the compiler too long to type-check, and the build fails.
    @ViewBuilder
    private func tabPage(_ which: RPMTab) -> some View {
        switch which {
        case .home: EmptyView()
        case .library: libraryTab
        case .radio: radioTab
        case .feed: feedTab
        case .settings: settingsTab
        }
    }

    /// The library tab. Its four views slide across one another in the order of the row of views,
    /// as the tabs do (``SlidingPages``).
    ///
    /// A view at its first page is held, as the settings page is: its row of views stays where it
    /// is, the pill in the row moves to the new view, and the header and what is under the row
    /// slide. A view with a page pushed on its stack slides whole, because the pushed page has no
    /// row. Held views draw no ground of their own, so the tab draws one behind them.
    private var libraryTab: some View {
        SlidingPages(mode, holding: { atFirstPage($0) }) { which in libraryView(which) }
            .groundBehindHeldPages()
    }

    /// Whether the stack of a library view shows its first page, with nothing pushed on it.
    private func atFirstPage(_ which: LibraryMode) -> Bool {
        switch which {
        case .albums: return opened.isEmpty
        case .artists: return browsing.isEmpty
        case .genres: return genrePath.isEmpty
        case .playlists: return lists.isEmpty
        }
    }

    /// One view of the library tab, with its own stack.
    @ViewBuilder
    private func libraryView(_ which: LibraryMode) -> some View {
        switch which {
        case .artists: artistsView
        case .genres: genresView
        case .playlists: playlistsView
        case .albums: albumsView
        }
    }

    /// This view has its own stack and its own path. Switching back to the records must
    /// not leave an artist's page on the screen, and returning to the artists must not
    /// show the place where the user was in the records.
    private var artistsView: some View {
        NavigationStack(path: $browsing) {
            ArtistsPage(
                inOrder: { readArtists.artists(model.albums, in: $0) },
                albums: readArtists.albums(model.albums),
                standing: model.wallStanding, covers: covers,
                mode: $mode, lender: model.lender,
                onOpen: { browsing.append(.artist($0.name)) },
                onRefresh: { await model.refresh() })
                .restsWhileCovered()
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: LibraryStep.self) { step in
                    page(step, on: $browsing).restsWhileCovered().footRoom(chrome, .insideAStack)
                }
        }
    }

    /// This view has its own stack and path, as the artists view does. A genre opened
    /// here must not be on screen after the user goes to the records.
    private var genresView: some View {
        NavigationStack(path: $genrePath) {
            GenresPage(genres: readGenres.genres(model.albums),
                       standing: model.wallStanding,
                       mode: $mode, lender: model.lender,
                       onOpen: { genrePath.append(.genre($0.name)) },
                       onRefresh: { await model.refresh() })
                .toolbar(.hidden, for: .navigationBar)
                .restsWhileCovered()
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: GenreStep.self) { step in
                    genrePage(step).restsWhileCovered().footRoom(chrome, .insideAStack)
                }
        }
    }

    /// The first page of the playlists' stack. See ``playlistsView``.
    private var playlistsRoot: some View {
        PlaylistsPage(
            playlists: model.playlists,
            mode: $mode,
            // Nil and not empty on a borrowed shelf. A track on a borrowed shelf
            // cannot be marked from a phone, so the list would always be empty.
            favorites: model.viewing.isOwn ? model.favoriteTracks : nil,
            covers: covers, lender: model.lender, owner: model.ownerName,
            standing: model.playlistStanding,
            albums: model.albums,
            onOpen: { row in if let open = named(row) { lists.append(open) } },
            onReread: { await model.rereadPlaylists() },
            onMake: { name, folder, tracks in
                await model.makePlaylist(name: name, in: folder, tracks: tracks)
            },
            history: model.playedLately,
            onOpenHistory: { lists.append(.history) })
    }

    /// The lists have their own stack, so that a playlist pushed here is not still on
    /// screen after the user goes to the records. Both views are on the library tab.
    private var playlistsView: some View {
        NavigationStack(path: $lists) {
            // It reads the songs played lately, which change as songs play, so it is built in a
            // view of its own. See ``OwnReads``.
            OwnReads { playlistsRoot }
                .restsWhileCovered()
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: OpenList.self) { open in
                    page(open, back: { lists.back(from: open) })
                        .toolbar(.hidden, for: .navigationBar)
                        .restsWhileCovered()
                        .footRoom(chrome, .insideAStack)
                }
        }
        .task { await model.showPlaylists() }
    }

    /// The stack belongs to the library and not to the app. A record pushed here must
    /// not still be on screen after the user goes to the account.
    private var albumsView: some View {
        NavigationStack(path: $opened) {
            LibraryPage(
                albums: model.albums, standing: model.wallStanding, covers: covers,
                inOrder: inOrder, mode: $mode,
                lender: model.lender,
                upload: model.viewing.isOwn ? model.uploads.map { uploads in
                    LibraryUpload(centre: uploads, addMusic: { addingMusic = AddMusicAsk(held: model.heldMusic) })
                } : nil,
                onOpen: { opened.append(.album($0.key)) },
                onPlay: { track in Task { await model.play(track) } },
                onRefresh: { await model.refresh() },
                isTrackMarked: { model.isTrackMarked($0) },
                isTrackMine: { model.isTrackMine($0) },
                onMarkTrack: { track, on in Task { await model.mark(track, on) } },
                onFile: { model.filing = $0 },
                upNext: .send { model.playNext($0) },
                found: LibraryPage.Findable(
                    artists: readArtists.artists(model.albums),
                    genres: readGenres.genres(model.albums),
                    playlists: model.playlists,
                    albums: readArtists.albums(model.albums)),
                onOpenArtist: { opened.append(.artist($0.name)) },
                onOpenGenre: { opened.append(.genre($0.name)) },
                onOpenList: { opened.append(.list(.playlist($0.id))) })
                .restsWhileCovered()
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: LibraryStep.self) { step in
                    page(step, on: $opened).restsWhileCovered().footRoom(chrome, .insideAStack)
                }
        }
        // The albums of an upload from this phone show how far they are, on the own collection only.
        .environment(\.rpmUploadAlbums, model.viewing.isOwn ? (model.uploads?.albums ?? .none) : .none)
        // The search finds playlists as well, so they are read with the records' view too:
        // once a session, as the playlists' own view reads them.
        .task { await model.showPlaylists() }
    }

    /// The radio tab: its home, and the tuner opened from it on the tab's own stack.
    private var radioTab: some View {
        NavigationStack(path: $radioPath) {
            radioHome
                .toolbar(.hidden, for: .navigationBar)
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: RadioStep.self) { step in
                    radioPage(step).footRoom(chrome, .insideAStack)
                }
        }
        // Run each time the radio is shown and when another library is opened, so that
        // a shared library's saved stations are its owner's current stations.
        .task(id: [model.who?.userId ?? "", model.viewing.ownerId]) {
            await model.readSharedStations()
        }
    }

    /// The radio tab's first page. See ``RadioHome``.
    private var radioHome: some View {
        RadioHome(heard: model.radioShelves.heard, heardRows: model.radioShelves.heardRows,
                  local: model.radioShelves.local,
                  popular: model.radioShelves.popular, saved: model.savedStations,
                  savedAt: model.saved.savedAt,
                  covers: covers,
                  onScreen: tab == .radio && radioPath.isEmpty,
                  // Counted once per process: every call gives the same number.
                  launch: Self.countLaunch(),
                  stationsOf: { await model.radioShelves.stations(of: $0, country: $1) },
                  stationsIn: { await model.radioShelves.stations(in: $0) },
                  onTune: { model.tune($0) },
                  onOpenTuner: { radioPath.append(.tuner) },
                  onOpenGroup: { radioPath.append(.group($0.id)) })
            // Each time the home is shown: what is out of date is read again, and the rules on
            // which stations are hidden, at most once an hour.
            .task {
                model.radioShelves.refresh()
                await model.radioState.refresh()
            }
    }

    /// A page over the radio's home: the tuner, or a station group's page.
    @ViewBuilder
    private func radioPage(_ step: RadioStep) -> some View {
        switch step {
        case .tuner: tuner
        case .group(let id): groupPage(id)
        }
    }

    /// A station group's page. It reads the player, so it is built in a view of its own. See
    /// ``OwnReads``.
    private func groupPage(_ id: String) -> some View {
        OwnReads { groupPageContent(id) }
            .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func groupPageContent(_ id: String) -> some View {
        let rules = model.radioState.rules
        if let group = rules.group(id) {
            StationGroupPage(group: group, others: rules.others(than: group),
                             saved: model.savedStations, covers: covers,
                             tuned: model.player.station?.uuid,
                             stationsIn: { await model.radioShelves.stations(in: $0) },
                             onTune: { model.tune($0) },
                             onSave: { model.save($0) },
                             onOpenGroup: { radioPath.append(.group($0.id)) },
                             onBack: { radioPath.back(from: .group(id)) })
        } else {
            // The group is gone from the rules: the page closes itself.
            Color.clear.onAppear { radioPath.back(from: .group(id)) }
        }
    }

    /// The tuner: the dial, the search and the full list of stations. See ``RadioPage``.
    private var tuner: some View {
        // It reads the player, so it is built in a view of its own. See ``OwnReads``.
        OwnReads { tunerPage }
            .toolbar(.hidden, for: .navigationBar)
    }

    private var tunerPage: some View {
        RadioPage(stations: model.stations, saved: model.savedStations,
                  countries: model.countries,
                  tuned: model.player.station?.uuid,
                  announced: model.player.announced,
                  standing: model.radioStanding,
                  onSearch: { asked, genre, country in
                      await model.searchStations(asked, genre: genre, country: country)
                  },
                  onTune: { model.tune($0) },
                  onSave: { model.save($0) },
                  onBack: { radioPath.back(from: .tuner) })
    }

    /// The feed tab. The first time it opens it shows what the groove is, and offers to set up a profile
    /// (``FeedIntro``), until either key on the introduction's last page is pressed.
    @ViewBuilder
    private var feedTab: some View {
        if !FirstRun.shared.feedIntroDone {
            FeedIntro(canSetUp: model.who != nil,
                      onSetUp: {
                          withAnimation(.easeOut(duration: 0.25)) { FirstRun.shared.finishFeedIntro() }
                          openSetup()
                      },
                      onDone: { withAnimation(.easeOut(duration: 0.25)) { FirstRun.shared.finishFeedIntro() } })
                .footRoom(chrome, .underTheChrome)
                // The reader's own page is made here too, for the setup the last page opens.
                .task(id: model.who?.userId) { makeOwnPage() }
        } else if let feed {
            FeedPage(items: feed.shown, answered: feed.answered, trouble: feed.trouble,
                     hasMore: feed.next != nil, isSample: feed.isSample,
                     readerId: model.who?.userId ?? "", unread: notices?.unread ?? 0,
                     pictureOf: { model.community.avatar(userId: $0, hasAvatar: $1) ?? sampleFaces[$0] },
                     coverFor: reviewCover, actions: feedActions(feed),
                     postBox: me.map { own in
                         AnyView(PostBox(draft: Binding(get: { own.draft }, set: { own.draft = $0 }),
                                         withSong: Binding(get: { own.withSong }, set: { own.withSong = $0 }),
                                         playing: feedPlaying, sending: own.sending,
                                         onSend: { sendFeedPost(own, feed, ask: true) }))
                     })
                .environment(\.openMention, openMention)
                .footRoom(chrome, .underTheChrome)
                .overlay {
                    if let report = feedReport {
                        feedReportSheet(report, feed)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: feedReport)
                // What the reader just did here, over the foot of the page and above the tab bar.
                .overlay { FeedNoteBar(notes: feedNotes) }
                .task { await feed.read() }
                .task { await notices?.readUnread() }
                // A post from the box that may offend: post it anyway, or go back and change it.
                .confirmationDialog(Loc.get("Feed_MayOffendTitle"), isPresented: $feedOffending, titleVisibility: .visible) {
                    Button(Loc.get("Feed_PostAnyway"), role: .destructive) {
                        if let me { sendFeedPost(me, feed, ask: false) }
                    }
                    Button(Loc.get("Feed_EditPost"), role: .cancel) {}
                } message: {
                    Text(Loc.get("Feed_MayOffendBody"))
                }
                // Every delete of the reader's own post asks first.
                .alert(Loc.get("Feed_DeleteTitle"), isPresented: Binding(get: { feedDeleting != nil },
                                                                         set: { if !$0 { feedDeleting = nil } }),
                       presenting: feedDeleting) { post in
                    Button(Loc.get("Feed_Delete"), role: .destructive) { deleteFromFeed(post, feed) }
                    Button(Loc.get("Common_Cancel"), role: .cancel) {}
                } message: { _ in
                    Text(Loc.get("Feed_DeleteBody"))
                }
                .sheet(isPresented: Binding(get: { feedReview != nil }, set: { if !$0 { feedReview = nil } })) {
                    feedReviewPage(feed)
                }
        } else {
            // Keyed on the account: the tab can be shown before the sign-in has finished,
            // and the pages are made for the account once it is known. A tab change makes them
            // before the slide (``slide(to:)``); this covers the app opening on this tab and an
            // account that is not known yet.
            Color.clear.task(id: model.who?.userId) { makeOwnPage() }
        }
    }

    /// The settings tab.
    private var settingsTab: some View {
        SettingsPage(name: model.who?.displayName ?? "",
                    email: model.who?.email ?? "",
                    quota: model.quota,
                    upload: model.uploads.map { SettingsUpload(centre: $0, withoutAsking: withoutAsking) },
                    push: model.who == nil ? nil : SettingsPush(
                        on: Binding(get: { model.push.showsOn },
                                    set: { on in
                                        if on { model.push.turnOn() } else { model.push.turnOff() }
                                    }),
                        denied: model.push.showsDenied,
                        onOpenSettings: {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }),
                    onWifi: Binding(get: { model.prefs.rateOnWifi },
                                    set: { model.prefs.rateOnWifi = $0
                                           model.settleTheRate() }),
                    onCellular: Binding(get: { model.prefs.rateOnCellular },
                                        set: { model.prefs.rateOnCellular = $0
                                               model.settleTheRate() }),
                    // The queue is pumped at once, so that tracks that are still to be
                    // downloaded are signed at the new rate now and not at the next wake.
                    onDownload: Binding(get: { model.prefs.rateForDownloads },
                                        set: { model.prefs.rateForDownloads = $0
                                               Task { await model.downloads.pump() } }),
                    levelling: Binding(get: { model.levelling },
                                       set: { model.levelling = $0 }),
                    levelsClassical: Binding(get: { model.levelsClassical },
                                             set: { model.levelsClassical = $0 }),
                    reach: model.reading,
                    cached: model.cachedBytes,
                    downloaded: downloadedCount,
                    onDownloads: { showingDownloads = true },
                    version: model.version,
                    onClearCache: { Task { await model.clearCache() } },
                    onSignOut: { Task { await model.signOut() } },
                    onDeleteAccount: { await model.deleteAccount(confirmEmail: model.who?.email ?? "") },
                    onSupport: { showingSupport = true },
                    onManageSubscription: { managingSubscription = true },
                    supporterNote: model.supporterNote,
                    crashReports: Binding(get: { model.diagnostics.sendsCrashReports },
                                          set: { model.diagnostics.sendsCrashReports = $0 }),
                    onFeedback: { openFeedback() },
                    sharesListening: Binding(get: { model.sharesListening },
                                             set: { on in Task { await model.setSharesListening(on) } }),
                    sharesPresence: Binding(get: { model.sharesPresence },
                                            set: { on in Task { await model.setSharesPresence(on) } }),
                    // Only a supporter has the glow, so only a supporter is offered the switch.
                    profileGlow: model.offersGlow
                        ? Binding<Bool>(get: { model.profileGlow },
                                        set: { on in Task { await model.setProfileGlow(on) } })
                        : nil,
                    backToTop: settingsTops)
            .task { await model.readCacheSize() }
            .task { await model.readSharing() }
            .footRoom(chrome, .underTheChrome)
            .sheet(isPresented: $showingSupport, onDismiss: { Task { await model.syncSupport() } }) {
                if let account = model.supporterAccount {
                    SupporterSheet(account: account, onPurchase: { await model.purchased($0) })
                }
            }
            .manageSubscriptionsSheet(isPresented: $managingSubscription)
            .sheet(isPresented: $showingDownloads) {
                DownloadsPage(
                    rows: downloadRows,
                    covers: covers,
                    onRemove: { model.downloads.remove($0) },
                    onClose: { showingDownloads = false },
                    total: model.downloads.bytes)
            }
    }

    /// How many albums, playlists and songs on their own are downloaded, and what they take, for
    /// the Downloads card.
    private var downloadedCount: (albums: Int, playlists: Int, songs: Int, bytes: Int64) {
        let list = model.downloads.list
        let playlists = list.filter { DownloadBook.isPlaylistKey($0.album.key) }.count
        let songs = list.filter { DownloadBook.isSongKey($0.album.key) }.count
        return (list.count - playlists - songs, playlists, songs, model.downloads.bytes)
    }

    /// The rows of the downloads page. A downloaded playlist is given its list, for its picture,
    /// when the list is among the playlists on the screen.
    private var downloadRows: [DownloadsPage.Row] {
        var lists: [String: PlaylistSet] = [:]
        for set in model.playlists where set.shelf.isOwn {
            lists[DownloadBook.playlistKey(set.id)] = set
        }
        return model.downloads.list.map {
            DownloadsPage.Row(album: $0.album, bytes: $0.bytes, standing: $0.standing,
                              list: lists[$0.album.key])
        }
    }

    /// The tabs other than home whose pages are on the screen: the one shown, and those still
    /// sliding away. In the tab bar's order.
    private var pagesOnScreen: [RPMTab] {
        RPMTab.allCases.filter { $0 != .home && ($0 == shownTab || leavingTabs.contains($0)) }
    }

    /// Shows `next`, sliding the pages the whole width in the order of the tab bar: to a tab on the
    /// right, the page shown leaves to the left and the new one comes in from the right; to a tab on
    /// the left, the reverse (``TabSlide``). The tab bar and the mini player do not move.
    ///
    /// The page left behind stays until the slide ends. Then home stays built, as always, and any
    /// other tab's page is taken away.
    private func slide(to next: RPMTab) {
        guard next != shownTab else { return }

        slides += 1
        let slide = slides

        Self.lastTab = next

        // The Feed tab's model is made on the tab's first visit. It is made here, before the slide,
        // so the Feed page is built in the slide's own change and comes in with it, as the other
        // pages do. Made from the tab's empty page (``feedTab``), it would arrive after the slide
        // had started, outside the slide's change, and appear at once.
        if next == .feed { makeOwnPage() }

        // All in one animated change, so the page coming in is inserted with its slide.
        withAnimation(.easeInOut(duration: TabSlide.duration)) {
            cameFrom = shownTab
            leavingTabs.insert(shownTab)
            shownTab = next
        } completion: {
            guard slides == slide else { return }
            leavingTabs = []
        }
    }

    /// A tap on the key of the tab that is already shown: the tab goes back to its first page. The
    /// stack of the tab is emptied, and the stack pops back to its first page as the back key does.
    ///
    /// On the library tab only the stack of the view shown is emptied. The other views keep theirs,
    /// as they do when the user switches views. The radio tab goes back from the tuner to its home.
    /// The Feed tab pushes no pages of its own: a person's page and a review rise over the whole
    /// app, tab bar included. The settings have no pages either, so the section shown goes back to
    /// its top.
    private func backToFirstPage(of which: RPMTab) {
        switch which {
        case .home: homePath = []
        case .library: backToFirstPageOfLibrary()
        case .radio: radioPath = []
        case .feed: break
        case .settings: settingsTops += 1
        }
    }

    /// Empties the stack of the library view shown. See ``backToFirstPage(of:)``.
    private func backToFirstPageOfLibrary() {
        switch mode {
        case .albums: opened = []
        case .artists: browsing = []
        case .genres: genrePath = []
        case .playlists: lists = []
        }
    }

    /// The long-press menu on a song. It is passed to pages that show songs among other content:
    /// home's quick selection and a genre's most played songs. The queue on the player uses it
    /// too, with each row's own play next. See `TrackMenu`.
    private var songMenu: TrackMenu {
        TrackMenu(isMarked: { model.isTrackMarked($0) },
                  isMine: { model.isTrackMine($0) },
                  upNext: .send { model.playNext($0) },
                  onMark: { track, on in Task { await model.mark(track, on) } },
                  onFile: { model.filing = $0 })
    }

    /// The home screen. See `shell`, which keeps it built under the other tabs.
    private var home: some View {
        // Home's own stack. What is opened here is pushed here, so it slides in over home and
        // back out to it, in the same way as a record opens on the library.
        NavigationStack(path: $homePath) {
            HomePage(screen: model.home, albums: model.albums, lists: model.playlists,
                     stations: model.homeStations,
                     covers: covers, backdrops: model.backdrops,
                     canSwitch: model.shelfRows.count > 1,
                     onSwitch: { model.pickingLibrary = true },
                     lender: model.lender,
                     onScreen: tab == .home && homePath.isEmpty,
                     onOpen: { homePath.append(.album($0.key)) },
                     onOpenList: { name in
                         // The same lookup that the screen used for the card's picture, so the
                         // list that opens is the list that was pressed. See `HomeLists`.
                         if let set = HomeLists.set(named: name, in: model.playlists) {
                             homePath.append(.list(.playlist(set.id)))
                         }
                     },
                     onPlay: { tracks, from, tapped in
                         Task { await model.play(tracks, from: from, tapped: tapped) }
                     },
                     onTune: { model.tune($0) },
                     songMenu: songMenu,
                     onReady: {
                         if !homeReady { LaunchClock.mark("home drawn") }
                         homeReady = true
                     })
                .toolbar(.hidden, for: .navigationBar)
                .footRoom(chrome, .insideAStack)
                .navigationDestination(for: HomeStep.self) { step in
                    homePage(step).restsWhileCovered().footRoom(chrome, .insideAStack)
                }
        }
    }

    /// One genre's page, on whichever stack opened it: the genres' own, or the records' search.
    @ViewBuilder
    private func genreScreen(_ name: String,
                             openAlbum: @escaping (CloudAlbum) -> Void,
                             openArtist: @escaping (ArtistWallItem) -> Void,
                             openList: @escaping (OpenList) -> Void,
                             openGenre: @escaping (String) -> Void,
                             back: @escaping () -> Void) -> some View {
        let byKey = readArtists.albums(model.albums)
        if let shelves = readGenres.shelves(of: name, in: model.albums, byKey: byKey,
                                            artists: readArtists.artists(model.albums)) {
            let records = shelves.albums.compactMap { byKey[$0] }
            let heard = HomeSongs.mostPlayed(records, played: model.played, count: 10)
            let songs = Dictionary(records.flatMap(\.tracks).map { ($0.rpmId, $0) },
                                   uniquingKeysWith: { first, _ in first })
            // The mood lists from the computer that are cut for this genre. Lists that are also
            // cut by a decade are excluded: a list is cut by a genre or by a decade, never both.
            let moods = model.playlists.filter {
                $0.origin == .generated && $0.cut?.genre == name && $0.cut?.decade == 0
            }
            GenrePage(genre: name, shelves: shelves, albums: byKey,
                      mostPlayed: heard.compactMap { songs[$0] }, moods: moods,
                      covers: covers,
                      onOpen: openAlbum,
                      onPlay: { tracks, from, tapped in
                          Task { await model.play(tracks, from: from, tapped: tapped) }
                      },
                      onArtist: openArtist,
                      onList: { openList(.playlist($0.id)) },
                      onGenre: openGenre,
                      onBack: back,
                      songMenu: songMenu)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            // The genre was removed while the page was open. There is nothing to draw.
            RPMInk.ground.ignoresSafeArea()
        }
    }

    /// A genre, or a record opened from one.
    @ViewBuilder
    private func genrePage(_ step: GenreStep) -> some View {
        switch step {
        case .genre(let name):
            genreScreen(name, openAlbum: { genrePath.append(.album($0.key)) },
                        openArtist: { genrePath.append(.artist($0.name)) },
                        openList: { genrePath.append(.list($0)) },
                        openGenre: { genrePath.append(.genre($0)) },
                        back: { genrePath.back(from: step) })

        case .artist(let name):
            artistPage(named: name, open: { genrePath.append(.album($0.key)) },
                       openArtist: { genrePath.append(.artist($0.name)) },
                       back: { genrePath.back(from: step) })

        case .list(let open):
            page(open, back: { genrePath.back(from: step) })
                .toolbar(.hidden, for: .navigationBar)

        case .album(let key):
            if let album = model.albums.first(where: { $0.key == key }) {
                page(album, back: { genrePath.back(from: step) },
                     open: { genrePath.append(.album($0.key)) },
                     openArtist: { genrePath.append(.artist($0.name)) })
            } else {
                // The record went while the page was open. Nothing to draw.
                RPMInk.ground.ignoresSafeArea()
            }
        }
    }

    /// A record or a list opened from the home screen, or an artist opened from a record.
    @ViewBuilder
    private func homePage(_ step: HomeStep) -> some View {
        switch step {
        case .album(let key):
            if let album = model.albums.first(where: { $0.key == key }) {
                page(album, back: { homePath.back(from: step) },
                     open: { homePath.append(.album($0.key)) },
                     openArtist: { homePath.append(.artist($0.name)) })
            } else {
                // The record went while the page was open. Nothing to draw.
                RPMInk.ground.ignoresSafeArea()
            }

        case .artist(let name):
            artistPage(named: name, open: { homePath.append(.album($0.key)) },
                       openArtist: { homePath.append(.artist($0.name)) },
                       back: { homePath.back(from: step) })

        case .list(let open):
            page(open, back: { homePath.back(from: step) })
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    @Environment(\.openURL) private var openUrl

    private func named(_ row: PlaylistRow) -> OpenList? {
        switch row.kind {
        case .favorites: return .favorites
        case .playlist(let set): return .playlist(set.id)
        // A folder is opened on the tab itself. It never opens a page.
        case .folder: return nil
        }
    }

    /// One list, drawn from the model and not from the data that the row held when it was
    /// tapped.
    @ViewBuilder
    private func page(_ open: OpenList, back: @escaping () -> Void) -> some View {
        switch open {
        case .queue:
            // It reads the player, so it is built in a view of its own. See ``OwnReads``.
            OwnReads { queuePage(back: back) }

        case .favorites:
            // The marked songs: a list that marking a song changes, so it has no menu. It is
            // shown as the computer's Favourite tracks list, with that list's frame and room, as
            // its row on the playlists tab is. The room is drawn instead of a cover, so no
            // picture is asked for.
            list(Loc.get("Playlists_FavoriteTracks"), model.favoriteTracks, missing: 0,
                 adding: nil, picture: nil,
                 showing: GeneratedLists.marked(model.favoriteTracks, among: model.playlists),
                 menu: .none, back: back)

        case .history:
            // The songs played lately: a list that playing changes, so it has no menu either. It
            // changes after every song that counted as played, so it is built in a view of its
            // own. See ``OwnReads``.
            OwnReads {
                list(Loc.get("Playlists_RecentlyPlayed"), model.playedLately, missing: 0,
                     adding: nil, picture: nil, showing: nil, menu: .none, back: back)
            }

        case .playlist(let id):
            if let set = model.playlists.first(where: { $0.id == id }) {
                // **Nothing can be added to a list that the computer generated, or to another
                // account's playlist.** A generated list's id does not exist in the store, and the
                // computer replaces the whole list at its next run, so a song added to it would be
                // lost. A borrowed playlist is written to its owner's account. Nil here greys Add
                // songs and Rearrange. See `PlaylistSet.isWritable`.
                list(set.name, set.tracks, missing: set.missing,
                     adding: set.isWritable ? set : nil,
                     picture: set.picture,
                     // The list itself, for the frame on the cover of a generated list. It is not
                     // the same as `adding`, which is nil for exactly the lists that have a frame.
                     showing: set,
                     menu: menu(for: set),
                     download: downloadKey(for: set),
                     back: back)
            } else {
                // The playlist was removed while the page was open. There is nothing to draw
                // and nothing to report.
                RPMInk.ground.ignoresSafeArea()
            }
        }
    }

    /// The running order's page. It reads the player: where the sitting began and which song
    /// plays. See ``page(_:back:)``, which builds it in a view of its own.
    private func queuePage(back: @escaping () -> Void) -> some View {
        PlaylistPage(title: Loc.get("AlbumMenu_PlaylistNowPlaying"), tracks: model.player.queue, missing: 0,
                     covers: covers, isQueue: true,
                     // The queue as this listening session has it. A record that was started
                     // at track ten has nine earlier tracks in the queue that were never
                     // played, and they are not shown or rearranged in this session.
                     look: .sitting(from: model.player.earliest,
                                    playing: model.player.index),
                     canReorder: true,
                     onPlay: { at, _ in Task { await model.jump(to: at) } },
                     onShuffle: { Task { await model.shuffleTheQueue() } },
                     onRemove: { model.removeFromQueue($0) },
                     onMove: { from, to in model.player.move(from: from, to: to) },
                     onBack: back,
                     // The queue is not a playlist: nothing in the menu applies to it.
                     menu: .none,
                     isTrackMarked: { model.isTrackMarked($0) },
                     isTrackMine: { model.isTrackMine($0) },
                     onMarkTrack: { track, on in Task { await model.mark(track, on) } },
                     onFile: { model.filing = $0 },
                     // This list is the play order itself. A row here is already in the
                     // queue, so there is nothing to send to play next. The row is moved
                     // with the grip.
                     upNext: .itIsTheQueue)
    }

    /// The download key of a playlist page, as the album page has one.
    ///
    /// Only for a list on the user's own shelf: a download is signed as one of this account's
    /// tracks. None for a list with nothing to download (no songs, or only starter tracks), unless
    /// it is downloaded already and can still be removed.
    private func downloadKey(for set: PlaylistSet) -> DownloadKey? {
        guard set.shelf.isOwn else { return nil }
        let key = DownloadBook.playlistKey(set.id)
        let standing = model.downloads.standing(of: key)
        guard standing != nil || !AlbumDownloads.entry(for: set).tracks.isEmpty else { return nil }
        return DownloadKey(standing: standing,
                           onDownload: { model.downloads.download(set) },
                           onRemove: { model.downloads.remove([key]) },
                           isPlaylist: true,
                           track: { model.downloads.track($0) },
                           alone: { model.downloads.isAlone($0) })
    }

    /// What the menu of a playlist page offers. See ``PlaylistMenu``.
    private func menu(for set: PlaylistSet) -> PlaylistMenu {
        if set.isWritable {
            return .own(onRename: { await model.renamePlaylist(set, to: $0) },
                        onDelete: {
                            // A deleted list's download goes with it. Its songs stay on the
                            // phone where an album or another playlist holds them.
                            let failed = await model.deletePlaylist(set)
                            if failed == nil {
                                model.downloads.remove([DownloadBook.playlistKey(set.id)])
                            }
                            return failed
                        })
        }

        if set.origin == .generated {
            // Another selection of the same list, only where the computer sent enough tracks to
            // make one. A stored playlist has no such selection, because it holds exactly the
            // tracks that the user added.
            return .generated(onNewList: model.hasAnotherList(set)
                ? { model.newGeneratedList(set) }
                : nil)
        }

        // Another account's playlist: every item would write to their account.
        return .none
    }

    /// A list whose order this phone does not control: a stored playlist, or the marked songs.
    /// Songs can still be added to a stored playlist, which is what `adding` is for.
    ///
    /// - Parameter download: the download key beside Play, or nil for a list that has none, such
    ///   as the marked songs. See ``downloadKey(for:)``.
    private func list(_ title: String, _ tracks: [CloudTrack], missing: Int,
                      adding: PlaylistSet?,
                      picture: ListPicture?,
                      showing: PlaylistSet?,
                      menu: PlaylistMenu,
                      download: DownloadKey? = nil,
                      back: @escaping () -> Void) -> some View {
        PlaylistPage(title: title, tracks: tracks, missing: missing,
                     covers: covers, isQueue: false, look: .whole,
                     // A write sends the whole order, so a playlist that holds songs this phone
                     // cannot see must not be rearranged here. A list that no user made must not
                     // be rearranged either. See `PlaylistSet.isWritable`, which checks both
                     // conditions: the list belongs to this account and a user made it.
                     canReorder: adding.map { $0.isWritable && $0.missing == 0 } ?? false,
                     adding: adding, albums: model.albums,
                     // `showing` is the list itself, so Play, Shuffle and a tapped song each count
                     // one play of it (`LibrarySession.countPlay`). The songs played lately have
                     // none and count nothing.
                     onPlay: { at, tapped in
                         Task { await model.play(tracks, from: at, tapped: tapped, list: showing) }
                     },
                     onShuffle: { Task { await model.shuffle(tracks, list: showing) } },
                     onRemove: { _ in },
                     onMove: { from, to in
                         guard let set = adding else { return }
                         Task { await model.reorderPlaylist(set, from: from, to: to) }
                     },
                     onBack: back,
                     menu: menu,
                     // A batch chosen from the albums, so tracks that are already in the list
                     // are left as they are. A user who chooses twelve tracks does not want a
                     // second copy of the three that are already there. A second copy is offered
                     // only in the picker for a single song, where the user can answer the
                     // question.
                     onAdd: { set, songs in
                         await model.addToPlaylist(set, tracks: songs, whenAlreadyThere: .leaveIt)
                     },
                     picture: picture,
                     showing: showing,
                     isTrackMarked: { model.isTrackMarked($0) },
                     isTrackMine: { model.isTrackMine($0) },
                     onMarkTrack: { track, on in Task { await model.mark(track, on) } },
                     onFile: { model.filing = $0 },
                     upNext: .send { model.playNext($0) },
                     download: download)
    }

    /// One step on the albums or the artists stack: a record or an artist. What either page opens
    /// is pushed onto `path`, the stack that the page is on.
    ///
    /// Both pages are drawn from the model and not from the data that was pushed, so a library
    /// that refreshes under an open page redraws it with the new rows.
    @ViewBuilder
    private func page(_ step: LibraryStep, on path: Binding<[LibraryStep]>) -> some View {
        switch step {
        case .artist(let name):
            artistPage(named: name, open: { path.wrappedValue.append(.album($0.key)) },
                       openArtist: { path.wrappedValue.append(.artist($0.name)) },
                       back: { path.wrappedValue.back(from: step) })

        case .album(let key):
            if let album = model.albums.first(where: { $0.key == key }) {
                page(album, back: { path.wrappedValue.back(from: step) },
                     open: { path.wrappedValue.append(.album($0.key)) },
                     openArtist: { path.wrappedValue.append(.artist($0.name)) })
            } else {
                // The record was removed while the page was open. There is nothing to draw and
                // nothing to report.
                RPMInk.ground.ignoresSafeArea()
            }

        case .genre(let name):
            genreScreen(name, openAlbum: { path.wrappedValue.append(.album($0.key)) },
                        openArtist: { path.wrappedValue.append(.artist($0.name)) },
                        openList: { path.wrappedValue.append(.list($0)) },
                        openGenre: { path.wrappedValue.append(.genre($0)) },
                        back: { path.wrappedValue.back(from: step) })

        case .list(let open):
            page(open, back: { path.wrappedValue.back(from: step) })
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    /// One artist's page, looked up by name each time it is drawn.
    @ViewBuilder
    private func artistPage(named name: String,
                            open: @escaping (CloudAlbum) -> Void,
                            openArtist: @escaping (ArtistWallItem) -> Void,
                            back: @escaping () -> Void) -> some View {
        if let who = readArtists.artists(model.albums).first(where: { $0.name == name }) {
            artistPage(who, open: open, openArtist: openArtist, back: back)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            // The artist's last record was removed while the page was open, so the artist no
            // longer exists. There is nothing to draw and nothing to report.
            RPMInk.ground.ignoresSafeArea()
        }
    }

    private func artistPage(_ artist: ArtistWallItem,
                            open: @escaping (CloudAlbum) -> Void,
                            openArtist: @escaping (ArtistWallItem) -> Void,
                            back: @escaping () -> Void) -> some View {
        // The artist's songs, so that the songs after the current one are the artist's other
        // work and not the rest of the record that the song is on.
        let songs = readArtists.shelves(of: artist, in: model.albums).songs.map(\.track)

        let byKey = readArtists.albums(model.albums)

        return ArtistPage(
            artist: artist,
            shelves: readArtists.shelves(of: artist, in: model.albums),
            covers: covers, articles: model.articles, worldPlays: model.worldPlays,
            backdrops: model.backdrops,
            albums: byKey,
            relatedFrom: RelatedArtists.Collection(
                artists: readArtists.artists(model.albums), genres: readGenres.genres(model.albums),
                albums: byKey, lists: model.playlists.map(\.tracks)),
            // The page supplies the play order: record by record for Play all, and the popular
            // songs for a popular song.
            onPlay: { tracks, at, tapped in Task { await model.play(tracks, from: at, tapped: tapped) } },
            onShuffle: { Task { await model.shuffle(songs) } },
            onOpen: open,
            onOpenArtist: openArtist,
            onBack: back,
            isTrackMarked: { model.isTrackMarked($0) },
            isTrackMine: { model.isTrackMine($0) },
            onMarkTrack: { track, on in Task { await model.mark(track, on) } },
            onFile: { model.filing = $0 },
            upNext: .send { model.playNext($0) },
            wall: artistWall(of: artist))
            // One page per artist. Go to artist in the player replaces the stack, and SwiftUI would
            // keep the open page and hand it the new artist. The page's photograph and colour are
            // its own state, and the ground would keep the first artist's under the new name.
            .id(artist.name)
            // Read when the page opens, as the album page's reviews are. See ``ArtistPosts``.
            .task(id: artist.name) {
                guard Self.hasWall(artist) else { return }
                let made = artistWalls[artist.name] ?? ArtistPosts(community: model.community,
                                                                   name: artist.name)
                artistWalls[artist.name] = made
                await made.read()
            }
            .overlay {
                if let reporting, reporting.artist == artist.name,
                   let wall = artistWalls[artist.name] {
                    ReportSheet(onSend: { reason, note in await wall.report(reporting.line, reason: reason, note: note) },
                                onClose: { self.reporting = nil })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: reporting)
    }

    /// Whether an artist has a wall. The compilations name nobody, and RPM refuses to make an
    /// entry for them.
    private static func hasWall(_ artist: ArtistWallItem) -> Bool {
        !ArtistCredit.isVariousArtists(artist.name)
    }

    /// The artist's wall as the page draws it, or nil for an artist with no wall.
    private func artistWall(of artist: ArtistWallItem) -> AnyView? {
        guard Self.hasWall(artist) else { return nil }

        guard let wall = artistWalls[artist.name] else {
            // Not made yet: the page's task makes it. The box is drawn already, so the page does
            // not grow under the reader when the wall arrives.
            return AnyView(ArtistWallSection(lines: [], answered: false, trouble: nil, sending: false,
                                             draft: .constant(""), onSend: {},
                                             onDelete: { _ in }, onReport: { _ in }))
        }

        let me = model.who?.userId
        return AnyView(
            ArtistWallSection(
                lines: wall.lines.map { WallFace(entry: $0, mine: me != nil && $0.userId == me) },
                answered: wall.answered, trouble: wall.trouble, sending: wall.sending,
                draft: Binding(get: { wall.draft }, set: { wall.draft = $0 }),
                onSend: { Task { await wall.post() } },
                onDelete: { line in Task { await wall.delete(line) } },
                onReport: { line in reporting = WallReport(artist: artist.name, line: line) },
                onAuthor: { openPerson($0) }))
    }

    /// - Parameters:
    ///   - open: what pressing a record in the page's Similar albums row does: push it onto
    ///     the same stack this page is on.
    ///   - openArtist: what pressing the artist line does: push that artist's page onto the
    ///     same stack.
    private func page(_ album: CloudAlbum, back: @escaping () -> Void,
                      open: @escaping (CloudAlbum) -> Void,
                      openArtist: @escaping (ArtistWallItem) -> Void) -> some View {
        albumPage(album, back: back, open: open, openArtist: openArtist)
            .toolbar(.hidden, for: .navigationBar)
            // One wall for each record. It is built when the page opens and not when the user
            // scrolls to it. It needs one request after the tracks, and a wall that appears only
            // when the user looks for it is not found.
            .task(id: album.key) {
                let made = ReviewWall(community: model.community, album: album)
                walls[album.key] = made
                await made.read()
            }
            .overlay {
                if writing == album.key, let wall = walls[album.key] {
                    WriteReviewSheet(
                        album: album.album, stars: wall.myStars,
                        words: wall.mine?.body ?? "",
                        onSave: { stars, words in await wall.write(stars: stars, body: words) },
                        onDelete: wall.mine == nil ? nil : { await wall.deleteMine() },
                        onClose: { writing = nil })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: writing)
            .overlay {
                if let reportingReview, reportingReview.album == album.key, let wall = walls[album.key] {
                    ReportSheet(onSend: { reason, note in await wall.report(reportingReview.review, reason: reason, note: note) },
                                onClose: { self.reportingReview = nil })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: reportingReview)
    }

    private func albumPage(_ album: CloudAlbum, back: @escaping () -> Void,
                           open: @escaping (CloudAlbum) -> Void,
                           openArtist: @escaping (ArtistWallItem) -> Void) -> some View {
        AlbumPage(album: album, covers: covers, articles: model.articles,
                  marked: model.isMarked(album),
                  // The shelf on the screen. On a borrowed shelf the result is its owner's.
                  classical: model.isClassical(album, on: model.viewing),
                  // Only for the user's own records. A download is signed as one of this
                  // account's tracks. A starter record is inside the app already.
                  download: model.viewing.isOwn && !StarterTracks.isStarter(album)
                      ? DownloadKey(standing: model.downloads.standing(of: album.key),
                                    onDownload: { model.downloads.download(album) },
                                    onRemove: { model.downloads.remove([album.key]) },
                                    track: { model.downloads.track($0) },
                                    alone: { model.downloads.isAlone($0) })
                      : nil,
                  canPlay: { model.canPlay($0) },
                  shelf: model.albums, onOpenAlbum: open,
                  artists: readArtists.artists(of: album, in: model.albums),
                  onArtist: openArtist,
                  readCredits: { await model.credits(of: $0) },
                  onPlay: { at, tapped in Task { await model.play(album, from: at, tapped: tapped) } },
                  onShuffle: { Task { await model.shuffle(album) } },
                  onMark: { on in Task { await model.mark(album, on) } },
                  onBack: back,
                  isTrackMarked: { model.isTrackMarked($0) },
                  isTrackMine: { model.isTrackMine($0) },
                  onMarkTrack: { track, on in Task { await model.mark(track, on) } },
                  onFile: { model.filing = $0 },
                  upNext: .send { model.playNext($0) },
                  wall: reviews(of: album),
                  rating: walls[album.key].map { (average: $0.average, count: $0.ratingCount) })
    }

    // ── profiles and the Feed tab ──

    /// Makes the reader's own page, their notifications and the Feed tab's model, once for each account.
    private func makeOwnPage() {
        guard let who = model.who else { return }
        let own = me ?? PersonPage(community: model.community, userId: who.userId, isOwn: true, sample: profileSample)
        if me == nil { me = own }
        if notices == nil { notices = Notices(community: model.community, sample: profileSample) }
        if feed == nil {
            let wearsMark = model.quota?.wearsMark == true
            feed = FeedBook(community: model.community, sample: profileSample) {
                // The reader's own page is read first, as on the Android app. Their sample posts then
                // carry their page's name and photo, and once it is read the badges this phone worked
                // out are sent from the root (``BadgesAsked``), so the Feed tab's dot is right without
                // opening the page.
                if own.profile == nil { await own.read() }
                guard let profile = own.profile else { return nil }
                return FeedBook.Me(name: profile.displayName, userId: profile.userId, hasAvatar: profile.hasAvatar,
                                   supporter: profile.supporter || wearsMark || own.isSample)
            }
        }
    }

    /// The song on this phone now, for the Feed tab's post box: what the reader's own page offers too.
    private var feedPlaying: RPMSong? {
        guard let track = model.player.current, let title = track.title, !title.isEmpty else { return nil }
        return RPMSong(artist: track.artist ?? "", title: title, album: track.album ?? "", albumId: nil)
    }

    /// Sends the Feed tab's post box. A post goes out and the feed is read again, so it stands at the top, and the bar
    /// at the foot says so; one the server finds may offend asks first (``feedOffending``); a failure is said in the
    /// bar.
    private func sendFeedPost(_ own: PersonPage, _ feed: FeedBook, ask: Bool) {
        Task {
            switch await own.post(song: feedPlaying, ask: ask) {
            case .posted:
                feedNotes.say(Loc.get("Feed_Posted"))
                await feed.read()
            case .mayOffend:
                feedOffending = true
            case .failed:
                feedNotes.say(own.editTrouble ?? Loc.get("Rpm_Profile_Offline"))
                own.editTrouble = nil
            case .nothing:
                break
            }
        }
    }

    private func feedActions(_ feed: FeedBook) -> FeedActions {
        var actions = FeedActions()
        actions.onMyProfile = {
            makeOwnPage()
            people = []
            // Every opening of the page starts on All posts.
            me?.tab = .all
            showingMe = true
        }
        actions.onOpenPerson = { openPerson($0) }
        actions.onOpenPost = { post in openPerson(post.ownerId, post: post) }
        actions.onVote = { post, value in Task { await feed.vote(post, value) } }
        actions.onReportPost = { feedReport = FeedReport(post: $0, aboutPerson: false) }
        actions.onReportUser = { feedReport = FeedReport(post: $0, aboutPerson: true) }
        // Kept on this phone; Undo shows the person as before.
        actions.onShowLess = { post in
            feed.showLess(post.ownerId, true)
            feedNotes.say(Loc.get("Feed_ShownLess", post.authorShown), undo: { feed.showLess(post.ownerId, false) })
        }
        actions.onBlock = { post in blockFromFeed(post, feed) }
        actions.onDeletePost = { feedDeleting = $0 }
        actions.onVoteReview = { shown, value in Task { await feed.voteReview(shown, value) } }
        actions.onReadReview = { feedReview = RPMFeedItem.review($0).id }
        actions.onMore = { Task { await feed.more() } }
        actions.onRefresh = { await feed.read() }
        return actions
    }

    /// Blocks the author of a post on the Feed tab: their posts and reviews leave at once, and the bar says so, with
    /// Undo, which takes the block back and reads the feed again.
    private func blockFromFeed(_ post: RPMPost, _ feed: FeedBook) {
        Task {
            if let trouble = await feed.block(post.ownerId) {
                feedNotes.say(trouble)
            } else {
                feedNotes.say(Loc.get("Feed_Blocked", post.authorShown),
                              undo: { Task { await feed.unblock(post.ownerId) } })
            }
        }
    }

    /// Deletes one of the reader's own posts from the Feed tab, once they said so, and says in the bar that it went,
    /// or why it did not.
    private func deleteFromFeed(_ post: RPMPost, _ feed: FeedBook) {
        Task {
            let trouble = await feed.delete(post)
            feedNotes.say(trouble ?? Loc.get("Feed_Deleted"))
        }
    }

    /// The report sheet for a post on the Feed tab, or for its author. Once the report is sent the sheet closes, and
    /// the bar at the foot says thanks for the post, or thanks by name for the person.
    private func feedReportSheet(_ report: FeedReport, _ feed: FeedBook) -> some View {
        let name = report.post.authorShown
        return ReportSheet(person: report.aboutPerson ? name : nil,
                           onSend: { reason, note in
                               await feed.report(report.post, aboutPerson: report.aboutPerson, reason: reason, note: note)
                           },
                           onClose: { feedReport = nil },
                           onSent: {
                               feedReport = nil
                               feedNotes.say(report.aboutPerson ? Loc.get("Feed_ReportedUser", name)
                                                                : Loc.get("Feed_ReportedPost"))
                           })
    }

    // ── the profile setup ──

    /// Opens the profile setup over the app, from the last page of the Feed tab's introduction.
    private func openSetup() {
        makeOwnPage()
        people = []
        showingMe = false
        settingUp = true
    }

    /// The profile setup for the reader's own page. When it has been gone through to the end, the feed is read again,
    /// so a first post stands at the top, and the bar at the foot of the Feed tab says the profile is set up.
    private func profileSetup(_ own: PersonPage) -> some View {
        @Bindable var bound = own

        return ProfileSetup(profile: own.profile, readTrouble: own.trouble, isSample: own.isSample,
                            photo: own.photo, banner: own.banner,
                            unlocked: Array(Set(own.profile?.badges ?? []).union(ownBadges)),
                            trouble: own.editTrouble, saving: own.saving, sending: own.sending,
                            draft: $bound.draft, withSong: $bound.withSong, playing: feedPlaying,
                            artistPhoto: { artist, album in
                                try? await model.cloud.artistPictures(artist: artist, album: album).backdrops.first
                            },
                            checkUsername: { await own.checkUsername($0) },
                            save: { edit in
                                if await own.save(edit, ownBadges: ownBadges) { return .saved(own.profile) }
                                return .failed(own.editTrouble)
                            },
                            post: { ask in await own.post(song: feedPlaying, ask: ask) },
                            sharesPresence: model.sharesPresence,
                            setSharesPresence: { on in await model.setSharesPresence(on) },
                            onClearTrouble: { own.editTrouble = nil },
                            onDone: { finished in finishSetup(own, finished) })
            .task { if own.profile == nil { await own.read() } }
    }

    /// Ends the profile setup. Gone through to the end, the feed is read again and the bar says the profile is set up.
    private func finishSetup(_ own: PersonPage, _ finished: Bool) {
        own.editTrouble = nil
        settingUp = false
        guard finished else { return }
        feedNotes.say(Loc.get("ProfileSetup_Done"))
        Task { await feed?.read() }
    }

    /// A review on the Feed tab read in full. It is looked up in the feed each time, so a vote on it shows at once.
    @ViewBuilder
    private func feedReviewPage(_ feed: FeedBook) -> some View {
        let found = feed.items.lazy.compactMap { item -> RPMFeedReview? in
            if case .review(let shown) = item, item.id == feedReview { return shown }
            return nil
        }.first
        if let shown = found {
            let review = shown.review
            let album = model.album(for: shown)
            ReviewPage(shown: shown, isOwn: review.userId == model.who?.userId,
                       author: (photo: model.community.avatar(userId: review.userId, hasAvatar: review.hasAvatar)
                                    ?? sampleFaces[review.userId],
                                onPerson: {
                                    feedReview = nil
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(400))
                                        openPerson(review.userId)
                                    }
                                }),
                       coverFor: reviewCover, ground: "",
                       onVote: { value in Task { await feed.voteReview(shown, value) } },
                       onOpenAlbum: album.map { found in { feedReview = nil; openAlbum(found) } },
                       onClose: { feedReview = nil })
        }
    }

    /// The badges the reader's own collection unlocks, worked out here and sent once their page is read; the server
    /// notifies the reader of each new one. None while someone else's collection is open, and none for the starter
    /// tracks shown in place of an empty collection, which are not the reader's (`StarterTracks`).
    private var ownBadges: [String] {
        guard model.viewing.isOwn, !model.albums.isEmpty, !StarterTracks.isStarterShelf(model.albums) else { return [] }
        let shelves = Dictionary(readGenres.genres(model.albums).map { ($0.name, $0.albums.count) }, uniquingKeysWith: +)
        return RPMProfileBadges.unlocked(albums: model.albums.count,
                                         tracks: model.albums.reduce(0) { $0 + $1.tracks.count },
                                         genreAlbums: shelves)
    }

    /// A reviewed record's cover: the reader's own copy's, else the one the cover search finds.
    private func reviewCover(_ shown: RPMFeedReview, _ edge: CGFloat) async -> Image? {
        if let album = model.album(for: shown) {
            return await covers.cover(for: album, edge: edge)?.image
        }
        let key = shown.albumArtist.lowercased() + "\u{1F}" + shown.albumTitle.lowercased()
        let address: URL?
        if let known = foundCovers[key] {
            address = known
        } else {
            do {
                let said = try await model.cloud.searchCover(artist: shown.albumArtist, album: shown.albumTitle)
                address = said.value
                // A cover a partial answer names is real. No cover in one is not "no cover": it is not kept, and
                // the re-ask's answer is kept when it is whole. Keeping it draws the card again.
                if said.value != nil || !said.partial {
                    foundCovers[key] = .some(said.value)
                } else if let later = said.later {
                    Task { @MainActor in
                        if let second = await later.value, !second.partial { foundCovers[key] = .some(second.value) }
                    }
                }
            } catch {
                // Not kept: asked again the next time the card is drawn.
                return nil
            }
        }
        guard let address else { return nil }
        return await RemotePictures.image(address)
    }

    /// Whether a page rises over the app: the reader's own, someone else's, or the profile setup.
    private var coverUp: Bool { settingUp || showingMe || !people.isEmpty }

    /// Whether a sheet is open over the app itself, not over the profile cover. The sheets of the upload sheet open
    /// over it, so they are covered by `showingUpload`. Add a new sheet of the app here too.
    private var sheetOverTheApp: Bool {
        feedback != nil || showingUpload || addingMusic != nil || supportingFromNudge || feedReview != nil
            || showingSupport || managingSubscription || showingDownloads || (recommendAsk != nil && !coverUp)
    }

    /// The recommend sheet: the picker over the reader's own collection and saved stations, or the compose step.
    private func recommendSheet(_ ask: RecommendAsk) -> some View {
        RecommendSheet(item: ask.item,
                       albums: model.viewing.isOwn ? model.albums : [],
                       stations: model.saved.stations,
                       playing: playingItem,
                       onSend: { item, note, check in await sendRecommendation(item, note: note, check: check) },
                       onClose: { recommendAsk = nil })
            .environment(\.albumCover, albumCover)
            // A sheet does not get what the root sets under it. The station rows draw a `StationFace`, which stops
            // the app without this.
            .environment(model.radioState)
    }

    /// The station or the song playing, for the picker's first row.
    private var playingItem: RPMRecommend? {
        if let station = model.player.station { return RPMRecommend.of(station) }
        return model.player.current.flatMap { RPMRecommend.of($0) }
    }

    /// Sends a recommendation as a post on the reader's page, and puts it at the top of the page's lists.
    private func sendRecommendation(_ item: RPMRecommend, note: String, check: Bool) async -> PostResult {
        do {
            let post = try await model.community.post(note, song: nil, recommend: item, check: check)
            me?.added(post)
            return .posted
        } catch {
            return RPMCommunityClient.isMayOffend(error) ? .mayOffend : .failed
        }
    }

    /// What a tap on a recommended or hearted row does: a song plays from the reader's own copy, or its record opens;
    /// a record opens; a station plays. Nil when the reader has neither the song nor its record.
    private var recommendedTap: RecommendedTap {
        { item in
            switch item {
            case .song(let song):
                if let found = model.ownCopy(of: song) {
                    return { Task { await model.play(found.album, from: found.at, tapped: .song) } }
                }
                guard let album = model.album(artist: song.artist, title: song.album) else { return nil }
                return { openFromPage(album) }
            case .album(let ref):
                guard let album = model.album(artist: ref.artist, title: ref.title) else { return nil }
                return { openFromPage(album) }
            case .station(let listened):
                guard let station = RadioStation(listened: listened) else { return nil }
                return { model.tune(station) }
            }
        }
    }

    /// Opens a record of the reader's from a page over the app: the pages go, and the record opens in the library.
    private func openFromPage(_ album: CloudAlbum) {
        showingMe = false
        people = []
        openAlbum(album)
    }

    /// The cover of a recommended or hearted record: the reader's own copy's, else one the cover search finds, one
    /// search at a time.
    private var albumCover: AlbumCoverSource {
        { artist, title, edge in
            if let album = model.album(artist: artist, title: title) {
                return await covers.cover(for: album, edge: edge)?.image
            }
            let key = artist.lowercased() + "\u{1F}" + title.lowercased()
            let address: URL? = await coverSearchLine.run {
                // Found by a search that ran while this one waited, or before.
                if let known = foundCovers[key] { return known }
                do {
                    let said = try await model.cloud.searchCover(artist: artist, album: title)
                    // Kept also when there is no cover: the search is not asked again. No cover in a partial
                    // answer is not "no cover": it is not kept, and the re-ask's answer is kept when it is whole.
                    if said.value != nil || !said.partial {
                        foundCovers[key] = .some(said.value)
                    } else if let later = said.later {
                        Task { @MainActor in
                            if let second = await later.value, !second.partial { foundCovers[key] = .some(second.value) }
                        }
                    }
                    return said.value
                } catch {
                    // Not kept: asked again the next time the row is drawn.
                    return nil
                }
            }
            guard let address else { return nil }
            return await RemotePictures.image(address)
        }
    }

    /// Finds the photo each sample person borrows: a picture of an artist, as the artist page finds one.
    private func findSampleFaces() async {
        guard sampleFaces.isEmpty, let shown = profileSample?() else { return }
        var found: [String: URL] = [:]
        for (userId, artist) in shown.faces {
            guard let pictures = try? await model.cloud.artistPictures(artist: artist, album: nil),
                  let picture = pictures.squares.first ?? pictures.backdrops.first else { continue }
            found[userId] = picture
        }
        sampleFaces = found
    }

    /// The sample page the reader's own profile shows while the server has no profile pages yet.
    /// Only in a test build (a debug build, or a TestFlight build, whose crash reports are full): a
    /// listener's build never shows made-up posts.
    private var profileSample: (() -> RPMProfileSample?)? {
        #if DEBUG
        let testBuild = true
        #else
        let testBuild = model.diagnostics.scope.isFull
        #endif
        return testBuild ? { RPMProfileSample.load() } : nil
    }

    /// A tapped @mention: the server says whose username it is, and that person's page opens over the app. A name that
    /// is nobody's opens nothing.
    private var openMention: (String) -> Void {
        { username in
            Task {
                guard let person = await model.community.person(username: username) else { return }
                openPerson(person.userId)
            }
        }
    }

    /// Opens what a notification is about (``RPMNotification/target(me:)``): the one path for a bell row and a tapped
    /// push.
    ///
    /// A reply, a vote or a mention opens its post, read by its ids, on whoever's page it is. What opens after the
    /// read, also when it fails, is decided by ``PostOpening``. A badge opens the reader's edit page, once their page
    /// is read (``PersonPage/pendingEdit``); the friend kinds open the person.
    ///
    /// It waits 400 ms first, because the sheet that asked (the bell) has to be gone before another page can open.
    /// **Only the latest call opens anything** (``noticeTicket``), so a slow answer cannot open a post over the one
    /// tapped after it.
    private func openNotice(_ target: NoticeTarget) {
        guard let reader = model.who?.userId else { return }
        noticeTicket += 1
        let ticket = noticeTicket
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard ticket == noticeTicket else { return }
            switch target {
            case .post(let ownerId, let postId, let otherwise):
                let read: Result<RPMPost?, Error>
                do {
                    read = .success(try await model.community.post(ownerId: ownerId, postId: postId))
                } catch {
                    read = .failure(error)
                }
                guard ticket == noticeTicket else { return }
                switch PostOpening(read: read, ownerId: ownerId, otherwise: otherwise, me: reader,
                                   loaded: heldOwnPost(postId)) {
                case .post(let post): openPerson(post.ownerId, post: post)
                case .person(let userId): openPerson(userId)
                case .nothing: break
                }
            case .editPage:
                openPerson(reader)
                me?.pendingEdit = true
            case .person(let userId):
                openPerson(userId)
            case .nothing:
                break
            }
        }
    }

    /// The reader's own post with this id, when the part of their page that has been read holds it.
    private func heldOwnPost(_ postId: String) -> RPMPost? {
        me?.feed.lazy.compactMap { item -> RPMPost? in
            if case .post(let post) = item, post.postId == postId { return post }
            return nil
        }.first
    }

    /// Opens a tapped push (``AppModel/tappedPush``) once an account is signed in, and only for the account it was
    /// sent to. A push for another account is dropped: rpm opens as usual.
    ///
    /// While a sheet is open over the app (``sheetOverTheApp``) the push waits, and it opens when the sheet is closed.
    /// The profile cover cannot be presented over a sheet, and closing the sheet for the person could lose what they
    /// were writing in it.
    private func openTappedPush() {
        guard let note = model.tappedPush, let reader = model.who?.userId, !sheetOverTheApp else { return }
        model.tappedPush = nil
        guard note.to == reader else { return }
        makeOwnPage()
        openNotice(note.notification.target(me: reader))
    }

    /// Opens a person's page over the app, and `post` on it with its replies when one is given. The reader's own name
    /// opens their own page.
    private func openPerson(_ userId: String, post: RPMPost? = nil) {
        guard !userId.isEmpty else { return }
        if userId == model.who?.userId {
            makeOwnPage()
            people = []
            // A page that is already open is not read again, so the post opens at once; otherwise once it is read.
            if let post {
                if showingMe { Task { await me?.open(post) } } else { me?.pendingPost = post }
            }
            if !showingMe { me?.tab = .all }
            showingMe = true
            return
        }
        let page = PersonPage(community: model.community, userId: userId, isOwn: false, sample: profileSample)
        page.pendingPost = post
        people.append(page)
    }

    /// Opens a record in the library tab, as Home's keys do.
    private func openAlbum(_ album: CloudAlbum) {
        tab = .library
        mode = .albums
        opened = [.album(album.key)]
    }

    /// The record's wall as the page draws it, or `nil` while its community entry is still being
    /// resolved.
    private func reviews(of album: CloudAlbum) -> AnyView? {
        guard let wall = walls[album.key] else { return nil }

        return AnyView(
            ReviewsWall(average: wall.average, ratingCount: wall.ratingCount,
                        myStars: wall.myStars,
                        reviews: wall.reviews.map {
                            ReviewFace(review: $0, mine: $0.userId == model.who?.userId)
                        },
                        sort: wall.sort, reading: wall.reading,
                        hasMore: wall.hasMore, trouble: wall.trouble,
                        onSort: { order in Task { await wall.sorted(by: order) } },
                        onRate: { stars in
                            Task { _ = await wall.write(stars: stars, body: wall.mine?.body ?? "") }
                        },
                        onWrite: { writing = album.key },
                        onVote: { review, value in Task { await wall.vote(review, value) } },
                        onAuthor: { review in openPerson(review.userId) },
                        onReport: { review in reportingReview = ReviewReport(album: album.key, review: review) },
                        onMore: { Task { await wall.more() } }))
    }

    private func waiting(_ what: String?) -> some View {
        VStack(spacing: 18) {
            RecordSpinner(diameter: 120)
            if let what {
                Text(what).font(RPMFont.display(13)).foregroundStyle(.secondary)
            }
            LaunchReadout()
        }
    }

    /// Built again with the view, which costs nothing: it is a struct that holds a few
    /// references. It is built here and not in the model because the screen scale comes from the
    /// environment, and a store that is used from a background task must be given the scale and
    /// cannot look it up.
    private var covers: CloudCovers {
        CloudCovers(store: model.artwork, lists: model.listPictures,
                    portraits: model.portraits,
                    shelves: model.shelves, scale: displayScale)
    }
}

/// What the counts on the reader's page depend on. A change in any of them sends the counts again
/// (`AppModel.reportCounts`, which sends only a changed size).
/// A recommend sheet asked for: with what to recommend, or nil for the picker.
private struct RecommendAsk: Identifiable {
    let id = UUID()
    let item: RPMRecommend?
}

/// Runs one piece of work at a time, in the order asked: the next starts when the last has ended.
@MainActor
final class OneAtATime {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ work: () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        }
        busy = true
        defer {
            // The turn goes to the next one waiting, which finds `busy` still set.
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        return await work()
    }
}

private struct CountsAsked: Hashable {
    let albums: Int
    let own: Bool
    let userId: String?
}

/// What sending the reader's badges depends on: the collection's size, whether it is the reader's
/// own, and the reader's page once it is read.
private struct BadgesAsked: Hashable {
    let albums: Int
    let own: Bool
    let reader: String?
}

/// What the supporter pop-up's decision depends on: whether the app shows, and whether nothing is over it. See
/// `RootView.considerNudge()`.
private struct NudgeAsked: Hashable {
    let showing: Bool
    let idle: Bool
}

/// A line on an artist's wall that is being reported, and whose wall it is on.
struct WallReport: Equatable {
    let artist: String
    let line: RPMWallEntry
}

/// A review on an album page that is being reported, and which album's page it is on.
struct ReviewReport: Equatable {
    let album: String
    let review: RPMReview
}

/// A post on the Feed tab that is being reported, or whose author is (`aboutPerson`), from the post's corner menu.
struct FeedReport: Equatable {
    let post: RPMPost
    let aboutPerson: Bool
}

/// The screenshot a Send feedback sheet opens with. A new value for every opening, so the sheet
/// is presented from it with `sheet(item:)`.
struct FeedbackShot: Identifiable {
    let id = UUID()
    let png: Data?
}

/// The width of the shell, which the tabs' pages slide across.
private struct ShellWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private extension RPMTab {
    /// The tab's place in the tab bar, counted from the left.
    var place: Int { RPMTab.allCases.firstIndex(of: self) ?? 0 }
}

/// What the Add music sheet opens with. It is made once, as the sheet opens, because marking the albums
/// the collection holds walks the whole collection.
private struct AddMusicAsk: Identifiable {
    let id = UUID()
    let held: HeldMusic?
}

/// The tracks that wait, as "Choose what to upload" opens the picker: those of the music library start
/// ticked, and the files are kept, because the picker does not list them.
private struct WaitingPick: Identifiable {
    let id = UUID()
    let held: HeldMusic?
    let library: Set<String>
    let files: [QueuedTrack]

    init(waiting: [QueuedTrack], held: HeldMusic?) {
        self.held = held
        library = Set(waiting.filter { QueuedTrack.libraryPersistentID(of: $0.id) != nil }.map(\.id))
        files = waiting.filter { QueuedTrack.libraryPersistentID(of: $0.id) == nil }
    }
}
