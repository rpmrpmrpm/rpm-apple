import Foundation
import RPMKit
import RPMLibrary
import RPMRadio

/// The signed-in account's library as the screens show it: whose collection is on the wall, its
/// records, home, the playlists, the shares, the marks and the quota.
///
/// Shared by the phone and the TV. Each head builds one, owns the screens that read it, and
/// adds what only it does (downloads and casting on the phone, the home network on the TV).
///
/// Every read that finishes after an `await` checks that its result still matches the screen: the
/// shelf it was asked for (``viewing``), the account (``standing``, ``marksEra``), or the switch
/// that started it (``switching``). A new read added here needs the same check. Without it, a slow
/// answer for an old shelf or account could overwrite the current one.
@MainActor
@Observable
public final class LibrarySession {
    public let auth: AuthClient
    public let cloud: RPMCloudClient
    public let community: RPMCommunityClient
    public let library: CloudLibrary

    /// What this device has played, and what the listener's other devices have.
    public let plays: PlayLog

    /// The listens this device has not sent to the store's listening log yet.
    public let listens: ListenLog

    /// What has been heard on the radio, on this device and the listener's other devices.
    public let radioListens: RadioListens

    /// How often each list has been started, on this device and the listener's other devices.
    /// Counted through ``countPlay(of:)``.
    public let listPlays: ListPlays

    /// Which records are classical, filed by shelf.
    public let classical = ClassicalMarks()

    /// The id this install reports its plays under. See ``PlayDevice``.
    public let playDevice: PlayDevice

    /// Whose shelf each record is on.
    public var shelves: TrackShelves { library.shelves }

    /// Told after every quota read that answered, so the head can settle the stream rate on it.
    /// Set once by the head after it is built.
    public var onQuotaRead: @MainActor () -> Void = {}

    /// What is added to the account's own shelf before it is shown: on the TV, the tracks that
    /// only a computer on the home network holds. Applied to the own shelf alone. A borrowed shelf
    /// is only the owner's cloud, so nothing is added to it.
    public typealias Additions = @MainActor ([CloudAlbum]) -> [CloudAlbum]

    /// The own shelf as the cloud has it. The phone uses this, and it adds nothing.
    public static let nothingAdded: Additions = { $0 }

    private let additions: Additions

    /// The own shelf as the library last read it, before ``additions``, so a change on the home
    /// network can be laid over it again without another read.
    private var ownAsRead: [CloudAlbum] = []

    /// The records shown in place of an own collection that holds no music: the iPhone's starter
    /// tracks (``StarterTracks``), and whether they may stand in now. ``StarterShelf/none`` on the
    /// TV, which never shows them. Set once by the head after it is built, before the wall is first
    /// read. When the answer of ``StarterShelf/standIn`` changes, the head calls
    /// ``additionsChanged()`` so the shelf is laid out again.
    public var starters: StarterShelf = .none

    /// Shows ``starters`` over an own collection that has music too, to look at a new account's
    /// screens. Only a debug build sets it.
    public var forcesStarters = false

    /// Whether the store has answered for the own shelf, as ``settled(_:of:)`` last found it. The
    /// starter tracks wait for an answer: a read that failed is not an empty collection.
    private var ownReached = false

    /// The own shelf as it is shown: `read` with ``additions`` laid over it, or the starter tracks
    /// in its place. See ``StarterTracks/shown(_:starters:reached:standIn:force:)``.
    private func ownShown(_ read: [CloudAlbum]) -> [CloudAlbum] {
        StarterTracks.shown(additions(read), starters: starters.albums, reached: ownReached,
                            standIn: starters.standIn(), force: forcesStarters)
    }

    /// - Parameter additions: what is added to the own shelf. There is no default. A head with
    ///   tracks beyond the cloud's must pass its own function. A head with none passes
    ///   ``nothingAdded``.
    public init(auth: AuthClient, cloud: RPMCloudClient, community: RPMCommunityClient,
                library: CloudLibrary, plays: PlayLog, listens: ListenLog, radioListens: RadioListens,
                listPlays: ListPlays, playDevice: PlayDevice, additions: @escaping Additions) {
        self.additions = additions
        self.auth = auth
        self.cloud = cloud
        self.community = community
        self.library = library
        self.plays = plays
        self.listens = listens
        self.radioListens = radioListens
        self.listPlays = listPlays
        self.playDevice = playDevice
    }

    // ── where the app is ──

    public private(set) var standing: AccountStanding = .starting

    /// Who is signed in. Stored here because `AuthClient` is an actor, and a view cannot await it.
    public private(set) var who: Session?

    /// The account's storage use and plan. Read after the wall is up, or before it at sign-in
    /// (see ``GroundRule``).
    public private(set) var quota: CloudQuota?

    /// The records on the wall, for the shelf in ``viewing``.
    public private(set) var albums: [CloudAlbum] = []

    /// Whether `track` shows the E, or the record it is on does (``CloudAlbum/isExplicit``). The
    /// lyrics lookup then prefers the uncensored sheet (``LyricsLookup/read(_:on:explicit:)``).
    /// Only the records on the wall are looked at, so a track of another shelf counts by its own
    /// flag.
    public func isExplicitRecord(_ track: CloudTrack) -> Bool {
        if track.isExplicit { return true }
        let key = AlbumGrouping.key(for: track)
        return albums.first(where: { $0.key == key })?.isExplicit ?? false
    }

    /// The state of the wall. Switching to another person's shelf empties the wall while it loads.
    /// An empty array would look like an empty library, so the state is kept separately.
    public private(set) var wallStanding: ReadStanding = .reading

    /// Which records are marked. Loaded with one call for the whole library, not one call per tile.
    public private(set) var marks: Set<String> = []

    /// Changed on sign-out. A marks read and a quota read compare it after their `await`, so the
    /// marks and the plan of one account are never stored in the session of the next account.
    private var marksEra = 0

    /// The home screen. Worked out once per launch, and nil until the shelf and the play counts
    /// are both available.
    public private(set) var home: HomeScreen?

    /// What has been played, on every device, as of the last time home was worked out.
    public private(set) var played: [String: PlayLog.Played] = [:]

    /// The stations named on home, keyed by uuid, as the log had them when home was worked out.
    public private(set) var homeStations: [String: RadioStation] = [:]

    /// The songs played lately, newest first, for the history at the top of the playlists tab
    /// (``PlayedLately``). Empty on a borrowed shelf, which holds none of this listener's plays.
    /// Worked out with home, and again after every play that counted (``readPlayedLately()``).
    public private(set) var playedLately: [CloudTrack] = []

    /// Works out ``playedLately`` again from the play log as it is now, so a song heard a moment
    /// ago is first at once.
    public func readPlayedLately() async {
        let played = await plays.everythingPlayed()
        // Read after the `await`: a switch to another shelf may have happened during it.
        playedLately = viewing.isOwn ? PlayedLately.of(albums, played: played) : []
    }

    /// The seed for the home draw. It is set once per launch, so home changes between launches
    /// and stays the same during a session.
    private let homeDraw = Int(Date().timeIntervalSince1970)

    /// What this device plays in each part of the day, by genre, which the banner's mood list is
    /// cut by (``MoodPick``). Set by a head that counts plays. Without it home still follows the
    /// clock, with no listening to cut the moods by.
    public var dayParts: DayPartPlays?

    /// The moment home is worked out for (``HomeMoment``), read at the first working out and kept
    /// for the others, so a read that lands later does not change the banner because the hour has
    /// turned. Nil until it is read. Cleared when the app comes back to the front
    /// (``syncPlays()``), so home then follows the hour and what was played since.
    private var moment: HomeMoment?

    /// The moment held, or the moment now where none is held.
    private func momentNow() async -> HomeMoment {
        if let moment { return moment }

        let now = Date()
        var genres: [String] = []
        if let dayParts, let user = await auth.current?.userId,
           let part = DayParts.of(Calendar.current.component(.hour, from: now)) {
            genres = await dayParts.genresAt(userId: user, part: part)
        }

        let read = HomeMoment.at(now, calendar: .current, genres: genres)
        moment = read
        return read
    }

    /// Counts one play for the time-of-day reading (``dayParts``): the genre the genres list files
    /// its record under. Only on the person's own shelf, as home reads it, and only for a record
    /// whose genre the app knows. A starter track (``StarterTracks``) is not the person's music, so
    /// it does not shape home's banner.
    public func noteDayPart(rpmId: String, at: Int64) {
        guard let dayParts, viewing.isOwn, let user = who?.userId,
              !StarterTracks.isStarter(rpmId) else { return }
        guard let album = albums.first(where: { $0.tracks.contains { $0.rpmId == rpmId } })
        else { return }

        let genre = GenreWall.genre(of: album)
        guard genre != GenreWall.unclassified else { return }
        Task { await dayParts.note(userId: user, genre: genre, at: at) }
    }

    /// Called after the keychain has been read and no one is signed in.
    public func showSignedOut() {
        standing = .signedOut
    }

    /// Reads the account's own collection and puts it on screen.
    ///
    /// - Parameters:
    ///   - rule: what the quota read may do with the supporter ground. At sign-in the quota
    ///     is read before the wall, because it decides which ground the wall is drawn on.
    ///   - whenUp: run once the wall and home are shown, before the marks and quota are read.
    ///     The phone starts its downloads here.
    public func show(_ rule: GroundRule, whenUp: @MainActor () -> Void) async {
        listenForChanges()
        standing = .loading
        wallStanding = .reading

        if rule == .adoptNow { await readQuota(rule) }

        let read = await library.albums(.own)

        place(read, of: .own)
        wallStanding = await settled(albums, of: .own)

        // Settled before the screens appear, not after the marks and quota. The launch screen stays
        // up until home's banner has its first pictures. Home does not need the marks or the quota.
        await settleHome()

        // The server can end the session during the reads above, or before this read began. The
        // head then forgets the account and shows the sign-in screen (see
        // `AuthClient.endedByServer`), and the wall must not come back over it. Checked with no
        // await between it and the line that shows the wall.
        guard await auth.isSignedIn else { return }
        standing = .showing
        whenUp()

        who = await auth.current
        Task { await self.readShares() }

        // Read after the wall is up, not before it.
        await readMarks()
        if rule == .nextLaunch { await readQuota(rule) }

        // The playlists fill the lists row on home. This runs after home is settled, so the first
        // screen does not wait for another request.
        Task { await self.settleHomeLists() }
    }

    /// Whether the library's change stream has a reader. It has one reader for the app's life.
    private var listening = false

    /// Follows the library's own refreshes. The library can read a shelf again in the background,
    /// for example at launch when the copy on disk was shown first, or after the app returns to the
    /// front. When the new read differs, the shelf on screen is laid out again, and home and the
    /// playlists follow.
    private func listenForChanges() {
        guard !listening else { return }
        listening = true
        let changes = library.changes
        Task { [weak self] in
            for await shelf in changes {
                guard let self else { return }
                await self.shelfChanged(shelf)
            }
        }
    }

    private func shelfChanged(_ shelf: CloudShelf) async {
        guard standing == .showing, shelf.ownerId == viewing.ownerId else { return }
        let read = await library.albums(shelf)
        // Checked again after the await, because a switch to another shelf may have happened
        // during it.
        guard standing == .showing, shelf.ownerId == viewing.ownerId else { return }

        place(read, of: shelf)
        wallStanding = await settled(albums, of: shelf)
        await settleHome()
    }

    /// Reads the shelf on the wall again, skipping the copy in memory.
    public func refresh() async {
        let shelf = viewing
        let read = await library.albums(shelf, refresh: true)

        guard shelf.ownerId == viewing.ownerId else { return }

        place(read, of: shelf)
        wallStanding = await settled(albums, of: shelf)
        // The upload reads the shelf again through here as tracks land. Home is worked out again
        // with the new records, so Recently added shows them now.
        await settleHome()

        guard viewing.isOwn else { return }
        await readQuota(.nextLaunch)
    }

    /// The storage use, and whether the account is a supporter.
    ///
    /// A failed read changes nothing. Without a network, a device must not show the account as
    /// having stopped supporting.
    public func readQuota(_ rule: GroundRule) async {
        let era = marksEra
        let read = try? await cloud.quota()

        // After a sign-out during the read, the answer is the previous account's. It must not set
        // the ground or the glass colour of the account that is signed in now.
        guard era == marksEra else { return }
        quota = read

        guard let quota else { return }

        switch rule {
        case .adoptNow: SupporterGround.adopt(isSupporter: quota.supporter, in: .standard)
        case .nextLaunch: SupporterGround.remember(isSupporter: quota.supporter, in: .standard)
        }
        // The glass colour follows every answer, at once. See `SupporterPlan`.
        SupporterPlan.shared.heard(quota.supporter)
        onQuotaRead()
    }

    /// Forgets everything this session holds about the account, for signing out. The head
    /// signs out of `auth` and clears what it owns itself.
    public func forget() async {
        await library.forget()
        await radioListens.forget()
        // The plays are cleared with the account, and so is the id they were sent under. If the id
        // were kept, the next account would send the previous account's unsent plays as its own.
        await plays.forget()
        await listens.forget()
        await listPlays.forget()
        playDevice.forget()

        albums = []
        ownAsRead = []
        ownReached = false
        marks = []
        classical.forget()
        marksEra += 1
        viewing = .own
        shelfRows = []
        faces = [:]
        ownFace = .nobody
        received = []
        sharesKnown = false
        held = HeldPlaylists(shelf: .own)
        redraw()
        playlistStanding = .reading
        home = nil
        moment = nil
        playedLately = []
        played = [:]
        homeStations = [:]
        who = nil
        quota = nil
        standing = .signedOut

        // Signing out is a known answer, unlike a quota read that failed. The app returns to its
        // own ground now.
        SupporterGround.adopt(isSupporter: false, in: .standard)
        SupporterPlan.shared.heard(false)
    }

    /// Puts a shelf's records on the wall: the own shelf with ``additions`` laid over it, or the
    /// starter tracks in its place (``ownShown(_:)``). The playlists are resolved against the new
    /// listing.
    private func place(_ read: [CloudAlbum], of shelf: CloudShelf) {
        if shelf.isOwn {
            ownAsRead = read
            albums = ownShown(read)
        } else {
            albums = read
        }
        redraw()
    }

    /// The result of ``additions`` or of ``StarterShelf/standIn`` changed, for example because a
    /// computer joined, left, or changed its catalogue, or the first upload from the phone was
    /// chosen. The own shelf is laid out again from the last read, and home with it. A borrowed
    /// shelf is not changed.
    public func additionsChanged() async {
        guard viewing.isOwn, standing == .showing else { return }
        albums = ownShown(ownAsRead)
        // The playlists are resolved against the own shelf with the additions laid over it, so a
        // computer that joins or leaves changes which of their tracks can play.
        redraw()
        // If the cloud read failed but a computer adds tracks, the wall shows them, so the failure
        // message is cleared.
        if !albums.isEmpty { wallStanding = .showing }
        await settleHome()
    }

    // ── home ──

    /// Works out the home screen from the shelf and the play counts.
    ///
    /// Run again when the counts arrive from the account. Before that, the device only knows about
    /// what it has played itself.
    public func settleHome() async {
        // One reading of the log for the whole screen, so the rows and the quick selection
        // cannot disagree about which record was played most.
        let played = await plays.everythingPlayed()
        self.played = played

        let listened = await radioListens.top(QuickPicks.count)

        // The lists started on every device, for the quick selection's lists.
        let listsPlayed = await listPlays.everythingPlayed()

        // Read here, before the records are looked at. Everything after this line runs after the
        // last `await`, so the records, the playlists and the shelf come from the same moment.
        let clock = await momentNow()

        // A collection being opened has no records yet. The open step settles home itself once they
        // arrive. This state is read after the `await` above, because a switch can start during it.
        if case .reading = wallStanding { return }

        let shelf = HomeAlbums.of(albums, played: played)
        playedLately = viewing.isOwn ? PlayedLately.of(albums, played: played) : []
        // What was played last, newest first (HomeSongs.playedLast).
        // Three selections' worth: each record is offered once, and the songs played last are often
        // several from one record.
        let songs = HomeSongs.playedLast(albums, played: played, count: QuickPicks.count * 3)
        var songRecords: [String: String] = [:]
        for album in albums {
            guard let record = QuickPicks.recordName(album.artist, album.album) else { continue }
            for track in album.tracks { songRecords[track.rpmId] = record }
        }

        // The stations heard most, on every device. Not shown on a borrowed shelf: the listening
        // belongs to the borrower, and the collection belongs to someone else.
        let heard = viewing == .own ? listened : []
        homeStations = Dictionary(heard.map { ($0.station.uuid, $0.station) },
                                  uniquingKeysWith: { first, _ in first })

        // A radio on the song played last, and on the next one by somebody else.
        let byId = Dictionary(albums.flatMap(\.tracks).map { ($0.rpmId, $0) }, uniquingKeysWith: { first, _ in first })
        let radios = QuickPicks.radioSeeds(songs.compactMap { id in
            byId[id].map { track in
                let albumArtist = track.tags?.albumArtist ?? ""
                return (id: id, act: albumArtist.isEmpty ? (track.artist ?? "") : albumArtist)
            }
        })

        // The clock chooses the banner's list on the person's own shelf only, as on the desktop.
        // A collection somebody shares holds none of this listener's plays.
        home = HomeScreen.build(shelf: shelf, songs: songs,
                                lists: HomeLists.offered(playlists, on: viewing),
                                stations: heard.map(\.station.uuid), draw: homeDraw, radios: radios,
                                songRecords: songRecords,
                                moment: viewing.isOwn ? clock : nil, sets: playlists,
                                quickLists: HomeLists.quick(playlists, on: viewing, played: listsPlayed))
    }

    /// Reads the collection's playlists if they have not been read, and works home out again with
    /// them. Safe after a switch: ``readPlaylists(sayingWhyItFailed:)`` drops an answer for a
    /// collection no longer on screen.
    private func settleHomeLists() async {
        await showPlaylists()
        guard !albums.isEmpty else { return }
        await settleHome()
    }

    /// Syncs the play counts and the station log in both directions. Runs at launch and when the
    /// app returns to the front.
    public func syncPlays() async {
        // The app is starting or has come back to the front: home reads the clock again when it is
        // next worked out, so the banner follows the hour.
        moment = nil

        guard await auth.isSignedIn else { return }
        await PlaysSync.run(log: plays, client: cloud, mine: playDevice.id)
        await ListensSync.run(log: listens, client: cloud, mine: playDevice.id)
        await StationListensSync.run(log: radioListens, client: cloud)
        // The lists' plays under the same id as the listens, as every app sends them.
        await ListPlaysSync.run(log: listPlays, client: cloud, mine: playDevice.id)

        // Counts that arrive after home is settled change the answer for every row, so home is
        // worked out again.
        if !albums.isEmpty { await settleHome() }
    }

    /// Counts one start of a list: its Play key, Shuffle, or a song tapped on its own page. The
    /// one place every head counts a list's play; see ``ListPlays``. A list on another account's
    /// shelf, and nil, count nothing.
    ///
    /// The count is written by a task of its own, so it never holds up the play.
    public func countPlay(of set: PlaylistSet?) {
        guard let set, let key = ListPlays.key(of: set) else { return }
        let at = Int64(Date().timeIntervalSince1970 * 1000)
        let log = listPlays
        Task { await log.note(key, at: at) }
    }

    // ── the playlists ──

    /// The playlists of the shelf on screen, resolved against ``albums``. Written only by
    /// ``redraw()``.
    public private(set) var playlists: [PlaylistSet] = []
    public private(set) var playlistStanding: ReadStanding = .reading

    /// What this device knows about the playlists of the shelf on screen: the store's rows, the
    /// computer's cut, and the writes in flight. **Replaced, never cleared, when the shelf or the
    /// account changes**, so that a read or a write started for the old one cannot land on the new
    /// one. See ``HeldPlaylists``.
    private var held = HeldPlaylists(shelf: .own)

    /// Which slice of each generated list this device is on.
    private var moodReadings = GeneratedListReadings()

    /// The kept cut when it belongs to the shelf on screen, for a song radio to read which
    /// moods each song is in. See ``startRadio(on:)``.
    var radioMoods: CloudMoodLists? { held.shelf == viewing ? held.moodLists : nil }

    /// Every song the listener has marked, newest first. Read each time it is used, so a song
    /// marked a moment ago is included.
    public var favoriteTracks: [CloudTrack] { library.marks.marked(in: albums) }

    /// Works out ``playlists`` from ``held`` and ``albums``.
    ///
    /// **Called after every change to either one**: a read that lands, a write that starts or
    /// ends, a new listing placed on the wall, a change to the additions, a switch or a sign-out.
    /// The order of those does not matter, because each call resolves the whole of what is known
    /// against the whole of the listing. A read that lands before the listing has its lists
    /// resolved again when the listing is placed.
    private func redraw() {
        playlists = held.sets(against: albums.flatMap(\.tracks), readings: moodReadings.all,
                              fresh: moodReadings.fresh)
    }

    /// Reads the playlist tree once per session.
    public func showPlaylists() async {
        guard !held.answered else { return }
        await loadPlaylists()
    }

    /// The first read of the tree, and the read behind the Try again button.
    public func loadPlaylists() async {
        playlistStanding = .reading
        await readPlaylists(sayingWhyItFailed: true)
    }

    /// Reads the tree again without clearing what is on screen. If the read fails, the current
    /// lists stay.
    public func rereadPlaylists() async {
        guard held.answered else { return await loadPlaylists() }
        await readPlaylists(sayingWhyItFailed: false)
    }

    /// Whether this generated list has another slice to step to.
    public func hasAnotherList(_ set: PlaylistSet) -> Bool {
        guard set.origin == .generated, let cut = held.moodLists else { return false }

        let id = GeneratedLists.storeId(of: set)
        guard let list = cut.lists.first(where: { $0.id == id }) else { return false }

        return list.shows > 0 && list.trackIds.count > list.shows
    }

    /// Shows a new selection of one generated list.
    ///
    /// On the account's own shelf the store cuts it (`cloud/moodlists/next`) from this device's own
    /// count of presses, so every press is a new list, as it is on a computer. Where the store cannot
    /// answer (offline, or the account's library not built yet), and on a borrowed shelf, the next
    /// slice of the run that came with the cut is shown instead.
    ///
    /// The press is counted before the request, so presses in a row each ask for the next list. An
    /// answer that arrives after a later press is not shown: see
    /// ``GeneratedListReadings/noteFresh(_:reading:trackIds:)``.
    public func newGeneratedList(_ set: PlaylistSet) async {
        guard set.origin == .generated, set.shelf == held.shelf, held.moodLists != nil
        else { return }

        let id = GeneratedLists.storeId(of: set)
        let reading = moodReadings.step(id)

        if set.shelf.isOwn,
           let answer = try? await cloud.nextReading(of: id, reading: reading, language: Loc.language,
                                                     zone: TimeZone.current.identifier),
           !answer.trackIds.isEmpty {
            moodReadings.noteFresh(id, reading: reading, trackIds: answer.trackIds)
        }

        // A read for another shelf may have landed while the request was out. The rows are drawn
        // for whatever is held now.
        redraw()
    }

    private func readPlaylists(sayingWhyItFailed: Bool) async {
        // Read once, so the rows and the heading describe the same collection. `held` is always
        // for the shelf in `viewing`: the two are set together.
        let shelf = viewing
        let ticket = held.startRead()

        do {
            // Both are requested at once. A failure of the cut must not fail the read, and it is
            // not an answer of "no cut" either: the cut already held stays.
            async let stored = cloud.playlists(shelf)
            async let cut = cutAnswer(shelf)

            let rows = try await stored
            let generated = await cut

            // A read for a shelf or an account that is no longer on screen does not land.
            guard held.land(ticket, rows: rows, cut: generated) else { return }

            redraw()
            playlistStanding = .showing
        } catch RPMError.notServed {
            // An older API that does not support shared collections returns the reader's own tree
            // instead. The message says so.
            guard sayingWhyItFailed, held.holds(ticket) else { return }
            playlistStanding = .trouble(Loc.get("Rpm_Share_NotServed"))
        } catch let error as RPMError {
            guard sayingWhyItFailed, held.holds(ticket) else { return }
            playlistStanding = .trouble(error.userMessage(refused: Loc.get("Rpm_Playlists_Error")))
        } catch {
            guard sayingWhyItFailed, held.holds(ticket) else { return }
            playlistStanding = .trouble(Loc.get("Rpm_Playlists_Error"))
        }
    }

    /// The cut as one read finds it. `moodLists` answers nil for a shelf whose computer has not
    /// cut any lists, and throws when the request failed. The two are different answers.
    private func cutAnswer(_ shelf: CloudShelf) async -> HeldPlaylists.CutAnswer {
        do {
            return try await cloud.moodLists(shelf, language: Loc.language,
                                             zone: TimeZone.current.identifier).map { .cut($0) } ?? .none
        } catch {
            return .failed
        }
    }

    // ── writing a playlist ──

    /// Built on each call, because it captures the current shelf lookup.
    private var writer: PlaylistWriter {
        let shelves = library.shelves
        return PlaylistWriter(store: cloud, shelfOf: { shelves.shelf(of: $0) })
    }

    /// Makes a playlist. Answers a sentence when it failed, nil when it is done.
    public func makePlaylist(name: String, in folder: [String], tracks: [CloudTrack]) async -> String? {
        let ticket = held.startWrite()

        do {
            let made = try await writer.create(name: name, folder: folder, tracks: tracks)

            // The new row is kept from the write instead of being read back from the store.
            held.end(ticket, wrote: made)
            redraw()
            return nil
        } catch let refused as PlaylistWriteError {
            held.end(ticket, wrote: nil)
            return refused.userMessage
        } catch let error as RPMError {
            held.end(ticket, wrote: nil)
            return error.userMessage(refused: Loc.get("Rpm_Playlists_CreateFailed"))
        } catch {
            held.end(ticket, wrote: nil)
            return Loc.get("Rpm_Playlists_CreateFailed")
        }
    }

    /// Puts songs into a playlist that exists.
    /// - Parameter whenAlreadyThere: what happens to a song the list already holds. The caller
    ///   decides. See ``PlaylistWriter/AlreadyThere``.
    public func addToPlaylist(_ set: PlaylistSet, tracks: [CloudTrack],
                              whenAlreadyThere: PlaylistWriter.AlreadyThere) async -> String? {
        // A playlist names cloud tracks, and a starter track is not one (``StarterTracks``). Songs
        // that are all starter tracks are refused, rather than reported as already in the list.
        if !tracks.isEmpty, tracks.allSatisfy({ StarterTracks.isStarter($0.rpmId) }) {
            return Loc.get("Rpm_PlaylistPick_Failed")
        }

        let ticket = held.startWrite()

        do {
            let added = try await writer.add(to: set, tracks: tracks,
                                             whenAlreadyThere: whenAlreadyThere)

            // The row the store now holds, with its new stamp, so that the next reorder writes
            // against it.
            held.end(ticket, wrote: added.row)
            redraw()

            // Nothing was added. The song was already in this playlist.
            guard !added.songs.isEmpty else {
                return Loc.get("Rpm_PlaylistPick_AlreadyIn", set.name)
            }
            return nil
        } catch let refused as PlaylistWriteError {
            held.end(ticket, wrote: nil)
            return refused.userMessage
        } catch let error as RPMError {
            held.end(ticket, wrote: nil)
            return error.userMessage(refused: Loc.get("Rpm_PlaylistPick_Failed"))
        } catch {
            held.end(ticket, wrote: nil)
            return Loc.get("Rpm_PlaylistPick_Failed")
        }
    }

    /// Changes the order of a playlist. The new order is shown while the write runs. When the
    /// write ends, the row the store holds is shown: the new order, the order merged with another
    /// device's change, or, when the store refused, the order the latest read found. `to` is the
    /// index where the moved track is inserted, after it is removed from `from`.
    @discardableResult
    public func reorderPlaylist(_ set: PlaylistSet, from: Int, to: Int) async -> String? {
        guard from != to, playlists.contains(where: { $0.id == set.id }) else { return nil }

        var tracks = set.tracks
        guard tracks.indices.contains(from), tracks.indices.contains(to) else { return nil }

        let carried = tracks.remove(at: from)
        tracks.insert(carried, at: to)

        let ticket = held.startWrite(showing: tracks.map(\.rpmId), of: set.id)
        redraw()

        do {
            let written = try await writer.reorder(set, tracks: tracks)
            held.end(ticket, wrote: written)
            redraw()
            return nil
        } catch let refused as PlaylistWriteError {
            held.end(ticket, wrote: nil)
            redraw()
            return refused.userMessage
        } catch {
            held.end(ticket, wrote: nil)
            redraw()
            return Loc.get("Rpm_Playlists_OrderFailed")
        }
    }

    /// Gives a playlist another name. Answers a sentence when it failed, nil when it is done.
    public func renamePlaylist(_ set: PlaylistSet, to name: String) async -> String? {
        let ticket = held.startWrite()

        do {
            let written = try await writer.rename(set, to: name)
            held.end(ticket, wrote: written)
            redraw()
            return nil
        } catch let refused as PlaylistWriteError {
            held.end(ticket, wrote: nil)
            return refused.userMessage
        } catch let error as RPMError {
            held.end(ticket, wrote: nil)
            return error.userMessage(refused: Loc.get("Rpm_Playlists_RenameFailed"))
        } catch {
            held.end(ticket, wrote: nil)
            return Loc.get("Rpm_Playlists_RenameFailed")
        }
    }

    /// Removes a playlist from the cloud. Answers a sentence when it failed, nil when it is done.
    /// The playlist goes from the screen when the store has dropped it, not before: a removal
    /// that failed must not look as if it worked.
    public func deletePlaylist(_ set: PlaylistSet) async -> String? {
        let ticket = held.startWrite()

        do {
            try await writer.delete(set)
            held.end(ticket, removed: set.id)
            redraw()
            return nil
        } catch let refused as PlaylistWriteError {
            held.end(ticket, wrote: nil)
            return refused.userMessage
        } catch let error as RPMError {
            held.end(ticket, wrote: nil)
            return error.userMessage(refused: Loc.get("Rpm_Playlists_DeleteFailed"))
        } catch {
            held.end(ticket, wrote: nil)
            return Loc.get("Rpm_Playlists_DeleteFailed")
        }
    }

    // ── whose collection is on the wall ──

    /// The collection on screen, which is not always the account's own. Every read of a collection
    /// names which one. No default is used.
    public private(set) var viewing: CloudShelf = .own

    public private(set) var shelfRows: [ShelfRow] = []

    /// Who each owner is, read once. An owner whose profile could not be read is not stored, so the
    /// next read asks again.
    private var faces: [String: PeerFace] = [:]

    private var received: [CloudShare] = []

    /// Whether the shares have been read in this session. Until then, ``received`` is not a
    /// real answer.
    private var sharesKnown = false

    /// Whether `shelf` is still shared with this account, according to the last shares read. The
    /// account's own shelf is always shared, and so is every shelf before the first read has
    /// answered. A failed read never reports a share as removed.
    public func isShared(_ shelf: CloudShelf) -> Bool {
        shelf.isOwn || !sharesKnown || received.contains { $0.ownerId == shelf.ownerId }
    }

    /// Reads who shares with this account, and their profiles. Each update is checked against the
    /// app still being signed in, so profile names from a previous account are not kept after
    /// sign-out.
    public func readShares() async {
        await readOwnFace()

        let answered = try? await cloud.shares()
        guard standing == .showing else { return }

        // A failed read changes nothing. An outage is not an empty list. Treated as empty, it would
        // remove every shared collection until the next read.
        if let answered {
            received = answered.received
            sharesKnown = true
        }
        let held = received

        for share in held where faces[share.ownerId] == nil && !share.ownerId.isEmpty {
            // Not `try?`: a failed read must not be stored as a profile with no name. The owner is
            // asked again next time.
            let answered: RPMProfile?
            do { answered = try await community.publicProfile(userId: share.ownerId) }
            catch { continue }

            guard standing == .showing else { return }

            var face = PeerFace.nobody
            if let profile = answered, !profile.displayName.isEmpty {
                face = PeerFace(displayName: profile.displayName,
                                avatar: community.avatar(for: profile),
                                supporter: profile.supporter)
            }

            faces[share.ownerId] = face
        }

        drawShelves()
    }

    /// The picture and name of the signed-in account. `.nobody` until read.
    private var ownFace: PeerFace = .nobody

    private func readOwnFace() async {
        guard let mine = try? await community.profile(), standing == .showing else { return }

        ownFace = PeerFace(displayName: mine.displayName,
                           avatar: community.avatar(for: mine),
                           supporter: mine.supporter)
        drawShelves()
    }

    private func drawShelves() {
        shelfRows = SharedShelves.rows(received: received, faces: faces, viewing: viewing,
                                       ownName: Loc.get("Rpm_Share_OwnLibrary"),
                                       unknownName: Loc.get("Rpm_Share_Unknown"),
                                       ownFace: ownFace)
    }

    /// The number of the latest switch. A second pick can arrive while the first is still loading,
    /// so only the latest one is applied.
    private var switching = 0

    /// Whether a collection is still arriving: from the pick until home is settled with its
    /// playlists row. Only the switch that set it may clear it.
    public private(set) var shelfArriving = false

    /// The longest time the cover stays up for the playlists row after the rest of home is settled.
    private static let listsWait = Duration.milliseconds(2500)

    /// Opens a collection. The wall, the playlists and the artwork then load, because each one
    /// reads which shelf is being viewed.
    public func open(_ shelf: CloudShelf) async {
        guard shelf.ownerId != viewing.ownerId else { return }

        switching += 1
        let mine = switching

        viewing = shelf
        drawShelves()
        shelfArriving = true

        albums = []
        held = HeldPlaylists(shelf: shelf)
        redraw()
        playlistStanding = .reading
        wallStanding = .reading

        let read = await library.albums(shelf)
        guard mine == switching else { return }

        place(read, of: shelf)
        wallStanding = await settled(albums, of: shelf)

        await settleHome()
        guard mine == switching else { return }

        // The cover is removed when the playlists row is ready, or after `listsWait`, whichever
        // comes first. Both check that their switch is still the current one.
        let arrived = { [weak self] in
            guard let self, mine == self.switching else { return }
            self.shelfArriving = false
        }
        Task {
            await self.settleHomeLists()
            arrived()
        }
        Task {
            try? await Task.sleep(for: Self.listsWait)
            arrived()
        }

        // A borrowed shelf's classical marks belong to its owner. Its hearts are not read.
        // A heart on a borrowed record belongs to this account.
        guard shelf.isOwn else {
            await readClassical(shelf)
            return
        }

        await readMarks()
    }

    /// Decides what an empty result means. An empty array can mean the shelf is empty or that it
    /// could not be reached. Only the library knows which, so it is asked. See
    /// ``CloudLibrary/reached(_:)``.
    ///
    /// The first answer for the own shelf also lays it out again, so an own collection that holds
    /// no music gets its starter tracks (``ownShown(_:)``).
    private func settled(_ read: [CloudAlbum], of shelf: CloudShelf) async -> ReadStanding {
        let reached = await library.reached(shelf)

        // Checked after the `await`: the own shelf may have left the wall during it.
        if shelf.isOwn, viewing.isOwn, reached, !ownReached {
            ownReached = true
            if !starters.albums.isEmpty, ownAsRead.isEmpty {
                albums = ownShown(ownAsRead)
                redraw()
            }
        }

        guard read.isEmpty, !reached else { return .showing }
        return .trouble(Loc.get("Rpm_Library_Error"))
    }

    /// Whose collection is on the wall, or nil for the account's own.
    public var lender: String? {
        guard !viewing.isOwn else { return nil }
        return shelfRows.first { $0.shelf.ownerId == viewing.ownerId }?.name ?? Loc.get("Rpm_Share_Unknown")
    }

    // ── the marked songs ──

    /// Whether a song belongs to this account. A song on a borrowed shelf cannot be marked or
    /// filed, and neither can a starter track, which the cloud does not hold (``StarterTracks``).
    /// The check is made on the song itself, because the queue can still hold a borrowed record
    /// after the reader returns to their own wall.
    public func isTrackMine(_ track: CloudTrack) -> Bool {
        shelves.shelf(of: track.rpmId).isOwn && !StarterTracks.isStarter(track.rpmId)
    }

    public func isTrackMarked(_ track: CloudTrack?) -> Bool {
        guard let track else { return false }
        return library.marks.isMarked(track.rpmId)
    }

    /// Marks a song, or clears the mark. The change is shown before the network call and undone if
    /// the call fails. Returns whether the store accepted it. A starter track is not in the cloud,
    /// so it has no mark to keep, and nothing changes.
    @discardableResult
    public func mark(_ track: CloudTrack, _ on: Bool) async -> Bool {
        guard !StarterTracks.isStarter(track.rpmId) else { return false }
        let at = UtcTicks.now
        library.marks.note(track.rpmId, favorite: on, at: at)

        do {
            try await cloud.setFavorite(rpmId: track.rpmId, favorite: on, favoritedUtcTicks: at)
            return true
        } catch {
            library.marks.note(track.rpmId, favorite: !on, at: at)
            return false
        }
    }

    // ── the marked records ──

    public func isMarked(_ album: CloudAlbum) -> Bool { markKeys(of: album).contains(where: marks.contains) }

    /// Whether a record on a shelf is shown as works and movements. There is no default shelf,
    /// because on a borrowed shelf the answer comes from the owner.
    public func isClassical(_ album: CloudAlbum, on shelf: CloudShelf) -> Bool {
        classical.isClassical(album.tracks, on: shelf)
    }

    /// The keys a record's mark can be stored under, best first: the album hash that the desktop
    /// app writes, in each spelling.
    private func markKeys(of album: CloudAlbum) -> [String] {
        AlbumArtKey.spellings(.cover, for: album.tracks)
    }

    /// Marks a record, or clears the mark. The change is shown before the network call and undone
    /// if the call fails. A mark is stored under the best key. A clear removes it from every key it
    /// is stored under. A starter record is not in the cloud, so nothing changes for one.
    public func mark(_ album: CloudAlbum, _ on: Bool) async {
        guard !StarterTracks.isStarter(album) else { return }
        let spellings = markKeys(of: album)
        let keys = on ? Array(spellings.prefix(1)) : spellings.filter(marks.contains)

        for key in keys {
            set(key, on)

            do {
                try await cloud.putAlbumMark(albumKey: key, favorite: on,
                                             favoritedUtcTicks: UtcTicks.now)
            } catch {
                set(key, !on)
            }
        }
    }

    private func set(_ key: String, _ on: Bool) {
        if on { marks.insert(key) } else { marks.remove(key) }
    }

    /// This account's marks: the hearts, and the classical records on its own shelf. If the read
    /// fails, the marks already held are kept.
    private func readMarks() async {
        let era = marksEra
        guard let held = try? await cloud.albumMarks(.own), era == marksEra else { return }

        marks = Set(held.filter(\.favorite).map(\.albumKey))
        classical.file(held, for: .own)
    }

    /// A borrowed shelf's classical records, as its owner marked them.
    private func readClassical(_ shelf: CloudShelf) async {
        let era = marksEra
        guard let held = try? await cloud.albumMarks(shelf), era == marksEra else { return }

        classical.file(held, for: shelf)
    }
}
