import Foundation
import os
import StoreKit
import SwiftUI
import RPMKit
import RPMLibrary
import RPMArt
import RPMDesign
import RPMAudio
import RPMRadio
import RPMCast
import RPMUI
import RPMSession
import RPMUpload

/// Everything the app is made of, built once.
///
/// The composition root. Each of these parts does one thing and none of them
/// knows how to find the others. This keeps `RPMKit`, `RPMLibrary` and `RPMArt`
/// testable without a phone: the wiring is here, in the one file that cannot be
/// tested without a phone.
@MainActor
@Observable
final class AppModel {
    static let accounts = URL(string: "https://accounts.rpmrpmrpm.com/")!
    static let api = URL(string: "https://api.rpmrpmrpm.com")!

    let auth: AuthClient
    let cloud: RPMCloudClient

    /// The App Store subscription and the accounts service. See ``SupporterStore``.
    let supporters: SupporterStore

    /// Listens for App Store transactions for the life of the app. Started once by ``start()``.
    private var supporterUpdates: Task<Void, Never>?

    /// The covers of the songs stations announce: for the mini player, the player and the lock
    /// screen.
    let songCovers: SongCovers

    /// The community: other people's names, reviews, walls, and the profile pages.
    let community: RPMCommunityClient

    /// Sends what is playing to the reader's profile. See ``ListeningShare``.
    let listening: ListeningShare

    /// Push notifications for the Feed: the Settings switch and the device token. See ``PushState``.
    let push: PushState

    /// A push the person tapped, kept until the root opens it (`RootView.openTappedPush()`).
    var tappedPush: RPMPushNote?

    /// The reader's notifications, made by the root with their own page. Here so that a push arriving while rpm is
    /// open can read whether the list is on screen.
    var notices: Notices?

    /// Sends the reader's hearts to their profile page while they share their favourites. See
    /// ``FavoritesPublisher``.
    let favoritesPublish: FavoritesPublisher

    /// Whether the reader's profile shows what they are playing. Read from their profile by
    /// ``readSharing()``; true until then, as the server's own default.
    private(set) var sharesListening = true

    /// Whether the dot beside the reader's name shows when they are online. Read from their profile by
    /// ``readSharing()``; off until then, as the server's own default: it is opt-in.
    private(set) var sharesPresence = false

    /// Whether the reader's photo sparkles on their page, when they are a supporter. Read by ``readSharing()``; on
    /// until then, as the server's own default.
    private(set) var profileGlow = true

    /// Whether the reader's own profile says they are a supporter, for the glow switch. Read by ``readSharing()``.
    private(set) var profileSupporter = false

    /// Tells the server the reader is here while the dot is on. See ``PresenceBeat``.
    let presence: PresenceBeat

    /// Send feedback and the crash reports: the scope, the outbox and the consent prompt.
    let diagnostics: Diagnostics

    /// What Wikipedia says about a record or an artist, for the text on the album and artist
    /// pages. It uses the same route as the desktop app: the API's papers, then Wikidata and
    /// Wikipedia in the phone's language.
    let articles: ArticleStore

    /// How many times all users have played each song on a record, for Popular tracks on the
    /// artist page. It asks the API's `metadata/plays`, the route that the desktop app's sweep uses.
    let worldPlays: WorldPlays
    let library: CloudLibrary
    let artwork: ArtworkStore

    /// The pictures of the playlists. The desktop app draws them and this head cannot.
    /// It is a separate store and not a part of `artwork`; see `PlaylistPictures`.
    let listPictures: PlaylistPictures

    /// Pictures of the artist, for the stage. It is a separate store, because it answers a different
    /// question from the sleeves and is the only part of the app that is looked up by
    /// name; see `BackdropStore`.
    let backdrops: BackdropStore

    /// The same photographs, at the size that the artists wall draws them. It is a second store
    /// and not a part of `backdrops`, because the two need different things from
    /// one catalogue; see `ArtistPortraits`.
    let portraits: ArtistPortraits

    let player: Player

    /// The equaliser: one curve for each set of speakers, the one in use heard by the player.
    let equalizer: EqualizerSettings

    /// The albums downloaded to this phone, and the transfers that bring more. The player reads
    /// its book before it signs anything, so a downloaded record plays with no network.
    let downloads: AlbumDownloads

    /// The lock screen, the control centre and the headset button. It is held for the lifetime of
    /// the app, because it consists of the command targets and the session observers.
    private let remote: RemoteControl

    /// Writes what is playing for the home screen widget. See ``WidgetFeed``.
    private let widgetFeed: WidgetFeed

    /// The account's library as the screens show it: the wall, home, the playlists, the shares,
    /// the marks and the quota. Shared with the TV; see `RPMSession`.
    let session: LibrarySession

    /// The words of what is playing.
    let words: LyricsLookup

    /// The station directory.
    let radio: StationSearch

    /// The lists the radio tab's home is built from: the local stations, the world's most played
    /// stations, the stations heard most and a genre's stations. See ``RadioShelves``.
    let radioShelves: RadioShelves

    /// What is playing, with both of its pictures, and the lock screen kept in step with it.
    let record: NowPlayingRecord

    /// Whose shelf each record is on. The library holds it and the artwork reads it,
    /// because a borrowed collection has its own covers.
    var shelves: TrackShelves { session.shelves }

    // ── what the screen is ──

    typealias Standing = AccountStanding

    var standing: AccountStanding { session.standing }

    /// The browser sheet. It is held for the lifetime of the app so that it can be closed when the
    /// poll finishes, and not when the person notices that the poll is done.
    private let browser = SocialSignIn()
    var albums: [CloudAlbum] { session.albums }

    var wallStanding: LibraryPage.Standing { session.wallStanding }

    private(set) var trouble: String?

    /// A message for the sign-in screen that is not an error: the account has been deleted.
    /// The next sign-in attempt clears it.
    private(set) var notice: String?

    /// Which records are classical, filed by shelf. See ``ClassicalMarks``.
    var classical: ClassicalMarks { session.classical }

    /// Who is signed in, for the screen that says so.
    var who: Session? { session.who }

    /// What the account holds. It is read after the wall is shown.
    var quota: CloudQuota? { session.quota }

    /// The upload from this phone to the signed-in account. Nil exactly while no account is signed
    /// in: ``startUploads(for:)`` makes it after sign-in, ``forgetTheAccount(_:)`` ends it.
    private(set) var uploads: UploadCentre?

    /// The account ``uploads`` belongs to.
    @ObservationIgnored private var uploadsAccount: String?

    /// The account whose own shelf is on the wall. Set before the wall is read, so the starter tracks
    /// are decided for the right account the first time the shelf is laid out (`StarterShelf`).
    /// Observed, because the check for new music runs again when it changes (``newMusicFacts``).
    private var shelfAccount: String? {
        didSet {
            guard shelfAccount != oldValue else { return }
            uploadsWithoutAsking = shelfAccount.map { UserDefaults.standard.bool(forKey: Self.withoutAskingKey($0)) } ?? false
            newMusic = []
        }
    }

    /// The music on this phone and the files picked, for the welcome's music step, Add music and the
    /// check for new music.
    let phoneMusic = PhoneMusic()

    /// New songs on the phone that rpm offers to upload: the card's tracks. Empty when there is no card.
    private(set) var newMusic: [RPMUpload.LibraryItem] = []

    /// "Upload new music without asking", per account, off until the person turns it on.
    var uploadsWithoutAsking = false {
        didSet {
            guard let shelfAccount, uploadsWithoutAsking != oldValue else { return }
            UserDefaults.standard.set(uploadsWithoutAsking, forKey: Self.withoutAskingKey(shelfAccount))
        }
    }

    private static func withoutAskingKey(_ account: String) -> String { "upload.withoutAsking." + account }

    /// How many times an account has been forgotten in this launch. ``show(ground:)`` reads it first
    /// and makes the centre only if no sign-out began while it ran: the account it read is then
    /// leaving.
    @ObservationIgnored private var forgotten = 0

    /// Whether the app is on the screen. It is kept here and not only passed on, so a centre made
    /// later is told the same thing as one that already exists.
    @ObservationIgnored private var onScreen = false

    /// The two rates, and which network the phone is on. They are held here because together
    /// they give one number, and the player uses that number.
    let prefs = Prefs()

    /// What this phone has played, and what the listener's other devices have played. It is held
    /// here because two parts use it: the player, which counts, and the home screen, which reads.
    let plays = PlayLog()

    /// The listens not yet sent to the store's listening log, which cuts the lists that read it.
    let listens = ListenLog()

    /// How often each list has been started, here and on the listener's other devices. Counted
    /// through ``LibrarySession/countPlay(of:)``; read by home's quick selection.
    let listPlays = ListPlays()

    /// What has been heard on the radio, on this phone and on the listener's other devices. It is
    /// held here for the same two users as the play log: the player, which counts, and the home
    /// screen.
    let radioListens = RadioListens(file: RadioListens.defaultFile)

    var homeStations: [String: RadioStation] { session.homeStations }

    /// The songs played lately, newest first. See ``LibrarySession/playedLately``.
    var playedLately: [CloudTrack] { session.playedLately }
    var home: HomeScreen? { session.home }
    var played: [String: PlayLog.Played] { session.played }

    /// The one place where the app asks how far it can reach. It is held here and not made where
    /// it is needed: the gate inside every client uses it, and two of these would give two
    /// different answers.
    let reach = NetworkReach(probe: ApplePages())

    /// The same reading, on the main actor, because a view cannot read a lock.
    ///
    /// **The state is `reach.now`; this is the copy that the screen draws.** Only
    /// ``watchTheLine()`` keeps the two the same. If this is set anywhere else, the banner and
    /// the gate disagree.
    private(set) var reading: Reach = .unknown

    /// How much space the kept sleeves use on the phone. It is read when the screen that
    /// offers to clear them is drawn, and not before, because it walks a directory.
    private(set) var cachedBytes: Int64 = 0

    /// The version of this build, for the About card.
    var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    /// What the account may choose between. It comes from the quota that the meter already
    /// fetches, because the phone has no supporter service to ask.
    var offer: AudioLadder.RateOffer {
        guard let quota else { return .unread }
        return .of(isSupporter: quota.supporter)
    }

    /// Tells the player what to ask for, based on the network the phone is on and what the
    /// account may have.
    ///
    /// It is called wherever either of those changes, and the player does not read it. The
    /// player signs an address on a background thread, and a preference read there would read
    /// main-actor state from another thread.
    func settleTheRate() {
        player.kilobits = prefs.kilobits(on: reading, offer: offer)
    }

    /// Whether records are levelled. The setting is changed only here, so
    /// what is stored and what the engine levels by cannot disagree. The engine reads it
    /// for every block, so a change reaches the record that is already playing.
    var levelling: NormalizeMode {
        get { prefs.levelling }
        set {
            prefs.levelling = newValue
            player.normalize.mode = newValue
        }
    }

    /// Whether records marked classical are levelled too. It is off by default, as on the
    /// desktop. As with ``levelling``, the setting is changed only here.
    var levelsClassical: Bool {
        get { prefs.levelsClassical }
        set {
            prefs.levelsClassical = newValue
            player.normalize.includeClassical = newValue
        }
    }

    // ── the line ──

    /// Starts watching the network, and keeps ``reading`` alongside it.
    ///
    /// **The stream is taken before the reading is read.** `changes` carries changes only.
    /// If the stream is registered first, a path change that arrives between the two lines is
    /// buffered and not lost. If the reading is read first and the stream is taken second, a
    /// change in that gap is lost.
    /// A key on the home screen widget. The play and pause key goes through the remote control, so
    /// the audio session is claimed again first, as for the lock screen's key.
    private func pressed(_ key: WidgetKey) async {
        switch key {
        case .previous: await player.previous()
        case .playPause: await remote.playOrPause()
        case .next: await player.next()
        }
    }

    private func watchTheLine() {
        let changes = reach.changes

        // `path` and not `now`: this is what the person is told and what the rate is
        // chosen from, and it must be the system's own answer. `now` belongs to the gate, and it
        // also includes what the last request found out. That is right for a
        // socket and wrong for a banner.
        reading = reach.path
        reach.begin()

        Task { [weak self] in
            for await settled in changes {
                guard let self else { return }

                let was = self.reading
                self.reading = settled

                // The network came back, or the phone joined Wi-Fi. What to ask the store for
                // changes with it, and the next track that is signed uses the new answer.
                self.settleTheRate()

                if !was.isOnline, settled.isOnline { await self.theLineCameBack() }
            }
        }
    }

    /// Asks again when the network comes back.
    ///
    /// **It repeats whatever is in trouble now.** It reads the current standing and does not
    /// use a note made when something failed. A flag set at the failure could be wrong by the
    /// time the network returns, because the person may have switched shelves, opened a
    /// playlist or signed out in between, and each of those needs a different set of reads.
    ///
    /// Nothing here removes what is on the screen. Each read leaves the standing unchanged
    /// until it has an answer, so a second failure is not visible.
    private func theLineCameBack() async {
        // First, so a record waiting for the network does not also wait for the reads below,
        // which can take seconds each on a weak network.
        player.theLineCameBack()

        if case .trouble = wallStanding { await refresh() }
        if case .trouble = playlistStanding { await rereadPlaylists() }

        // Never answered, which is different from answered with nothing. A quota that failed to
        // read limits the rate to the free level and greys out the user's own setting.
        if quota == nil { await readQuota(.nextLaunch) }

        // The user's own shelf is always a row, so an empty list means that the read failed.
        if shelfRows.isEmpty { await readShares() }

        // The session continues by itself when there is a network. It cannot sign the tracks
        // that were not asked for yet.
        await downloads.pump()
    }

    /// The system woke the app to pass on finished downloads.
    ///
    /// The screen may not have been built when the app wakes like this, so nothing here waits
    /// for it. The account is read from the keychain, and the session, which is made with this
    /// model, delivers what finished and asks for the next tracks.
    func wokenForDownloads() async {
        await auth.load()
        guard let account = await auth.current?.userId else { return }
        await downloads.begin(for: account)
    }

    /// The covers and the artists' photos kept on this phone.
    func readCacheSize() async {
        let covers = await artwork.bytesOnDisk()
        let photos = await portraits.bytesOnDisk()
        cachedBytes = covers + photos
    }

    func clearCache() async {
        await artwork.emptyTheDisk()
        await portraits.emptyTheDisk()
        cachedBytes = 0
    }

    init() {
        auth = AuthClient(base: Self.accounts, keychain: Keychain(), reach: reach)

        let transport = Transport(base: Self.api, tokens: auth, reach: reach)
        cloud = RPMCloudClient(transport: transport)
        supporters = SupporterStore(client: SupporterClient(
            transport: Transport(base: Self.accounts, tokens: auth, reach: reach)))
        songCovers = SongCovers(cloud: cloud)
        community = RPMCommunityClient(transport: transport)
        listening = ListeningShare(community: community)
        push = PushState(system: LivePushSystem(community: community, auth: auth))
        presence = PresenceBeat(community: community)
        favoritesPublish = FavoritesPublisher(community: community)
        diagnostics = Diagnostics(transport: transport)
        articles = ArticleStore(
            client: PapersClient(transport: transport, reach: reach),
            // The language the reader chose for the descriptions, or the phone's own. RootView
            // tells the store when the choice changes. See ``ArticleLanguages``.
            languages: ArticleLanguages.wikipedias(in: .standard, phone: Locale.preferredLanguages),
            directory: ArticleStore.inCaches())
        worldPlays = WorldPlays(client: cloud)

        library = CloudLibrary(source: cloud, marks: FavoriteMarks(), storeRoot: Self.storeRoot)
        // The starter records' covers and the Moonlight Sonata's disc ship with the app.
        artwork = ArtworkStore(source: cloud, shipped: { StarterFiles.picture($0, of: $1) })
        listPictures = PlaylistPictures(source: cloud)
        backdrops = BackdropStore(source: cloud)
        portraits = ArtistPortraits(source: cloud, disk: ArtistPortraits.diskInCaches())

        words = LyricsLookup(lrclib: LrcLibClient(reach: reach), cloud: cloud)
        radio = StationSearch(directory: RadioBrowserClient(reach: reach),
                              radioState: RadioState(record: RadioRepositoryClient(transport: transport)))
        // The same directory client as the tuner's, so both share its list of mirrors.
        radioShelves = RadioShelves(directory: radio.directory, listens: radioListens)

        // Made before the player, which asks its classical marks about every track it hands over.
        session = LibrarySession(auth: auth, cloud: cloud, community: community,
                                 library: library, plays: plays, listens: listens, radioListens: radioListens,
                                 listPlays: listPlays, playDevice: PlayDevice(store: .standard),
                                 additions: LibrarySession.nothingAdded)

        #if DEBUG
        // Shows the starter tracks over the person's music, as a new account sees them, to look at
        // those screens without signing out. Debug builds only, and only when the environment sets
        // it; see `start()`.
        session.forcesStarters = ProcessInfo.processInfo.environment["RPM_STARTER_PREVIEW"] != nil
        #endif

        // **The cover that the other room shows is not the one on this screen.** A
        // television gets a JPEG small enough to travel as a message. The store is asked for
        // it and the player does not read a file, because a record played from somebody
        // else's shelf has no file on this phone. See `RoomCover`.
        //
        // The closure is built from the two values it needs and not from `self`, which does not
        // exist yet here and would make a reference cycle through the player.
        let covers = artwork
        let whoseShelf = library.shelves

        // **The download setting, and the store decides the rest.** The store limits a free
        // account whatever is asked, as it does for a stream. Low Data Mode is not
        // applied: a download is a choice to spend the data, and the setting is
        // what the user chose to spend it on. `settles` stops a stored value that is not on
        // the ladder from being sent.
        //
        // A rate that the store has not made is not downloaded live: `make` asks the store to
        // make it, and `AlbumDownloads` downloads the stored object when it exists.
        let prefs = self.prefs
        let book = DownloadBook(root: DownloadBook.standard)
        let signer = cloud
        downloads = AlbumDownloads(
            book: book, reach: reach,
            sign: { rpmId, rate in
                let said = try await signer.stream(.own, rpmId: rpmId, rate: rate)
                return (said.url, said.kilobits, said.kind)
            },
            make: { rpmIds, kilobits in
                try await signer.makeRenditions(rpmIds, kilobits: kilobits)
            },
            rate: { AudioLadder.RateOffer.unread.settles(on: prefs.rateForDownloads) })

        let classical = session.classical

        // The starter tracks are read from the app's own files, as a download is read from the
        // phone: nothing is signed for them, and they play offline.
        player = Player(source: cloud, shelves: whoseShelf,
                        copies: StarterCopies(over: book), nearby: NothingNearby(), reach: reach,
                        levelling: prefs.levelling,
                        levelsClassical: prefs.levelsClassical,
                        classical: { classical.isClassical($0, on: whoseShelf.shelf(of: $0.rpmId)) },
                        cover: { await RoomCoverArt.jpeg(of: $0, from: covers, on: whoseShelf,
                                                         fitting: CastCover.limit) })
        remote = RemoteControl(player: player, reach: reach, songCovers: songCovers,
                               marksExplicit: true)
        widgetFeed = WidgetFeed()
        speakerChoice = Speakers(player: player)
        equalizer = EqualizerSettings(player: player)
        record = NowPlayingRecord(session: session, artwork: artwork, player: player,
                                  remote: remote, edge: 600)

        watchTheLine()

        // What this phone plays at each part of the day, which home's banner list is cut by.
        session.dayParts = DayPartPlays(file: DayPartPlays.defaultFile)

        // The equaliser follows the speakers even while no screen shows it, as the music plays on
        // without one.
        equalizer.start()

        // The rate is read off the quota, so a quota read settles it again. The upload hears every
        // answer too: one with room starts a run that stopped at a full store again.
        session.onQuotaRead = { [weak self] in
            self?.settleTheRate()
            self?.passQuotaToUpload()
        }

        // The three records that stand in for an own collection with no music (`StarterTracks`),
        // only while this phone has no upload for the account. With no account known they may stand
        // in, which shows nothing: the own shelf is not read then.
        session.starters = StarterShelf(albums: StarterTracks.albums, standIn: { [weak self] in
            guard let account = self?.shelfAccount else { return true }
            return !UploadStore.exists(account: account, in: URL.applicationSupportDirectory)
        })

        // AVFoundation does not tell the lock screen what this app's player is
        // doing: the lock screen shows what it was last given. So a pause that it was not told
        // about leaves a pause key over a stopped track and a clock that still runs.
        player.onPlaybackChanged = { [weak remote] in remote?.showPosition() }

        // The home screen widget shows what the lock screen shows, and its keys reach the player
        // here. The model is made on every launch, also when iOS starts the app in the background
        // for a widget key, so the keys work when the app is not open.
        remote.onCard = { [widgetFeed] title, artist, playing, artwork in
            widgetFeed.show(title: title, artist: artist, playing: playing, artwork: artwork)
        }
        WidgetKeys.handle = { [weak self] key in
            await self?.pressed(key)
        }

        // A play that counted. It is written down here and not by the counter, which stays
        // synchronous so that its readings cannot arrive out of order; see PlayCounter. The log
        // does not depend on the order, because a play is an increment and a stamp is a maximum.
        player.onPlayCounted = { [weak self] counted in
            guard let self else { return }
            Task {
                await self.plays.note(rpmId: counted.rpmId, at: counted.at)
                // The history at the top of the playlists tab, with this song first.
                await self.session.readPlayedLately()
            }
            // What is played at which time of day, for the banner's mood list.
            Task { @MainActor in self.session.noteDayPart(rpmId: counted.rpmId, at: counted.at) }
        }

        // Every listen worth writing down, plays and skips, for the store's listening log. The same
        // rule as the play log: the counter stays synchronous, and the log does not depend on order.
        player.onListened = { [weak self] heard in
            guard let self else { return }
            Task {
                await self.listens.note(rpmId: heard.rpmId, at: heard.at, heardSeconds: heard.heardSeconds,
                                        lengthSeconds: heard.lengthSeconds, counted: heard.counted,
                                        localHour: heard.localHour, localDayOfWeek: heard.localDayOfWeek)
            }
        }

        // Radio heard, in parts. The same rule applies: the counter stays synchronous, and the log
        // does not depend on the order, because the parts add up. See StationCounter.
        player.onStationHeard = { [weak self] heard in
            guard let self else { return }
            Task {
                await self.radioListens.note(heard.station, seconds: heard.seconds,
                                             newTune: heard.newTune, at: heard.at)
            }
        }

        player.onTrackChanged = { [weak self] track in
            guard let self else { return }
            Task { await self.record.show(track) }
            // A song the radio queued is playing: the radio queues the songs after it. A last song
            // starts one first, with Auto mixtape on.
            Task { @MainActor in
                self.carryOnAsAMixtape()
                self.songRadio?.topUp(self.player)
                self.listening.note(track)
            }
        }

        player.onStationChanged = { [weak self] station in
            guard let self else { return }

            record.show(station: station)
        }

        // **The volume keys follow the room, not the key that picked it.** If they were tied to
        // the cast call and the stop-casting call, they would stay on after every other way that
        // a cast can end (the room going away, stop, a failure). A hidden `MPVolumeView` stays on
        // with them, and it hides the system's own volume display. When nothing is cast, the
        // volume belongs to the phone and iOS shows its own bar for it.
        player.onCastChanged = { [weak self] room in
            guard let self else { return }

            // A cast has its own equaliser curve.
            equalizer.follow()

            guard room != nil else { keys.stop(); return }

            keys.start { [weak self] step in
                guard let self else { return }
                self.player.setRoomVolume(step: self.player.roomVolume + step)
            }
        }
    }

    /// Logs how old the running binary is, once, at launch.
    ///
    /// **This shows whether the running build contains the latest change.** Xcode
    /// compiles the file on disk, but its editor buffer can overwrite that file: a buffer
    /// with an unsaved keystroke in it is written over an edit made underneath it, and
    /// the compiler then compiles the old version. Xcode can also link a local
    /// package that it compiled before the sources changed. Neither case shows any warning,
    /// and both look like a fix that did not work.
    ///
    /// The date of the executable settles it in one log line. A build from four minutes ago
    /// is the one just made. A build from an hour ago is not, whatever the editor shows.
    private func sayWhichBuildThisIs() {
        let log = Logger(subsystem: "com.rpm.player", category: "launch")

        guard let path = Bundle.main.executablePath,
              let made = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate]
                       as? Date
        else { return }

        let ago = Date().timeIntervalSince(made)
        let clock = Date.FormatStyle(date: .omitted, time: .standard)

        let minutes = Int(ago / 60)
        log.notice("built \(made.formatted(clock), privacy: .public), \(minutes, privacy: .public) minutes ago, version \(self.version, privacy: .public)")
    }

    /// Where the catalogue is kept between launches. It is in application support and not in
    /// the caches: the system may remove the caches, and then the library would be fetched
    /// again on the next launch for no reason.
    private static var storeRoot: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
    }

    // ── supporting rpm ──

    /// The signed-in account's id, for the App Store purchase. Nil when signed out.
    var supporterAccount: UUID? { who.flatMap { UUID(uuidString: $0.userId) } }

    /// A line for the supporter card after a sync: the subscription on this Apple Account belongs to
    /// another rpm account. Nil when there is nothing to say.
    private(set) var supporterNote: String?

    /// Sends the App Store subscription this phone holds to the accounts service: after sign-in, on
    /// return to the foreground, and when the subscription sheet closes (which covers Restore).
    func syncSupport() async {
        guard who != nil else { return }
        let said = await supporters.sync { [weak self] answer in await self?.supportConfirmed(answer, bought: false) }
        supporterNote = SupporterStore.noteKey(for: said).map { Loc.get($0) }
    }

    /// Sends a purchase made in the subscription sheet, and says how the service answered.
    func purchased(_ result: VerificationResult<StoreKit.Transaction>) async -> SupporterPost? {
        let said = await supporters.send(result)
        if case .confirmed(let answer)? = said { await supportConfirmed(answer, bought: true) }
        return said
    }

    /// The accounts service took a purchase. The cloud API keeps the account's standing per access
    /// token for a minute, so a new token is asked for first and the quota is then read fresh. After a
    /// sync that is skipped when the quota already says the same, so the sync on every launch costs
    /// nothing; after a purchase in the sheet it is never skipped. The gold ground follows at the next
    /// launch (``GroundRule/nextLaunch``).
    /// - Parameter bought: the purchase was made in the sheet just now.
    private func supportConfirmed(_ answer: SupporterAnswer, bought: Bool) async {
        if !bought, let quota, quota.wearsMark == (answer.grSupporter && !answer.grTester),
           quota.store == answer.grSupporterStore { return }
        await auth.refreshNow()
        await readQuota(.nextLaunch)
    }

    // ── the way in ──

    func start() async {
        sayWhichBuildThisIs()
        await auth.load()
        followSessionsEndedByServer()

        // From launch, signed in or not: StoreKit delivers renewals, refunds and Ask to Buy
        // approvals here, and a transaction that cannot be sent yet stays unfinished.
        if supporterUpdates == nil {
            supporterUpdates = await supporters.listen { [weak self] answer in await self?.supportConfirmed(answer, bought: false) }
        }

        #if DEBUG
        // A way to open the app already signed in, so that a script can look at screens.
        // The simulator takes no synthetic taps, so otherwise a person is needed to get
        // past this gate.
        //
        // This is for debug builds only, and only when the environment sets it. A release
        // build does not read these variables, and no credential is stored here.
        if await !auth.isSignedIn,
           let email = ProcessInfo.processInfo.environment["RPM_SIGN_IN_EMAIL"],
           let password = ProcessInfo.processInfo.environment["RPM_SIGN_IN_PASSWORD"] {
            try? await auth.signIn(email: email, password: password)
        }
        #endif

        // Whether this phone is new to rpm, decided once: somebody already signed in when this build
        // first runs had the app before the welcome and the hints existed. See `FirstRun`.
        FirstRun.shared.settle(signedIn: await auth.isSignedIn)

        // Signed in or not: signed out, a token sent for the last account is removed.
        push.sessionWasRead()

        guard await auth.isSignedIn else { session.showSignedOut(); return }

        // What has been played, from the disk and then from the account. This happens before the
        // wall and not after it. The home screen's rows depend on listening, and a screen drawn
        // before the counts arrive would say that this listener has played nothing.
        await plays.load()
        await listens.load()
        await listPlays.load()
        Task { await self.syncPlays() }

        // Which stations are hidden and whether a logo changed. The first request skips the URL
        // cache, so a restart shows a change made in the admin. See RadioState.
        Task { await self.radio.radioState.refresh() }

        await show(ground: .nextLaunch)
    }

    /// Works out the home screen from the shelf and the play counts. See ``LibrarySession``.
    func settleHome() async { await session.settleHome() }

    /// One pass over the play counts and the saved stations, in both directions. It runs at launch
    /// and again when the app returns to the foreground.
    func syncPlays() async {
        await session.syncPlays()
        await syncSavedStations()
    }

    /// One pass over the saved stations, so that a heart pressed here reaches the other devices
    /// and the hearts from those devices reach this one. See ``FavoritesSync``.
    func syncSavedStations() async {
        guard let userId = who?.userId else { return }
        await FavoritesSync.run(favorites: saved, client: cloud, userId: userId)
    }

    /// A message for the person, shown where the sign-in errors are shown.
    func report(_ what: String) { trouble = what }

    /// A message for the sign-in screen that is not an error, such as a password that was just reset.
    /// It replaces any error shown there.
    func tell(_ what: String) {
        trouble = nil
        notice = what
    }

    /// How a password sign-in ended, for the screen that asked.
    enum PasswordSignIn {
        case signedIn

        /// The reason is in ``trouble``.
        case failed

        /// The account exists and was never confirmed. Nothing is put in ``trouble``: the mail carries
        /// only a code, so the screen opens the code step (``SignUpCard/Start/code(email:password:)``).
        case notConfirmed
    }

    @discardableResult
    func signIn(email: String, password: String) async -> PasswordSignIn {
        trouble = nil
        notice = nil
        do {
            try await auth.signIn(email: email, password: password)
            await show(ground: .adoptNow)
            return .signedIn
        } catch RPMError.refused(_, .notConfirmed?) {
            return .notConfirmed
        } catch let error as RPMError {
            trouble = error.userMessage(refused: Loc.get("Rpm_SignIn_Failed"))
            return .failed
        } catch {
            trouble = Loc.get("Rpm_SignIn_Failed")
            return .failed
        }
    }

    /// Signs in with Apple or Google.
    ///
    /// The accounts service returns a URL and a one-time session id, the browser sheet takes the
    /// person through the provider, and the website sends the sheet back to `rpm://auth` with a
    /// one-time code. The app collects the tokens with that code and its poll secret, so a sign-in
    /// finished in someone else's browser never reaches this app.
    func signIn(with provider: String) async {
        trouble = nil
        notice = nil

        do {
            let started = try await auth.startSocialSignIn(provider: provider, returnTo: .app)
            let back = try await browser.authenticate(started.url)
            browser.dismiss()

            let query = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard query.first(where: { $0.name == "sessionId" })?.value == started.sessionId,
                  let code = query.first(where: { $0.name == "code" })?.value, !code.isEmpty
            else { throw RPMError.signInIncomplete }

            try await auth.finishSocialSignIn(sessionId: started.sessionId, code: code)
            await show(ground: .adoptNow)
        } catch is CancellationError {
            // The person closed the browser. This is not a failure and needs no message.
        } catch let error as RPMError {
            trouble = error.userMessage(refused: Loc.get("Login_Unable"))
        } catch {
            trouble = Loc.get("Login_Unable")
        }
    }

    /// Deletes the account: the accounts service deletes it and the cloud erases the library within
    /// two hours. On success this phone signs out as the Sign out key does, and the sign-in screen
    /// says what happened. It returns nil when done, and a sentence for the panel when not.
    func deleteAccount(confirmEmail: String) async -> String? {
        switch await auth.deleteAccount(confirmEmail: confirmEmail) {
        case .deleted:
            await signOut()
            notice = Loc.get("Account_DeletedBody")
            return nil
        case .emailRefused:
            return Loc.get("Account_DeleteEmailRefused")
        case .failed:
            return Loc.get("Account_DeleteFailed")
        }
    }

    // ── the profile page ──

    /// Sends the size of the collection for the counts on the reader's page, when it changed
    /// since the last send. A borrowed collection is someone else's and is not sent, and the
    /// starter tracks shown in place of an empty one are not the reader's (`StarterTracks`).
    func reportCounts() async {
        guard who != nil, viewing.isOwn, !StarterTracks.isStarterShelf(self.albums) else { return }
        let albums = self.albums.count
        guard albums > 0 else { return }
        let tracks = self.albums.reduce(0) { $0 + $1.tracks.count }
        let said = "\(albums)/\(tracks)"
        let key = "profile.countsSent." + (who?.userId ?? "")
        guard UserDefaults.standard.string(forKey: key) != said else { return }
        do {
            try await community.setCounts(albums: albums, tracks: tracks)
            UserDefaults.standard.set(said, forKey: key)
        } catch {
            // Sent again the next time the collection is read.
        }
    }

    /// Reads the profile's switches: what is playing, the online dot and the glow. The heartbeat follows the dot.
    func readSharing() async {
        guard who != nil, let mine = try? await community.profile() else { return }
        sharesListening = mine.sharesListening
        sharesPresence = mine.sharesPresence
        profileGlow = mine.glow
        profileSupporter = mine.supporter
        presence.set(on: sharesPresence)
    }

    /// Whether the settings offer the glow switch: to a supporter, as the sparkles on the own page are decided.
    var offersGlow: Bool { profileSupporter || quota?.wearsMark == true }

    /// Turns the online dot on or off. On, the heartbeat starts once the server has the switch (it marks the reader
    /// online itself); off, it stops at once, as the server forgets when the reader was seen.
    func setSharesPresence(_ on: Bool) async {
        let before = sharesPresence
        sharesPresence = on
        if !on { presence.set(on: false) }
        do {
            try await community.setSharesPresence(on)
            presence.set(on: on)
        } catch {
            sharesPresence = before
            presence.set(on: before)
        }
    }

    func setProfileGlow(_ on: Bool) async {
        let before = profileGlow
        profileGlow = on
        do {
            try await community.setGlow(on)
        } catch {
            profileGlow = before
        }
    }

    func setSharesListening(_ on: Bool) async {
        let before = sharesListening
        sharesListening = on
        do {
            try await community.setSharesListening(on)
        } catch {
            sharesListening = before
        }
    }

    /// Whether ``followSessionsEndedByServer()`` has started. The stream has one reader.
    private var followingEndings = false

    /// Reads `AuthClient.endedByServer` for the app's life. The server can end the session at
    /// any refresh, during launch too; an ending that comes before this starts waits in the stream.
    private func followSessionsEndedByServer() {
        guard !followingEndings else { return }
        followingEndings = true
        let endings = auth.endedByServer
        Task { [weak self] in
            for await _ in endings {
                guard let self else { return }
                await self.sessionEndedByServer()
            }
        }
    }

    /// The Sign out key, and the end of deleting the account.
    func signOut() async {
        await forgetTheAccount(.remove)
    }

    /// The server ended the session: the refresh token expired or was revoked. The phone forgets
    /// the account as a sign-out does and shows the sign-in screen, which says why.
    private func sessionEndedByServer() async {
        // Checked against the session as it is now, so a sign-in that finished in the meantime
        // is kept.
        guard await !auth.isSignedIn else { return }
        await forgetTheAccount(.keepForTheAccount)
        notice = Loc.get("Rpm_Error_SessionExpired")
    }

    /// What forgetting the account does with the albums downloaded to this phone.
    private enum DownloadsWhenForgotten {
        /// The person signed out. The files are this account's music, and the next person who
        /// signs in on this phone must not find them.
        case remove

        /// The server ended the session, and the person most likely signs in again. The files
        /// stay, claimed by the account. If a different account signs in next, they are removed
        /// then (see `AlbumDownloads.begin(for:)`).
        case keepForTheAccount
    }

    private func forgetTheAccount(_ downloadsWhen: DownloadsWhenForgotten) async {
        forgotten += 1

        // **The upload ends first, before the sign-out.** `end()` cancels the transfer in progress
        // and returns when the engine has stopped. A transfer goes to a signed address and needs no
        // token, so the sign-out alone does not stop it, and the engine would go on working for an
        // account that has left this phone. Do not move this below `auth.signOut()`.
        let ending = uploads
        uploads = nil
        uploadsAccount = nil
        shelfAccount = nil
        newMusic = []
        await ending?.end()

        // The dot goes grey at once on a sign-out, while the token still works. A session the server ended has no
        // token left: the heartbeat only stops, and the dot greys after five minutes.
        switch downloadsWhen {
        case .remove: await presence.signedOut()
        case .keepForTheAccount: presence.set(on: false)
        }
        sharesPresence = false
        profileGlow = true
        profileSupporter = false

        player.forget()
        record.forget()

        switch downloadsWhen {
        case .remove: downloads.forgetEverything()
        case .keepForTheAccount: break
        }

        // When the server ended the session, the client has signed out already and this does
        // nothing.
        await auth.signOut()

        // The switch is per account. The token is removed without a sign-in, so this works after the server ended
        // the session too.
        push.turnOff()
        await artwork.forget()
        await listPictures.forget()
        await backdrops.forget()
        await portraits.forget()
        worldPlays.forget()
        sharedStations.forget()
        cachedBytes = 0
        pickingLibrary = false

        // This is last, because it shows the sign-in screen and removes the supporter ground.
        await session.forget()
    }

    // ── uploads from this phone ──

    /// Makes the upload centre of the signed-in account, which carries on with a queue left by an
    /// earlier launch. A centre that already exists for this account is kept.
    private func startUploads(for account: String) {
        guard uploadsAccount != account else { return }
        // A centre of another account ends, so two engines never share a queue file later.
        if let other = uploads {
            uploads = nil
            Task { await other.end() }
        }
        // Each client sends only under its own account. See ``AccountTokens``.
        let client = RPMCloudClient(transport: Transport(
            base: Self.api, tokens: AccountTokens(auth: auth, userId: account), reach: reach))
        // The own shelf is read again as tracks land, so a record shows once its first track is in
        // rpm cloud. A borrowed shelf on the wall is left alone.
        let centre = UploadCentre(account: account, cloud: client, network: reach,
                                  folder: URL.applicationSupportDirectory,
                                  playlistLabel: Loc.get("Upload_PlaylistLabel"),
                                  refreshWall: { [weak self] in
                                      guard let self, self.session.viewing.isOwn else { return }
                                      await self.session.refresh()
                                  })
        uploads = centre
        uploadsAccount = account
        if onScreen { centre.sceneBecameActive() }
        passQuotaToUpload()
        Task { await self.phoneMusic.read() }
    }

    /// Passes the account's quota to the upload, when both are known.
    private func passQuotaToUpload() {
        guard let quota = session.quota, let uploads else { return }
        Task { await uploads.quotaChanged(quota) }
    }

    // ── uploads from the phone ──

    /// Starts an upload: the only way the screens start one. The starter tracks leave the wall at once,
    /// because they stand in only while no upload from this phone exists (`StarterShelf`).
    func upload(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        guard let uploads, !tracks.isEmpty else { return }
        await uploads.upload(tracks, playlists: playlists)
        await session.additionsChanged()
    }

    /// "Choose what to upload" from a full store: the tracks picked become the ones that wait.
    func choose(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) async {
        guard let uploads else { return }
        await uploads.choose(tracks, playlists: playlists)
    }

    /// The own collection's albums and playlists, to mark what the picker's albums, songs and playlists
    /// have in it already. Nil while another shelf is on the wall or the own wall is not read: nothing is
    /// marked then.
    var heldMusic: HeldMusic? {
        guard viewing.isOwn, session.wallStanding == .showing else { return nil }
        return HeldMusic(albums, playlists: playlists.map(\.name), label: Loc.get("Upload_PlaylistLabel"))
    }

    /// The library songs a screen showed when the person pressed Upload or Skip. They are not offered
    /// as new music later, picked or not.
    func noteSeen(_ items: [RPMUpload.LibraryItem]) {
        guard let shelfAccount else { return }
        NewMusic(folder: URL.applicationSupportDirectory, account: shelfAccount).noteSeen(items)
        let seen = Set(items.map(\.persistentID))
        newMusic.removeAll { seen.contains($0.persistentID) }
    }

    /// Upload on the new-music card.
    func uploadNewMusic() async {
        let items = newMusic
        guard !items.isEmpty else { return }
        // Noted before the first suspension, so a check that runs meanwhile does not offer them again.
        noteSeen(items)
        await upload(await phoneMusic.queued(items), playlists: [])
    }

    /// Not now on the new-music card: these songs are not offered again. Songs that arrive later are.
    func notNow() {
        noteSeen(newMusic)
    }

    /// What ``checkNewMusic()`` reads. The root runs the check whenever this changes, so the card does not
    /// depend on whether the phone's library or the own collection is read first, or on when the welcome
    /// ends. See ``NewMusicCard/Facts``.
    var newMusicFacts: NewMusicCard.Facts {
        NewMusicCard.Facts(account: shelfAccount, mayRead: phoneMusic.access == .granted,
                           listing: phoneMusic.listing,
                           listingRead: session.standing == .showing && session.viewing.isOwn
                               && session.wallStanding == .showing,
                           welcomeOpen: !FirstRun.shared.welcomed,
                           ownTracks: session.viewing.isOwn ? session.albums.reduce(0) { $0 + $1.tracks.count } : 0)
    }

    /// Looks for songs on the phone that rpm has not asked about and the account does not hold. Only
    /// while the own collection is on the wall and read, because the songs it holds come from it; and
    /// not while the welcome is open, which asks itself (``NewMusicCard/offer(fresh:listingRead:welcomeOpen:uploadsWithoutAsking:)``).
    /// The root calls it whenever ``newMusicFacts`` changes.
    func checkNewMusic() {
        guard let shelfAccount, uploads != nil, phoneMusic.access == .granted, let items = phoneMusic.items else {
            newMusic = []
            return
        }
        let listingRead = session.standing == .showing && session.viewing.isOwn && session.wallStanding == .showing
        let own = session.albums.flatMap(\.tracks).filter { !StarterTracks.isStarter($0.rpmId) }
        let fresh = listingRead
            ? NewMusic(folder: URL.applicationSupportDirectory, account: shelfAccount)
                .fresh(in: items, holdings: Holdings(tracks: own),
                       held: HeldMusic(session.albums, playlists: session.playlists.map(\.name),
                                       label: Loc.get("Upload_PlaylistLabel")))
            : []
        switch NewMusicCard.offer(fresh: fresh.count, listingRead: listingRead,
                                  welcomeOpen: !FirstRun.shared.welcomed,
                                  uploadsWithoutAsking: uploadsWithoutAsking) {
        case .none:
            newMusic = []
        case .card:
            newMusic = fresh
        case .uploadNow:
            // Noted at once, so the next check does not upload them a second time.
            newMusic = []
            noteSeen(fresh)
            Task { await self.upload(await self.phoneMusic.queued(fresh), playlists: []) }
        }
    }

    /// The app came to the screen or left it. On the screen the upload may start tracks; in the
    /// background it finishes the track in progress. `.inactive` changes nothing.
    func sceneChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            onScreen = true
            // iOS can leave out a network report while rpm is in the background.
            reach.refresh()
            // A record that waits for the network is measured now, not at the next round.
            player.askTheNetworkNow()
            uploads?.sceneBecameActive()
            // The person may have bought, synced or downloaded music, or changed the access in Settings.
            if uploads != nil { Task { await self.phoneMusic.read() } }
            // The person may have turned notifications for rpm on or off in iOS Settings.
            Task { await self.push.refresh() }
        case .background:
            onScreen = false
            uploads?.sceneEnteredBackground()
        default:
            break
        }
    }

    // ── the library ──

    private func show(ground rule: GroundRule) async {
        // Read before the first suspension: a sign-out at any point after this keeps the centre from
        // being made for the account that is leaving.
        let signOutsBefore = forgotten
        let account = await auth.current?.userId
        if forgotten == signOutsBefore { shelfAccount = account }
        await session.show(rule) {
            LaunchClock.mark("records on screen")

            // Behind the wall: the transfers that the system continued while the app was away,
            // and any albums that are still to come. Downloads kept for another account are
            // removed first.
            Task {
                guard let account = await self.auth.current?.userId else { return }
                await self.downloads.begin(for: account)
            }
        }

        // This is after the quota, because what the account may ask for comes from the quota. It
        // also runs when the quota read failed, so that the rate then follows the network alone.
        settleTheRate()

        if let account, forgotten == signOutsBefore {
            startUploads(for: account)
        }

        Task { await self.syncSupport() }

        // The profile's switches, and with them the online heartbeat.
        Task { await self.readSharing() }

        #if DEBUG
        // The welcome again, on the page `RPM_WELCOME_PAGE` names (see `Welcome`). Debug builds only;
        // see `start()`.
        if ProcessInfo.processInfo.environment["RPM_WELCOME_PAGE"] != nil {
            FirstRun.shared.replay()
        }

        // A collection shared with this account, by its owner's name or id, for looking at somebody
        // else's records. The picker needs a finger, and the simulator has none. First, so the
        // switches below read the opened collection. Debug builds only; see `start()`.
        if let owner = ProcessInfo.processInfo.environment["RPM_OPEN_SHELF"], !owner.isEmpty {
            await readShares()
            let log = Logger(subsystem: "com.rpm.player", category: "script")
            let offered = shelfRows.filter { !$0.isOwn }
            log.notice("shared collections: \(offered.map { "\($0.name) (\($0.shelf.ownerId))" }.joined(separator: ", "), privacy: .public)")

            if let row = offered.first(where: {
                $0.shelf.ownerId == owner || $0.name.localizedCaseInsensitiveContains(owner)
            }) {
                await open(row.shelf)
                log.notice("opened \(row.name, privacy: .public): \(self.albums.count) records")
            }
        }

        // For looking at the screens that exist only while something is playing.
        // Debug builds only; see `start()`.
        if ProcessInfo.processInfo.environment["RPM_PLAY_FIRST"] != nil,
           let first = albums.first {
            await play(first, from: 0, tapped: .list)
        }

        if ProcessInfo.processInfo.environment["RPM_OPEN_FIRST_ALBUM"] != nil,
           let first = albums.first {
            openedByScript = first.key
        }

        // One record named by its title, for a screenshot of a chosen record and not the
        // first on the wall. It uses the title and not the key, because the key is built from the
        // record's folder, which a script cannot read.
        func titled(_ name: String) -> CloudAlbum? {
            albums.first { $0.album.caseInsensitiveCompare(name) == .orderedSame }
        }
        // RPM_PLAY_FROM picks the song, counted from 0 in the record's order.
        if let name = ProcessInfo.processInfo.environment["RPM_PLAY_ALBUM"],
           let album = titled(name) {
            let from = Int(ProcessInfo.processInfo.environment["RPM_PLAY_FROM"] ?? "") ?? 0
            await play(album, from: min(max(from, 0), album.tracks.count - 1), tapped: .list)
        }
        if let name = ProcessInfo.processInfo.environment["RPM_OPEN_ALBUM_TITLED"],
           let album = titled(name) {
            // RPM_OPEN_AFTER waits this many seconds first, so the record is pushed over the wall
            // that is already on screen and slides in, as it does after a tap. Without it the page
            // is opened under the wait mark and never slides.
            if let wait = Double(ProcessInfo.processInfo.environment["RPM_OPEN_AFTER"] ?? "") {
                try? await Task.sleep(for: .seconds(wait))
            }
            openedByScript = album.key
        }

        // A script cannot reach a station in any other way: the dial needs a
        // finger, and the simulator has none. Debug builds only; see `start()`.
        if ProcessInfo.processInfo.environment["RPM_TUNE_FIRST"] != nil {
            await searchStations("", genre: nil, country: nil)
            if let first = stations.first { tune(first) }
        }

        // A script cannot reach casting in any other way either: the picker is a
        // sheet and a speaker is a row in it. This plays the first record and sends it to
        // the first speaker that answers. Debug builds only; see `start()`.
        if ProcessInfo.processInfo.environment["RPM_CAST_FIRST"] != nil,
           let album = albums.first {
            await play(album, from: 0, tapped: .list)
            try? await Task.sleep(for: .seconds(3))

            await findSpeakers()
            let log = Logger(subsystem: "com.rpm.player", category: "cast")
            log.notice("found \(self.speakers.map(\.name).joined(separator: ", "), privacy: .public)")

            // A group is preferred to a single speaker, because half of a stereo pair refuses to
            // be cast to on its own, which is a real answer and not a fault. A name in
            // RPM_CAST_FIRST picks one, for testing with a particular room.
            let wanted = ProcessInfo.processInfo.environment["RPM_CAST_FIRST"] ?? ""

            if let speaker = speakers.first(where: { $0.name == wanted })
                          ?? speakers.first(where: { $0.isGroup }) ?? speakers.first {
                await cast(to: speaker)
                log.notice("cast to \(speaker.name, privacy: .public): \(self.castTrouble ?? "no trouble", privacy: .public)")
            }

            // Coming home needs its own check: the pump has to be released from the
            // room's pacing, and the needle has to be put back where the room was
            // and not where the decoder had advanced to.
            if ProcessInfo.processInfo.environment["RPM_COME_HOME"] != nil {
                try? await Task.sleep(for: .seconds(12))
                log.notice("coming home from \(self.player.position.seconds, format: .fixed(precision: 2), privacy: .public)s")

                let began = Date()
                await stopCasting()

                for _ in 0..<40 {
                    if self.player.isPlaying, !self.player.isBusy { break }
                    try? await Task.sleep(for: .milliseconds(250))
                }

                let took = Date().timeIntervalSince(began)
                log.notice("home after \(took, format: .fixed(precision: 2), privacy: .public)s at \(self.player.position.seconds, format: .fixed(precision: 2), privacy: .public)s")
            }
        }

        // A speaker named by address and not found on the network: the fake speaker that the
        // tests start (`HoldASpeaker`), so that a script can watch a cast without
        // any sound. With `RPM_REMOTE_KEYS`, keys are pressed at set times in the
        // way that the lock screen presses them, so they can be pressed while the app is in the
        // background. Debug builds only; see `start()`.
        if let host = ProcessInfo.processInfo.environment["RPM_CAST_HOST"],
           let colon = host.lastIndex(of: ":"), let port = Int(host[host.index(after: colon)...]),
           let album = albums.first {
            let log = Logger(subsystem: "com.rpm.player", category: "cast")
            await play(album, from: 0, tapped: .list)
            try? await Task.sleep(for: .seconds(3))

            await cast(to: CastDevice(id: "fake", name: "fake", model: "fake",
                                      host: String(host[..<colon]), port: port, isGroup: false))
            log.notice("debug: cast to \(host, privacy: .public): \(self.castTrouble ?? "no trouble", privacy: .public)")

            // `RPM_REMOTE_KEYS=30:pause,40:play,50:pause`: each pair is the seconds after the
            // cast, and the key.
            if let keys = ProcessInfo.processInfo.environment["RPM_REMOTE_KEYS"] {
                let player = self.player
                let began = ContinuousClock.now
                Task {
                    for pair in keys.split(separator: ",") {
                        let bits = pair.split(separator: ":")
                        guard bits.count == 2, let at = Double(bits[0]) else { continue }
                        try? await Task.sleep(until: began.advanced(by: .seconds(at)))

                        let state = UIApplication.shared.applicationState
                        log.notice("debug: remote \(String(bits[1]), privacy: .public); app state \(state == .background ? "background" : state == .inactive ? "inactive" : "active", privacy: .public); wantsToPlay \(player.wantsToPlay)")
                        switch bits[1] {
                        case "pause": Task { @MainActor in player.pause() }
                        case "play": Task { @MainActor in player.resume() }
                        default: Task { @MainActor in player.toggle() }
                        }
                    }
                }
            }
        }

        if ProcessInfo.processInfo.environment["RPM_PICK_LIBRARY"] != nil {
            await readShares()
            pickingLibrary = true
        }

        if ProcessInfo.processInfo.environment["RPM_FILE_FIRST"] != nil {
            await showPlaylists()
            filing = albums.first?.tracks.first
        }

        if let asked = ProcessInfo.processInfo.environment["RPM_TUNE"] {
            await searchStations(asked, genre: nil, country: nil)
            if let first = stations.first { tune(first) }
        }
        #endif
    }

    func refresh() async { await session.refresh() }

    private func readQuota(_ rule: GroundRule) async { await session.readQuota(rule) }

    /// Plays the record that a search result belongs to, starting on that song. A track on
    /// its own would be a queue of one, and a user who searches for a song does not want
    /// silence after it.
    func play(_ track: CloudTrack) async {
        let key = AlbumGrouping.key(for: track)

        guard let album = albums.first(where: { $0.key == key }),
              let at = album.tracks.firstIndex(where: { $0.rpmId == track.rpmId })
        else { return }

        await play(album, from: at, tapped: .song)
    }

    // ── playing ──

    /// What is playing, as the deck sees it: the record and both of its pictures, in one value
    /// that is replaced whole. See ``NowPlayingRecord``.
    var playing: PlayingRecord? { record.playing }

    /// Only the sleeve.
    var playingArt: CoverArt? { record.art }

    func play(_ album: CloudAlbum, from: Int, tapped: Tapped) async {
        await play(album.tracks, from: from, tapped: tapped)
    }

    func shuffle(_ album: CloudAlbum) async {
        await shuffle(album.tracks)
    }

    /// Any list of songs: a record, a playlist, the marked songs. It replaces the queue,
    /// or asks first if the user changed the songs that are still to come. See ``queueQuestion``.
    ///
    /// - Parameter list: the list these songs are, when a list is being started (its Play key,
    ///   Shuffle, or a song tapped on its page). It is counted as one play of the list when the
    ///   songs start, and not when the question is cancelled. Nil for anything else.
    func play(_ tracks: [CloudTrack], from: Int, tapped: Tapped, list: PlaylistSet? = nil) async {
        songRadio = nil
        switch player.replacing(with: tracks, from: from, tapped: tapped) {
        case .clear(let start):
            askedList = nil
            session.countPlay(of: list)
            await startPlaying(start)
        case .asks(let question):
            askedList = list
            queueQuestion = question
        }
    }

    /// The list that the open ``queueQuestion`` would start, counted when it is answered.
    @ObservationIgnored private var askedList: PlaylistSet?

    /// The song radio that is on, or nil. Dropped by every other way of starting a queue, so
    /// starting an album or a list ends the radio without saying so. See `SongRadioRun`.
    @ObservationIgnored private var songRadio: SongRadioRun?

    /// "Start radio" on a song: it plays now, and the queue keeps filling with songs like
    /// whichever one is playing. It replaces the queue without asking, as the computer does:
    /// a radio is a new thing to listen to, not a list to keep the old one beside.
    func startRadio(_ track: CloudTrack) {
        let start = switch player.replacing(with: [track], from: 0, tapped: .song) {
        case .clear(let clear): clear
        case .asks(let question): question.discard()
        }
        let run = session.startRadio(on: track)
        songRadio = run
        Task {
            await startPlaying(start)
            run.topUp(player)
        }
    }

    /// With Auto mixtape on (the up next drawer's switch, ``QueueOverlay/mixtapeAfter``), a record,
    /// a playlist or a single that reaches its last song goes on as a mixtape of songs like it: a
    /// mixtape starts from that song, and the queue fills after it as a mixtape's does. Nothing
    /// changes while a mixtape is already on, on the radio, or before the last song.
    private func carryOnAsAMixtape() {
        guard songRadio == nil,
              UserDefaults.standard.bool(forKey: QueueOverlay.mixtapeAfter),
              !player.onTheRadio,
              let current = player.current,
              let at = player.index, at == player.queue.count - 1
        else { return }
        songRadio = session.startRadio(on: current)
    }

    /// The question that is asked before a queue that the user changed is replaced. It is set
    /// while the question is on screen. Cancel sets it back to nil and nothing starts.
    var queueQuestion: QueueQuestion?

    /// Discard, or Play now and keep the queue: the start that the answer chose.
    func answer(_ start: QueueStart) async {
        queueQuestion = nil
        // Both answers start the songs, so both count the list.
        session.countPlay(of: askedList)
        askedList = nil
        await startPlaying(start)
    }

    /// Marks the row, claims the audio session and starts. This happens after the question and
    /// not before it, because Cancel must not mark a row or stop the audio of another app.
    private func startPlaying(_ start: QueueStart) async {
        asked = start.firstTrack?.rpmId
        defer { asked = nil }

        await claim().value
        await player.start(start)
    }

    /// A row of the queue itself. It moves inside the queue, so it never asks.
    func jump(to at: Int) async {
        asked = player.queue.indices.contains(at) ? player.queue[at].rpmId : nil
        defer { asked = nil }

        await claim().value
        await player.jump(to: at)
    }

    /// The track that the user has just tapped, from the tap until the player has it.
    ///
    /// **The tap is a separate state**, and for most of a second it is the only state
    /// there is. A start goes through a claim on the audio session and a signature from the
    /// store before the player can say what is playing, and a list that waits for that
    /// answer shows nothing in the meantime. The tapped row would have no mark and no
    /// highlight (a finger is over it), and nothing to show that the tap was received.
    private(set) var asked: String?

    /// Which row has the playing mark: the one that was tapped, or the one under the
    /// needle. Every list reads this and not `player.current`, so all of them show the mark
    /// on the tap and none of them needs to know why.
    var nowPlaying: String? { asked ?? player.current?.rpmId }

    func shuffle(_ tracks: [CloudTrack], list: PlaylistSet? = nil) async {
        guard !tracks.isEmpty else { return }
        await play(tracks.shuffled(), from: 0, tapped: .list, list: list)
    }

    /// The Shuffle key on the Now playing page: the queue in another order. It is a reorder
    /// and not a new list, so it never asks, and it counts as a change afterwards.
    func shuffleTheQueue() async {
        await claim().value
        await player.shuffleTheQueue()
    }

    /// Claims the audio session before anything reaches the engine, and not before
    /// there is something to play. An app that takes the session at launch stops
    /// whatever the person was already listening to.
    ///
    /// The caller must wait for it. Nothing may reach the engine before it
    /// finishes, because a stream that starts under the session the app was given, and not
    /// the one it asked for, is silenced by the ring switch and stops when the
    /// screen locks.
    ///
    /// **It is asked every time and not remembered here.** The session is given back at the
    /// end of a queue, which removes the card from the lock screen. A claim remembered here
    /// would then answer "already yours" for a session that this app no longer holds.
    /// `RemoteControl` knows whether the session is held, and only it can know, so the
    /// question goes there. It returns the claim that is in progress if there is one, so two
    /// taps close together wait for the same round trip.
    private func claim() -> Task<Void, Never> {
        Task { [remote] in await remote.begin() }
    }

    // ── the words ──

    /// The words of what is playing, or `.empty` if there are none.
    var lyrics: LyricSheet { words.sheet }

    /// Whether an answer is still to come.
    var lookingUpLyrics: Bool { words.looking }

    /// Reads the words for what is playing, once. The player screen asks for it while it is shown.
    func readLyrics() async {
        let track = player.current
        await words.read(track, on: shelves.shelf(of: track?.rpmId),
                         explicit: track.map { session.isExplicitRecord($0) } ?? false)
    }

    // ── karaoke ──

    /// Whether the account has the supporter features. False until the quota is read. Karaoke is
    /// one of them, as on the computer and the TV.
    var isSupporter: Bool { quota?.supporter == true }

    /// The words of a song as the cloud measured them from the recording, and the song they are
    /// for. Empty until read, and for a song that has not been measured.
    private(set) var measured: (rpmId: String, lines: [MeasuredLine]) = ("", [])

    /// The measured words of the song that is playing, or none. A song that has just started
    /// does not light its words from the last song's moments.
    var measuredLines: [MeasuredLine] {
        measured.rpmId == player.current?.rpmId ? measured.lines : []
    }

    /// Reads the measured words of the song that is playing. If they do not cover its lyric
    /// sheet, the cloud is asked to measure them from the recording. That takes the transcoder
    /// about half a minute for a song, so the answer is looked for soon after the request and then
    /// every few seconds, for about two and a half minutes (``measureRounds``). A read is one small
    /// request, and it stops at the first answer that covers the sheet. The Android phone does the
    /// same.
    ///
    /// Words already read for this song are used and not asked for again: those read when the
    /// player was open before, and those read ahead while the song before it played
    /// (``warmNextTiming()``).
    ///
    /// The caller runs this while the player is shown and karaoke is on, and cancels it when the
    /// song changes. A starter track is not in the cloud, so it is never asked about
    /// (`StarterTracks`).
    func readMeasured() async {
        let sheet = lyrics
        guard sheet.isSynced, let track = player.current, !StarterTracks.isStarter(track.rpmId)
        else { return }
        let rpmId = track.rpmId
        if measured.rpmId == rpmId, MeasuredLyrics.covers(measured.lines, sheet: sheet) { return }
        if ahead.rpmId == rpmId, MeasuredLyrics.covers(ahead.lines, sheet: sheet) {
            measured = ahead
            return
        }

        let shelf = shelves.shelf(of: rpmId)
        let cloud = self.cloud
        func read() async -> [MeasuredLine] {
            (try? await cloud.lyricTiming(rpmId: rpmId, on: shelf)) ?? []
        }

        var lines = await read()
        guard !Task.isCancelled else { return }
        measured = (rpmId, lines)
        if MeasuredLyrics.covers(lines, sheet: sheet) { return }

        let ask = sheet.lines.enumerated().map {
            SheetLine(index: $0.offset, seconds: $0.element.seconds, text: $0.element.text)
        }
        guard (try? await cloud.measureLyrics(rpmId: rpmId, on: shelf, lines: ask)) != nil else { return }

        for round in 0..<Self.measureRounds {
            try? await Task.sleep(for: .seconds(round == 0 ? Self.firstMeasureWait : Self.measureWait))
            guard !Task.isCancelled else { return }
            lines = await read()
            guard !Task.isCancelled else { return }
            measured = (rpmId, lines)
            if MeasuredLyrics.covers(lines, sheet: sheet) { return }
        }
    }

    /// How often the measured words are looked for after the cloud was asked to measure them, and
    /// the waits before the first look and between two looks, in seconds. See ``readMeasured()``.
    private static let measureRounds = 36
    private static let firstMeasureWait = 6
    private static let measureWait = 4

    /// Measured words read ahead for a song that is still to come, which already cover its sheet.
    /// ``readMeasured()`` starts from them when that song plays.
    @ObservationIgnored private var ahead: (rpmId: String, lines: [MeasuredLine]) = ("", [])

    /// The songs ``warmNextTiming()`` has asked about, for the life of the app.
    @ObservationIgnored private var warmed: Set<String> = []

    /// Asks the cloud to measure the words of the song after the one playing, while this one
    /// plays, so its karaoke is ready when it starts: the transcoder needs about half a minute for
    /// a song, longer than many songs take to reach their first line. The sheet is found the way the
    /// lyrics lookup will find it when the song starts (``LyricsLookup/find(_:on:explicit:)``), so the
    /// measured lines match it. Each song is asked about once for the life of the app. Only the
    /// person's own songs: the cloud measures nobody else's.
    ///
    /// The player screen calls this only while it is shown with karaoke on, as it reads the
    /// lyrics: ordinary listening sends no record names anywhere. A starter track is not in the
    /// cloud, so it is never asked about (`StarterTracks`).
    func warmNextTiming() async {
        guard let at = player.index, player.queue.indices.contains(at + 1) else { return }
        let next = player.queue[at + 1]
        let rpmId = next.rpmId
        let shelf = shelves.shelf(of: rpmId)
        guard shelf.isOwn, !rpmId.isEmpty, !StarterTracks.isStarter(rpmId),
              let title = next.title, !title.isEmpty,
              !warmed.contains(rpmId)
        else { return }
        warmed.insert(rpmId)

        let sheet = await words.find(next, on: shelf, explicit: session.isExplicitRecord(next))
        // A look cut short is tried again the next time the player is open.
        guard !Task.isCancelled else { warmed.remove(rpmId); return }
        guard sheet.isSynced else { return }

        let cloud = self.cloud
        let lines = (try? await cloud.lyricTiming(rpmId: rpmId, on: shelf)) ?? []
        guard !Task.isCancelled else { warmed.remove(rpmId); return }
        if MeasuredLyrics.covers(lines, sheet: sheet) {
            ahead = (rpmId, lines)
            return
        }

        let ask = sheet.lines.enumerated().map {
            SheetLine(index: $0.offset, seconds: $0.element.seconds, text: $0.element.text)
        }
        _ = try? await cloud.measureLyrics(rpmId: rpmId, on: shelf, lines: ask)
    }

    // ── the speaker in another room ──

    /// The speakers on the network and the picker's state (`Speakers`, shared with the TV app). The
    /// cover that a receiver's screen shows comes from `RoomCoverArt`, which is passed to the
    /// player above.
    let speakerChoice: Speakers

    /// What answered the last search. It is empty until the user opens the picker.
    var speakers: [CastDevice] { speakerChoice.found }
    var lookingForSpeakers: Bool { speakerChoice.looking }

    /// What went wrong with the last attempt, for the sheet to show.
    var castTrouble: String? { speakerChoice.trouble }

    func findSpeakers() async { await speakerChoice.look() }
    func cast(to speaker: CastDevice) async { await speakerChoice.cast(to: speaker) }
    func stopCasting() async { await speakerChoice.stop() }

    /// The phone's own volume keys. The app uses them for **exactly** as long as a speaker is
    /// connected. See `player.onCastChanged`, which switches them.
    private let keys = VolumeKeys()

    // ── the playlists ──

    var playlists: [PlaylistSet] { session.playlists }
    var playlistStanding: PlaylistsPage.Standing { session.playlistStanding }

    /// Every song that the listener has marked, newest first.
    var favoriteTracks: [CloudTrack] { session.favoriteTracks }

    func showPlaylists() async { await session.showPlaylists() }
    func loadPlaylists() async { await session.loadPlaylists() }
    func rereadPlaylists() async { await session.rereadPlaylists() }
    func hasAnotherList(_ set: PlaylistSet) -> Bool { session.hasAnotherList(set) }
    func newGeneratedList(_ set: PlaylistSet) { Task { await session.newGeneratedList(set) } }

    func makePlaylist(name: String, in folder: [String], tracks: [CloudTrack]) async -> String? {
        await session.makePlaylist(name: name, in: folder, tracks: tracks)
    }

    func addToPlaylist(_ set: PlaylistSet, tracks: [CloudTrack],
                       whenAlreadyThere: PlaylistWriter.AlreadyThere) async -> String? {
        await session.addToPlaylist(set, tracks: tracks, whenAlreadyThere: whenAlreadyThere)
    }

    @discardableResult
    func reorderPlaylist(_ set: PlaylistSet, from: Int, to: Int) async -> String? {
        await session.reorderPlaylist(set, from: from, to: to)
    }

    func renamePlaylist(_ set: PlaylistSet, to name: String) async -> String? {
        await session.renamePlaylist(set, to: name)
    }

    func deletePlaylist(_ set: PlaylistSet) async -> String? {
        await session.deletePlaylist(set)
    }

    // ── the queue, which is the one list this phone owns ──

    func removeFromQueue(_ rows: IndexSet) {
        player.remove(Array(rows))
    }

    /// Plays this song after the one that is playing.
    ///
    /// **Nothing starts.** A song sent up next is a song asked for later, as in the Uno
    /// head and in the desktop app's drawer. ``RPMAudio/Player/insertNext(_:)`` tells the
    /// engine, because the record that the engine already holds to play next was chosen for
    /// the order that this call has just changed.
    func playNext(_ track: CloudTrack) {
        player.insertNext([track])
    }

    // ── whose collection is on the wall ──

    /// The collection on screen, which is not always the user's own.
    var viewing: CloudShelf { session.viewing }

    var shelfRows: [ShelfRow] { session.shelfRows }

    /// Whether the picker is shown.
    var pickingLibrary = false

    /// Reads which users share with this account, and who they are.
    func readShares() async { await session.readShares() }

    /// Whether a collection is still arriving. See ``LibrarySession/shelfArriving``.
    var shelfArriving: Bool { session.shelfArriving }

    /// Opens a collection.
    func open(_ shelf: CloudShelf) async {
        pickingLibrary = false
        await session.open(shelf)
    }

    /// Whose collection is on the wall, or nil for the user's own.
    var lender: String? { session.lender }

    /// The name of the person whose collection is on the wall: the account's own profile name on
    /// its own collection, the lender's on a borrowed one. Nil when no name is known: unlike
    /// ``lender``, it has no word for an unknown person. The playlists tab names it under each
    /// list somebody made.
    var ownerName: String? {
        let face = viewing.isOwn ? shelfRows.first(where: \.isOwn)?.face
                                 : shelfRows.first { $0.shelf.ownerId == viewing.ownerId }?.face
        if let face, face.isKnown { return face.displayName }
        guard viewing.isOwn, let mine = who?.displayName, !mine.isEmpty else { return nil }
        return mine
    }

    // ── the radio ──

    var directory: RadioBrowserClient { radio.directory }
    let saved = RadioFavorites()

    /// The saved stations of the shared libraries opened this session. See ``SharedStations``.
    let sharedStations = SharedStations()

    /// The saved stations that the radio shows: the listener's own, or the owner's while a shared
    /// library is open, which the hearts do not change.
    var savedStations: SavedStations {
        let rules = radio.radioState.rules
        // The admin's edits are applied, as for every station list.
        return sharedStations.saved(on: viewing, account: who?.userId ?? "", own: saved.stations)
            .edited(by: rules)
    }

    /// Reads the saved stations of the open shared library's owner again. It does nothing for the
    /// listener's own library. It runs each time the radio is shown.
    func readSharedStations() async {
        guard let userId = who?.userId else { return }
        let cloud = self.cloud
        await sharedStations.read(viewing, account: userId) { try await cloud.stationFavorites(of: $0) }
    }

    /// What rpm has decided about stations. Every station logo reads it through the environment.
    var radioState: RadioState { radio.radioState }

    var stations: [RadioStation] { radio.stations }
    var countries: [RadioFacet] { radio.countries }
    var radioStanding: RadioPage.Standing { radio.standing }

    func searchStations(_ asked: String, genre: String?, country: String?) async {
        await radio.search(asked, genre: genre, country: country)
    }

    func tune(_ station: RadioStation) {
        // This runs a step later than it reads, because the claim has to finish first and the
        // dial calls this from a plain button. A highlight that appears one frame late is
        // better than a station that plays under the wrong session.
        let claimed = claim()
        Task { await claimed.value; player.tune(station) }

        radio.reportTuned(station)
    }

    func save(_ station: RadioStation) {
        // The saved stations of a shared library belong to its owner, and the radio shows no heart
        // there.
        guard savedStations.mayChange else { return }
        saved.toggle(station)
        Task { await syncSavedStations() }
    }

    // ── the songs somebody loves ──

    func isTrackMine(_ track: CloudTrack) -> Bool { session.isTrackMine(track) }

    func isTrackMarked(_ track: CloudTrack?) -> Bool { session.isTrackMarked(track) }

    /// Whether a track can be played on this phone now: a starter track or a download always; any
    /// other track while there is a network, unless it is a linked file this phone does not ask
    /// the cloud for (its provider refused rpm's sign-in, or its format does not decode here). The
    /// player asks the same question of ``PlaysHere`` before it signs an address.
    func canPlay(_ track: CloudTrack) -> Bool {
        if StarterTracks.isStarter(track.rpmId) || downloads.isOnPhone(track.rpmId) { return true }
        return reading.isOnline && PlaysHere.refusal(of: track, found: .shared) == nil
    }

    /// Marks the song that is playing, or clears the mark.
    func markTrack(_ on: Bool) async {
        guard let track = player.current else { return }
        await mark(track, on)
    }

    func mark(_ track: CloudTrack, _ on: Bool) async {
        if await session.mark(track, on) { publishHeart(track, on) }
    }

    // ── the label and copyright under a record's songs ──

    /// What each record's sidecar said, by the record's first song. Kept for the session: the tags
    /// change only when a computer edits them, and a page opened again shows them at once. A read
    /// that failed is not kept, so the page asks again the next time it opens.
    @ObservationIgnored private var creditsRead: [String: AlbumCredits] = [:]

    /// The copyright line and the label of a record, from its first song's sidecar. Nil on a
    /// borrowed shelf, because the sidecar route takes no shelf and would answer about this
    /// account's own files. Nil also when the read fails, and for a starter record, which the
    /// cloud does not hold (`StarterTracks`).
    func credits(of album: CloudAlbum) async -> AlbumCredits? {
        guard viewing.isOwn, !StarterTracks.isStarter(album), let first = album.tracks.first
        else { return nil }
        if let known = creditsRead[first.rpmId] { return known }

        guard let sidecar = try? await cloud.sidecar(rpmId: first.rpmId) else { return nil }
        let credits = AlbumCredits(copyright: sidecar.copyright, label: sidecar.publisher)
        creditsRead[first.rpmId] = credits
        return credits
    }

    // ── filing a song ──

    /// The record that a script asked to open, set when the library has arrived and the
    /// key is known. Debug builds only; see `start()`.
    private(set) var openedByScript: String?

    /// The song that the picker is open for, or nil while the picker is closed.
    ///
    /// **It is the song and not a flag**, because the picker needs to know only which song it
    /// is filing.
    var filing: CloudTrack?

    // ── the records somebody loves ──

    func isMarked(_ album: CloudAlbum) -> Bool { session.isMarked(album) }

    func isClassical(_ album: CloudAlbum, on shelf: CloudShelf) -> Bool {
        session.isClassical(album, on: shelf)
    }

    func mark(_ album: CloudAlbum, _ on: Bool) async {
        await session.mark(album, on)
        // The store refused it when the mark went back.
        if session.isMarked(album) == on { publishHeart(album, on) }
    }
}
