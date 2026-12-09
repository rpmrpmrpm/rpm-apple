import SwiftUI
import RPMSharedUI
import RPMKit
import RPMLibrary
import RPMRadio
import RPMSession
import RPMDesign
import RPMArt

/// The radio tab's first page, built like home (``HomePage``). From the top:
///
/// - **The banner** (``RadioHomePicks/banner(heard:staff:others:othersWhy:most:dressed:)``): two of
///   the stations heard most ("On repeat"), two of the stations the staff suggest, a different two
///   each day (``RadioHomePicks/staff(_:day:)``), and for the rest stations suggested from the
///   person's taste, one of each in turn. While there is no taste to go by, the local stations
///   stand in for the suggestions. From each of these, the stations with a card picture of their
///   own are taken first, from anywhere in the list, and those that also have a description from
///   the admin before the others; they also come first on the banner. Each card shows its card
///   picture, or else stands on its station's room, as home's radio card does. It says why the
///   station is there, and under the name the station's description, or else its genre and
///   country.
/// - **Quick selection**, drawn as home's is
///   (``RadioHomePicks/quick(pinned:saved:suggested:most:savedMost:)``): the stations the person
///   pinned, then the three saved stations they hear most, then the rest of the suggestions from
///   their taste: the genres they listen to, from their own country, with a station from another
///   country after every two (``RadioHomePicks/suggested(home:abroad:country:known:most:)``). A
///   long press on any station pins it here (``Holds``).
/// - **A row of the saved stations**: every one of them, the one saved or heard most recently
///   first (``RadioHomePicks/savedRow(_:savedAt:heard:)``), drawn as the local stations are. Left
///   out while there are none.
/// - **Suggested by staff**: one of the groups of stations the admin marked as a suggestion, a
///   different one on each launch of the app (``RadioHomePicks/staffGroup(_:launch:)``), as a
///   glass card with the group's banner picture and a row of its stations over the foot of the
///   card (``StaffPicks``). Left out while there are none.
/// - **A row of local stations**: the most played stations of the listener's country. Left out
///   when the directory has none for that country: the stations read then are the world's, and the
///   last row already shows those.
/// - **A row of the world's most played stations**, without the local ones.
///
/// The round key on the title's line opens the tuner: the dial, the search and the full list of
/// stations (``RadioPage``).
///
/// The page is dressed in the front card's colours, as home is (``BannerDress``).
///
/// It draws what it is given and reads nothing itself, except a genre's stations for the
/// suggestions (`stationsOf`) and a suggested group's stations (`stationsIn`).
public struct RadioHome: View {
    /// The stations heard on every device, the most heard first.
    private let heard: [RadioStation]

    /// The same stations with when each was last heard. See ``RadioShelves/heardRows``.
    private let heardRows: [RadioListens.Listen]

    /// The local stations as last read. See ``RadioShelves/Local``.
    private let local: RadioShelves.Local

    /// The world's most played stations.
    private let popular: [RadioStation]

    /// The listener's own saved stations, or a shared collection's owner's. Both are listed on
    /// Quick selection.
    private let saved: SavedStations

    /// When each of the listener's own saved stations was saved (``RadioFavorites/savedAt``). A
    /// shared collection's stations go by when they were heard alone.
    private let savedAt: [String: Int64]

    private let covers: any CoverStore

    /// Whether this page is the one showing: the banner turns only then. See
    /// ``HomeBannerView``.
    private let onScreen: Bool

    /// This launch of the app, counted from 1: it decides which suggested group is shown
    /// (``RadioHomePicks/staffGroup(_:launch:)``).
    private let launch: Int

    /// The directory's most played stations of one genre, in one country or, with nil, in the
    /// world, for the suggestions. See ``RadioShelves/stations(of:country:)``.
    private let stationsOf: (String, String?) async -> [RadioStation]

    /// A group's stations from the directory. See ``RadioShelves/stations(in:)``.
    private let stationsIn: (StationGroup) async -> [RadioStation]

    private let onTune: (RadioStation) -> Void
    private let onOpenTuner: () -> Void

    /// Opens a suggested group's page (``StationGroupPage``).
    private let onOpenGroup: (StationGroup) -> Void

    public init(heard: [RadioStation], heardRows: [RadioListens.Listen], local: RadioShelves.Local,
                popular: [RadioStation], saved: SavedStations, savedAt: [String: Int64],
                covers: any CoverStore, onScreen: Bool, launch: Int,
                stationsOf: @escaping (String, String?) async -> [RadioStation],
                stationsIn: @escaping (StationGroup) async -> [RadioStation],
                onTune: @escaping (RadioStation) -> Void,
                onOpenTuner: @escaping () -> Void,
                onOpenGroup: @escaping (StationGroup) -> Void) {
        self.heard = heard
        self.heardRows = heardRows
        self.local = local
        self.popular = popular
        self.saved = saved
        self.savedAt = savedAt
        self.covers = covers
        self.onScreen = onScreen
        self.launch = launch
        self.stationsOf = stationsOf
        self.stationsIn = stationsIn
        self.onTune = onTune
        self.onOpenTuner = onOpenTuner
        self.onOpenGroup = onOpenGroup
    }

    /// What rpm hides and how it shows stations. Every list is drawn through these rules.
    @Environment(RadioState.self) private var radioState

    /// The stations the person pinned. See ``Holds``.
    @Environment(Holds.self) private var holds: Holds?

    /// The measured height of the heading. The heading writes it and the banner reads it.
    @State private var headingHeight: CGFloat = 0

    /// The look of the card in front of the banner, for the page's ground. See ``BannerDress``.
    @State private var dress: BannerDress?

    /// The directory's answers for the genres of the person's taste.
    @State private var answers = Answers(ask: nil, home: [], abroad: [])

    /// The directory's answers for the suggested groups' stations.
    @State private var groupAnswers = GroupAnswers(groups: [], stations: [])

    /// What the suggestions are asked for: the genres of the person's taste, and the listener's
    /// country. `countryRead` is false until the local stations have been read, which tells the
    /// country, or tells that it is not known.
    private struct AnswersAsk: Hashable {
        let genres: [String]
        let country: String?
        let countryRead: Bool
    }

    /// One list of stations for each genre in the listener's country (`home`) and in the world
    /// (`abroad`), and what they answer. Kept together, so the answers for one taste are never read
    /// as the answers for another.
    private struct Answers: Equatable {
        let ask: AnswersAsk?
        let home: [[RadioStation]]
        let abroad: [[RadioStation]]
    }

    /// Each suggested group's stations as the directory lists them, and the groups they answer.
    private struct GroupAnswers: Equatable {
        let groups: [StationGroup]
        let stations: [[RadioStation]]
    }

    /// How many local stations the row under Quick selection shows.
    static let localRow = 20

    /// How many of the world's most played stations the last row shows.
    static let popularRow = 20

    /// How many times the suggestions' genres are asked for while an answer is empty, and how long
    /// apart. A failed read is not kept, so it is read again; an empty one is kept and costs nothing.
    static let answerTries = 3
    static let answerRetry: Duration = .seconds(10)

    /// One suggested group and its stations as they are shown.
    struct StaffPick {
        let group: StationGroup
        let stations: [RadioStation]
    }

    /// Everything the page draws, worked out once per body.
    private struct Shown {
        /// Every saved station, the one saved or heard most recently first.
        let saved: [RadioStation]
        let local: [RadioStation]
        let popular: [RadioStation]
        let banner: [StationPick]
        let quick: [StationPick]

        /// The one suggested group shown on this launch, or nil.
        let staffPick: StaffPick?

        /// What the suggestions are asked for.
        let ask: AnswersAsk

        /// The groups the admin marked as suggestions, whose stations are read.
        let suggestions: [StationGroup]

        /// Why each station on the banner is there, by uuid.
        let why: [String: StationWhy]
    }

    private func workOut(_ rules: StationRules) -> Shown {
        // The local stations are read for the listener's country. When it has none, the world's
        // stations are read instead: they are not local, and they stand in for the world's row
        // until that row has been read.
        var nearby: [RadioStation] = []
        var world: [RadioStation] = []
        var country: String?
        if case .read(let stations, let code) = local {
            country = code
            if code != nil { nearby = stations } else { world = stations }
        }

        let localShown = Array(rules.shown(nearby).prefix(Self.localRow))
        let heardShown = rules.shown(heard)
        let pinned = rules.shown(holds?.pinnedStations ?? [])
        let savedShown = rules.shown(saved.stations)
        // The times saved are this person's own: another account's stations, on a shared
        // collection, go by the listens alone.
        let savedRow = RadioHomePicks.savedRow(savedShown, savedAt: saved.mayChange ? savedAt : [:],
                                               heard: heardRows)

        // The person's own stations, the pinned and saved ones first: they decide a tie between
        // two genres.
        let theirs = pinned + savedShown + Array(heardShown.prefix(RadioHomePicks.tasteFrom))
        let genres = RadioHomePicks.taste(theirs)
        let popularShown = Array(RadioHomePicks.without(rules.shown(popular.isEmpty ? world : popular),
                                                        localShown)
                                     .prefix(Self.popularRow))

        // Asked once the country is known, or known to be unknown, so the first suggestions are
        // not all from abroad.
        let ask = AnswersAsk(genres: genres, country: country, countryRead: local != .notRead)
        let forYou = forYouStations(ask: ask, rules: rules, theirs: theirs, local: localShown,
                                    popular: popularShown)

        let suggested = rules.suggestedGroups
        let picks = staffPicks(suggested, rules: rules)
        let staffStations = RadioHomePicks.staff(picks.map(\.stations), day: Self.today())

        // The stations with a card picture of their own first, those that also have a description
        // from the admin before the others: their cards are the best looking ones. Until there is
        // a taste to go by and its answers are in, the local stations fill the banner's last places.
        let byTaste = !genres.isEmpty && !forYou.isEmpty
        let banner = RadioHomePicks.banner(heard: heardShown, staff: staffStations,
                                           others: byTaste ? forYou : localShown,
                                           othersWhy: byTaste ? .forYou : .local) { station in
            Self.dressed(station, rules)
        }

        // The quick selection does not repeat the banner's suggestions.
        let savedQuick = RadioHomePicks.mostHeard(savedShown, heard: heardRows)
        let quick = RadioHomePicks.quick(pinned: pinned, saved: savedQuick,
                                         suggested: RadioHomePicks.without(forYou, banner.map(\.station)))

        return Shown(saved: savedRow, local: localShown, popular: popularShown, banner: banner,
                     quick: quick,
                     staffPick: RadioHomePicks.staffGroup(picks, launch: launch),
                     ask: ask, suggestions: suggested,
                     why: Dictionary(banner.map { ($0.station.uuid, $0.why) },
                                     uniquingKeysWith: { first, _ in first }))
    }

    /// Every suggestion from the person's taste, for the banner and the quick selection. With no
    /// genres yet, the local stations and the world's stand in for the directory's answers. All of
    /// them: the banner looks through them all for stations with a card picture, and the quick
    /// selection takes as many of the rest as it has room for.
    private func forYouStations(ask: AnswersAsk, rules: StationRules, theirs: [RadioStation],
                                local: [RadioStation], popular: [RadioStation]) -> [RadioStation] {
        if ask.genres.isEmpty {
            return RadioHomePicks.suggested(home: [local], abroad: [popular], country: ask.country,
                                            known: theirs, most: .max)
        }
        guard answers.ask == ask else { return [] }
        return RadioHomePicks.suggested(home: answers.home.map { rules.shown($0) },
                                        abroad: answers.abroad.map { rules.shown($0) },
                                        country: ask.country, known: theirs, most: .max)
    }

    /// The suggested groups with their stations as they are shown, in the admin's order. A station
    /// the admin hid is left out, and a group with no station left is left out too.
    private func staffPicks(_ suggestions: [StationGroup], rules: StationRules) -> [StaffPick] {
        guard groupAnswers.groups == suggestions else { return [] }
        return zip(suggestions, groupAnswers.stations)
            .map { StaffPick(group: $0.0, stations: rules.shown($0.1)) }
            .filter { !$0.stations.isEmpty }
    }

    /// How good a station's card looks: 2 with a card picture and a description from the admin,
    /// 1 with a card picture alone, 0 with neither. See
    /// ``RadioHomePicks/banner(heard:staff:others:othersWhy:most:dressed:)``.
    private static func dressed(_ station: RadioStation, _ rules: StationRules) -> Int {
        guard rules.cards.has(station) else { return 0 }
        return station.edit?.description == nil ? 1 : 2
    }

    /// The days since 1970 in the phone's own time zone, so the staff's stations on the banner
    /// change at the listener's midnight.
    private static func today() -> Int {
        let seconds = Date().timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT())
        return Int((seconds / 86_400).rounded(.down))
    }

    /// What a banner card says over the station's name: why it is there.
    private static func kicker(_ why: StationWhy?) -> String {
        switch why ?? .heard {
        case .local: Loc.get("Radio_HomeNearYou")
        case .staff: Loc.get("Radio_HomeStaffPicks")
        case .forYou: Loc.get("Radio_HomeForYou")
        default: Loc.get("Radio_HomeOnRepeat")
        }
    }

    public var body: some View {
        let shown = workOut(radioState.rules)

        ZStack {
            // The front card's colours, under the whole page, as home's ground takes them. The
            // app's own ground until a card has dressed the page.
            ArtGround(picture: dress?.picture, accent: dress?.accent,
                      showing: dress?.wearing ?? "", colours: dress?.colours ?? [],
                      dissolve: 0.45)

            page(shown)
                .onPreferenceChange(HeadingHeight.self) { headingHeight = $0 }
        }
        // The stations of each genre of the person's taste, in the listener's country and in the
        // world, asked again when the taste or the country changes. Each answer is kept 30 minutes
        // by ``RadioShelves``.
        .task(id: shown.ask) { [ask = shown.ask] in await readAnswers(ask) }
        // The stations of each suggested group, asked again when the groups change.
        .task(id: shown.suggestions) { [groups = shown.suggestions] in await readGroups(groups) }
    }

    /// Reads the directory's answers for `ask`, and asks again for an empty answer, up to
    /// ``answerTries`` times.
    private func readAnswers(_ ask: AnswersAsk) async {
        guard ask.countryRead, !ask.genres.isEmpty else { return }
        for tried in 0..<Self.answerTries {
            if tried > 0 {
                try? await Task.sleep(for: Self.answerRetry)
            }
            guard !Task.isCancelled else { return }
            var home: [[RadioStation]] = []
            var abroad: [[RadioStation]] = []
            for genre in ask.genres {
                let own: [RadioStation]
                if let country = ask.country {
                    own = await stationsOf(genre, country)
                } else {
                    own = []
                }
                let everywhere = await stationsOf(genre, nil)
                guard !Task.isCancelled else { return }
                home.append(own)
                abroad.append(everywhere)
            }
            answers = Answers(ask: ask, home: home, abroad: abroad)
            if !(home + abroad).contains(where: { $0.isEmpty }) { return }
        }
    }

    /// Reads each suggested group's stations.
    private func readGroups(_ groups: [StationGroup]) async {
        var found: [[RadioStation]] = []
        for group in groups {
            let stations = await stationsIn(group)
            guard !Task.isCancelled else { return }
            found.append(stations)
        }
        groupAnswers = GroupAnswers(groups: groups, stations: found)
    }

    /// How far the banner reaches up: the heading plus the strip the phone keeps for its own
    /// icons. Zero until the heading has been measured, as on home.
    @MainActor private var overhang: Double {
        guard headingHeight > 0 else { return 0 }
        return headingHeight + RPMSafeArea.top
    }

    /// The heading is drawn over the scroll and not above it, and the banner runs up behind it,
    /// as on home. See `HomePage.open`.
    private func page(_ shown: Shown) -> some View {
        DissolvingScroll(under: RPMSafeArea.top + headingHeight) {
            // Not a lazy stack, for the reason given on home: a lazy stack does not know the
            // height of what it has not built, and the page would jump. Each row is lazy inside.
            VStack(alignment: .leading, spacing: 26) {
                banner(shown)

                quickSelection(shown.quick)

                shelves(shown)

                if shown.local.isEmpty && shown.popular.isEmpty {
                    waiting
                }
            }
            .padding(.bottom, RPMLayout.foot)
        }
        // The shade under the status bar and the title, as on home. Only over a banner.
        .overlay(alignment: .top) {
            if !shown.banner.isEmpty {
                HomeFeatureCard.topShade
                    .frame(maxWidth: .infinity)
                    .frame(height: HomeFeatureCard.topFade)
                    .allowsHitTesting(false)
            }
        }
        // Over the scroll and fixed while the page scrolls. It lets touches through to the
        // banner under it.
        .overlay(alignment: .top) {
            heading
                .background {
                    GeometryReader { box in
                        Color.clear.preference(key: HeadingHeight.self, value: box.size.height)
                    }
                }
                // Measured first and padded after, as on home: the overhang adds the status bar.
                .padding(.top, RPMSafeArea.top)
                .allowsHitTesting(false)
        }
        // Where home has its collections key: on the title's line, 16 from the edge.
        .overlay(alignment: .topTrailing) { tunerKey }
        // The scroll starts at the top of the screen, because the banner fills the strip under
        // the status bar. The heading keeps its own safe area.
        .ignoresSafeArea(edges: .top)
    }

    /// The rows under Quick selection: the saved stations, the staff's suggestion, the local
    /// stations and the world's.
    @ViewBuilder
    private func shelves(_ shown: Shown) -> some View {
        if !shown.saved.isEmpty {
            StationShelf(heading: Loc.get("Radio_HomeSavedStations"), stations: shown.saved,
                         onTune: onTune)
        }

        if let pick = shown.staffPick {
            StaffPicks(group: pick.group, stations: pick.stations, onTune: onTune,
                       onOpenGroup: onOpenGroup)
        }

        if !shown.local.isEmpty {
            StationShelf(heading: Loc.get("Radio_HomeLocal"), stations: shown.local,
                         onTune: onTune)
        }

        if !shown.popular.isEmpty {
            StationShelf(heading: Loc.get("Radio_HomePopular"), stations: shown.popular,
                         onTune: onTune)
        }
    }

    /// The banner, or the room it would take when there is no card yet.
    @ViewBuilder
    private func banner(_ shown: Shown) -> some View {
        if !shown.banner.isEmpty {
            HomeBannerView(strip: shown.banner.map { HomeFeature(kind: .radio, key: $0.station.uuid) },
                           albums: [:], lists: [:],
                           stations: Dictionary(shown.banner.map { ($0.station.uuid, $0.station) },
                                                uniquingKeysWith: { first, _ in first }),
                           covers: covers, backdrops: nil,
                           overhang: overhang,
                           onScreen: onScreen,
                           onOpen: { _ in }, onOpenList: { _ in },
                           onTune: onTune,
                           // Nothing waits for this page's first card: the launch waits for home.
                           onReady: {},
                           onDressed: { dress = $0 },
                           stationWords: { station in
                               HomeBannerView.StationWords.card(
                                   station, kicker: Self.kicker(shown.why[station.uuid]),
                                   state: radioState)
                           })
        } else {
            // Nothing runs up behind the heading, so this takes the room the banner would take.
            Color.clear.frame(height: headingHeight + RPMSafeArea.top)
        }
    }

    /// The page's title, with the same font, insets and line as every other page's title.
    private var heading: some View {
        PageTitle(Loc.get("Rpm_Tab_Radio"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, RPMLayout.margin)
            .padding(.trailing, 16)
            .padding(.bottom, 10)
    }

    /// The round glass key that opens the tuner.
    private var tunerKey: some View {
        Button {
            Haptics.pick()
            onOpenTuner()
        } label: {
            Text(Glyph.tuner)
                .font(RPMFont.icon(15))
                .foregroundStyle(RPMInk.white(0xB8 / 255))
        }
        .buttonStyle(RPMGlassKey(edge: 40))
        .accessibilityLabel(Loc.get("Radio_HomeTuner"))
        .padding(.top, RPMSafeArea.top + 4)
        .padding(.trailing, 16)
    }

    /// Quick selection, drawn as home's is: lines in panels of four, from the top down, swiped one
    /// panel at a time with the edge of the next panel showing. While it has nothing, a line says
    /// how to pin a station.
    private func quickSelection(_ picks: [StationPick]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.get("Home_QuickPicks"))
                .font(RPMFont.display(19))
                .feathered()
                .frame(height: 34)
                .padding(.horizontal, RPMLayout.margin)

            if picks.isEmpty {
                Text(Loc.get("Radio_HomeQuickEmpty"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, RPMLayout.margin)
            } else {
                StationPanels(picks: picks, onTune: onTune)
            }
        }
    }

    /// Shown while there is no row of stations: a spinner while the directory is asked, or why
    /// there is nothing when it did not answer.
    @ViewBuilder
    private var waiting: some View {
        if local == .unavailable {
            Text(Loc.get("Radio_DirectoryDown"))
                .font(RPMFont.display(12))
                .foregroundStyle(RPMInk.white(0xAA / 255))
                .padding(.horizontal, RPMLayout.margin)
        } else {
            RecordSpinner(diameter: 34)
                .frame(maxWidth: .infinity)
        }
    }

    /// Example: "Jazz · Netherlands". The station's first genre and its country, either of them,
    /// or nil with neither.
    static func shortLine(_ station: RadioStation) -> String? {
        let genre = station.shownTags.lazy.compactMap { RadioGenres.names($0).first }.first
        let place = RadioCountries.short(station.country, station.countryCode)
        let parts = [genre, place.isEmpty ? nil : place].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  \u{b7}  ")
    }

    /// The height of the heading, measured, because it can be two lines at the person's own text
    /// size. See `HomePage.HeadingHeight`.
    private struct HeadingHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }
}

/// Quick selection's panels on the radio home, laid out as home's (``HomePicksRow``): each panel
/// one screen width less the visible edge of the next, snapping to a panel when a swipe ends.
private struct StationPanels: View {
    let picks: [StationPick]
    let onTune: (RadioStation) -> Void

    /// The height of one line, as on home.
    private static let lineHeight: Double = 60

    /// How much of the next panel shows at the right-hand edge, as on home.
    private static let peek: Double = 32

    /// The space between two panels, as on home.
    private static let panelsApart: Double = 16

    var body: some View {
        let panels = RadioHomePicks.inPanels(picks)
        let lines = panels.map(\.count).max() ?? 0

        return GeometryReader { box in
            // No wider than ``SideLayout/panelMost``: on a phone on its side two panels stand side
            // by side.
            let strip = PanelStrip(screen: box.size.width, margin: RPMLayout.margin,
                                   peek: Self.peek, panels: panels.count, most: SideLayout.panelMost)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Self.panelsApart) {
                    ForEach(Array(panels.enumerated()), id: \.offset) { _, panel in
                        VStack(spacing: 0) {
                            ForEach(panel) { pick in line(pick) }
                        }
                        .frame(width: strip.width, alignment: .top)
                    }
                }
                .scrollTargetLayout()
            }
            // Margins on the content, so a panel snaps to the page's margin. See ``PanelStrip``.
            .contentMargins(.leading, strip.leading, for: .scrollContent)
            .contentMargins(.trailing, strip.trailing, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
        .frame(height: Double(lines) * Self.lineHeight)
    }

    /// One line: the station's logo with the playing mark on it, its name, and why it is there
    /// with its country.
    private func line(_ pick: StationPick) -> some View {
        Button { onTune(pick.station) } label: {
            HStack(spacing: 12) {
                // The bars in a dark circle on the logo while the station plays, as on home's
                // Quick selection. See ``StationCoverMark``.
                StationSquare(station: pick.station, edge: HomePicksRow.art, inset: 4, mark: 15)
                    .overlay { StationCoverMark(station: pick.station, edge: HomePicksRow.art) }

                VStack(alignment: .leading, spacing: 1) {
                    // The AD mark right after the name, as on the radio page's rows.
                    HStack(spacing: 6) {
                        Text(pick.station.display)
                            .font(RPMFont.text(14, weight: .medium))
                            .lineLimit(1)

                        if pick.station.carriesAds {
                            AdsBadge().layoutPriority(1)
                        }
                    }

                    Text(Self.kindLine(pick))
                        .font(RPMFont.display(12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .feathered()

                Spacer(minLength: 0)
            }
            .frame(height: Self.lineHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Unpin it, or save it.
        .stationHold(pick.station)
    }

    /// Why the station is here, then its country: "Pinned • Netherlands". The kind alone when the
    /// station files no country.
    private static func kindLine(_ pick: StationPick) -> String {
        let kind: String
        switch pick.why {
        case .pinned: kind = Loc.get("Radio_HomePinned")
        case .saved: kind = Loc.get("Radio_HomeSaved")
        case .heard, .local, .staff, .forYou: kind = Loc.get("Radio_HomeForYou")
        }
        let place = RadioCountries.short(pick.station.country, pick.station.countryCode)
        return place.isEmpty ? kind : Loc.get("Home_QuickKindJoin", kind, place)
    }
}

/// A row of stations under a heading, scrolled sideways, at the size of home's rows of records
/// (``HomeRowView``).
private struct StationShelf: View {
    let heading: String
    let stations: [RadioStation]
    let onTune: (RadioStation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(RPMFont.display(19))
                .padding(.horizontal, RPMLayout.margin)

            StationShelfRow(stations: stations, onTune: onTune)
        }
    }
}

/// The stations of a shelf, scrolled sideways: each one's logo at the size of home's records
/// (``HomeRowView/art``), with its name and its genre and country under it. A tap tunes in, a long
/// press opens the station's menu (``Holds``). Suggested by staff lays it over the foot of its
/// card (``StaffPicks``).
struct StationShelfRow: View {
    let stations: [RadioStation]
    let onTune: (RadioStation) -> Void

    /// Whether each logo's square has the page's ground under it. Off on the page's ground; on
    /// where the row lies over a picture, so the picture does not show through a logo with gaps.
    var opaque = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(stations) { station in
                    Button { onTune(station) } label: { tile(station) }
                        .buttonStyle(.plain)
                        // Pin it to Quick selection, or save it.
                        .stationHold(station)
                }
            }
            .padding(.horizontal, RPMLayout.margin)
        }
        // The row scrolls sideways inside a page that scrolls down. Clipping is disabled so
        // that the tiles are not cut off at the row's bounds.
        .scrollClipDisabled()
    }

    private func tile(_ station: RadioStation) -> some View {
        let well = RoundedRectangle(cornerRadius: CoverCorner.radius(HomeRowView.art), style: .continuous)

        return VStack(alignment: .leading, spacing: 7) {
            StationSquare(station: station, edge: HomeRowView.art, inset: 16, mark: 30)
                .background(well.fill(opaque ? RPMInk.ground : Color.clear))
                .adsCorner(station.carriesAds)
                .overlay { well.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }

            VStack(alignment: .leading, spacing: 1) {
                Text(station.display)
                    .font(RPMFont.text(12, weight: .medium))
                    .lineLimit(1)

                if let line = RadioHome.shortLine(station) {
                    Text(line)
                        .font(RPMFont.display(11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: HomeRowView.art, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A station's logo in the square that a cover uses, on a dark ground so that both a transparent
/// logo and a white square look right. The radio mark when the station has no logo. The tuner's
/// wall of stations draws the same square (``RadioPage``).
struct StationSquare: View {
    let station: RadioStation
    let edge: CGFloat
    let inset: CGFloat

    /// The size of the radio mark drawn when there is no logo.
    let mark: CGFloat

    var body: some View {
        let well = RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)

        return ZStack {
            well.fill(Color.black.opacity(0x22 / 255))

            StationFace(station: station, edge: edge, inset: inset, onWearing: { _ in }) {
                Text(Glyph.radio)
                    .font(RPMFont.icon(mark))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
        .frame(width: edge, height: edge)
        .clipShape(well)
    }
}
