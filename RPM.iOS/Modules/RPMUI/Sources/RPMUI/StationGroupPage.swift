import SwiftUI
import UIKit
import RPMSharedUI
import RPMKit
import RPMLibrary
import RPMRadio
import RPMDesign
import RPMArt

/// A station group's page (``StationGroup``), opened from Suggested by staff on the radio home
/// (``StaffPicks``), built like a record's page. From the top:
///
/// - **The banner**, drawn as home's banner cards are (``HomeBannerView``): the group's banner
///   picture whole across the top (``WholePicture``), the group's logo as the sleeve, the group's
///   name as the title, and under it the group's description in a kicker's small letters and how
///   many stations it has. The logo is the group's own logo picture, or else the logo of the
///   station the admin chose for it, or else the first station's
///   (``StationGroup/logoStation(of:)``). A tap on the card tunes in that station.
/// - **The bio**, centred and folded as the text about a record is (``CentredAboutText``).
/// - **The stations**, as rows of the tuner's list (``StationRow``): a tap tunes in, the heart
///   saves.
/// - **Elsewhere**: the group's links, one plate a line, as the desktop's track info shows its
///   links.
/// - **The other suggested groups**, as banner cards in a row, as a record's page shows Similar
///   albums.
///
/// The page is dressed in the banner's picture, as the radio home is (``BannerDress``). The Android
/// apps' `StationGroupPage`.
///
/// **On a phone on its side the page is laid out as a record's page is there** (``BesideColumn``):
/// the group's logo as the sleeve beside the back key, the name, the description and how many
/// stations it has under it, and the bio under them. It has no keys: a tap on a station tunes it
/// in. The stations, the links and the other groups are on the right. There is no banner card: the
/// banner picture, or the logo where there is none, is the page's ground.
public struct StationGroupPage: View {
    private let group: StationGroup

    /// The suggested groups to offer at the foot of the page (``StationRules/others(than:)``).
    private let others: [StationGroup]

    /// The saved stations the hearts show. See ``SavedStations``.
    private let saved: SavedStations

    private let covers: any CoverStore

    /// The uuid of the station playing, which the playing bars follow.
    private let tuned: String?

    /// A group's stations from the directory. See ``RadioShelves/stations(in:)``.
    private let stationsIn: (StationGroup) async -> [RadioStation]

    private let onTune: (RadioStation) -> Void
    private let onSave: (RadioStation) -> Void

    /// Opens another group's page.
    private let onOpenGroup: (StationGroup) -> Void
    private let onBack: () -> Void

    public init(group: StationGroup, others: [StationGroup], saved: SavedStations,
                covers: any CoverStore, tuned: String?,
                stationsIn: @escaping (StationGroup) async -> [RadioStation],
                onTune: @escaping (RadioStation) -> Void,
                onSave: @escaping (RadioStation) -> Void,
                onOpenGroup: @escaping (StationGroup) -> Void,
                onBack: @escaping () -> Void) {
        self.group = group
        self.others = others
        self.saved = saved
        self.covers = covers
        self.tuned = tuned
        self.stationsIn = stationsIn
        self.onTune = onTune
        self.onSave = onSave
        self.onOpenGroup = onOpenGroup
        self.onBack = onBack
    }

    /// What rpm hides and how it shows stations. A station the admin hid is left out of its group.
    @Environment(RadioState.self) private var radioState

    @Environment(\.openURL) private var openURL

    /// The look of the banner's card, for the page's ground. See ``BannerDress``.
    @State private var dress: BannerDress?

    /// The directory's answer for the group's stations, and the uuids it was asked for.
    @State private var read: GroupRead?

    /// The width of the page's column, for the bio's first layout (``CentredAboutText``).
    @State private var column: CGFloat = 0

    /// Whether the phone is on its side. See ``SideLayout``.
    @Environment(\.sideLayout) private var sideways

    /// The page's size on its side, for where its header stands. See ``SideBand``.
    @State private var besideRoom = BesideRoom()

    /// The page's ground on its side: the banner picture, or else the group's logo.
    @State private var groundPicture: UIImage?

    private struct GroupRead: Equatable {
        let asked: [String]
        let stations: [RadioStation]
    }

    /// How far the banner reaches up: the status bar and the row of the back key.
    @MainActor private var overhang: Double { RPMSafeArea.top + RPMLayout.backRow }

    /// Whether the directory has answered for this group.
    private var answered: Bool { read?.asked == group.stations }

    public var body: some View {
        let stations = answered ? radioState.rules.shown(read?.stations ?? []) : []

        ZStack {
            if sideways {
                ArtGround(picture: groundPicture.map { Image(uiImage: $0) },
                          showing: groundAddress?.absoluteString ?? "", dissolve: 0.45)

                besidePage(stations)
            } else {
                ArtGround(picture: dress?.picture, accent: dress?.accent,
                          showing: dress?.wearing ?? "", colours: dress?.colours ?? [],
                          dissolve: 0.45)

                page(stations)
            }
        }
        .task(id: group.stations) { [group] in
            let found = await stationsIn(group)
            guard !Task.isCancelled else { return }
            read = GroupRead(asked: group.stations, stations: found)
        }
        .task(id: sideways ? groundAddress : nil) {
            guard sideways, let address = groundAddress else { return }
            let found = await PictureCache.shared.image(address)
            guard !Task.isCancelled else { return }
            groundPicture = found
        }
    }

    /// The picture the page stands on when the phone is on its side.
    private var groundAddress: URL? { group.banner ?? group.logo }

    /// The upright page: the banner and the bio over the stations.
    private func page(_ stations: [RadioStation]) -> some View {
        DissolvingScroll(under: overhang) {
            VStack(alignment: .leading, spacing: 0) {
                banner(stations)

                about

                listed(stations)
            }
            .measuresWidth(into: $column)
            .padding(.bottom, RPMLayout.foot + 24)
        }
        // The banner starts at the top of the screen, behind the status bar, as the radio home's
        // does. The back key is placed over the page after this, so it keeps the safe area.
        .ignoresSafeArea(edges: .top)
        .rpmFloatingBack(backKey)
    }

    /// The page on its side: the group's column on the left and the stations on the right. Each
    /// scrolls on its own, and both start level under the back key. See ``Beside``.
    private func besidePage(_ stations: [RadioStation]) -> some View {
        let left = Beside.column(besideRoom.width)
        return HStack(spacing: 0) {
            DissolvingScroll(under: overhang) {
                besideHeader(stations, side: SideBand.of(besideRoom), left: left)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .frame(width: left)

            DissolvingScroll(under: overhang) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: overhang)

                    listed(stations)
                }
                .padding(.bottom, RPMLayout.foot + 24)
            }
            .ignoresSafeArea(edges: .top)
        }
        .measuresBeside(into: $besideRoom)
        .rpmFloatingBack(backKey)
    }

    private var backKey: RPMBackKey {
        RPMBackKey(label: Loc.get("AddMusic_Back")) {
            Haptics.pick()
            onBack()
        }
    }

    /// The stations, the links and the other groups: under the banner and the bio on the upright
    /// page, on the right of the page on its side.
    private func listed(_ stations: [RadioStation]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rows(stations)

            if !group.links.isEmpty {
                elsewhere
                    .padding(.top, 28)
            }

            if !others.isEmpty {
                othersRow
                    .padding(.top, 28)
            }
        }
    }

    // ── the page on its side ──

    /// The header on a phone on its side (``BesideColumn``): the group's logo as the sleeve, its
    /// words centred under it, and the bio under them, as wide as the column. No keys.
    private func besideHeader(_ stations: [RadioStation], side: SideBand, left: CGFloat) -> some View {
        let edge = Beside.sleeve(left)
        return BesideColumn(side: side, edge: edge) {
            GroupSleeve(group: group, lead: group.logoStation(of: stations), edge: edge)
            besideWords(count: stations.count)
        } keys: {
            EmptyView()
        } under: {
            besideUnder
        }
    }

    /// The group's name, centred under its logo, with the line about the group and how many
    /// stations it has.
    private func besideWords(count: Int) -> some View {
        VStack(spacing: 8) {
            Text(group.name)
                .font(RPMFont.displayBold(24))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(group.description ?? Loc.get("Radio_HomeStaffPicks"))
                .font(RPMFont.display(12))
                .tracking(1.5)
                .foregroundStyle(RPMInk.white(0xCC / 255))
                .multilineTextAlignment(.center)
                .lineLimit(3)

            Text(stationCount(count))
                .font(RPMFont.display(12))
                .foregroundStyle(RPMInk.white(0xE6 / 255))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(RPMInk.white(0x1F / 255)))
        }
    }

    /// What follows the words on a phone on its side: the bio, and a wait mark while the stations
    /// are read, in a column whose width the bio is laid out in.
    private var besideUnder: some View {
        VStack(spacing: 12) {
            if let bio = group.bio {
                bioText(bio, column: column)
                    .padding(.vertical, 12)
            }

            if !answered {
                RecordSpinner(diameter: 34)
            }
        }
        .frame(maxWidth: .infinity)
        .measuresWidth(into: $column)
    }

    // ── the banner ──

    /// The banner, or its room with a wait mark while the stations are read: the card needs one
    /// of them to tune in, and for its sleeve.
    @ViewBuilder
    private func banner(_ stations: [RadioStation]) -> some View {
        if let lead = group.logoStation(of: stations) {
            HomeBannerView(strip: [HomeFeature(kind: .radio, key: lead.uuid)],
                           albums: [:], lists: [:],
                           stations: [lead.uuid: lead],
                           covers: covers, backdrops: nil,
                           overhang: overhang,
                           onScreen: true,
                           onOpen: { _ in }, onOpenList: { _ in },
                           onTune: onTune,
                           onReady: {},
                           onDressed: { dress = $0 },
                           stationWords: { _ in words(count: stations.count) })
        } else {
            ZStack {
                if !answered {
                    RecordSpinner(diameter: 34)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: HomeBannerMetrics.height(above: overhang))
        }
    }

    /// The banner card's words. The name is the title. The description goes under it, in the
    /// kicker's letters; without one, the kicker over the name says why the group is shown.
    private func words(count: Int) -> HomeBannerView.StationWords {
        HomeBannerView.StationWords(kicker: group.description ?? Loc.get("Radio_HomeStaffPicks"),
                                    line: stationCount(count),
                                    picture: bannerPicture,
                                    title: group.name,
                                    kickerUnder: group.description != nil,
                                    sleeve: group.logo)
    }

    /// How many stations the group has.
    private func stationCount(_ count: Int) -> String {
        count == 1 ? Loc.get("Stats_StationsOne") : Loc.get("Stats_Stations", String(count))
    }

    /// The group's banner picture, drawn whole across the card.
    private var bannerPicture: HomeBannerView.StationPicture? {
        guard let address = group.banner else { return nil }
        return HomeBannerView.StationPicture(key: address.absoluteString + "|whole", whole: true) { _ in
            await PictureCache.shared.image(address)?.cgImage
        }
    }

    // ── the bio and the stations ──

    /// The bio, centred and folded, with "About the station" before it.
    @ViewBuilder
    private var about: some View {
        if let bio = group.bio {
            bioText(bio, column: max(0, column - 2 * RPMLayout.margin))
                .padding(.horizontal, RPMLayout.margin)
                .padding(.vertical, 18)
        }
    }

    /// The bio laid out in a column `column` points wide.
    private func bioText(_ bio: String, column: CGFloat) -> some View {
        CentredAboutText(article: EncyclopediaArticle(language: "", title: group.name, extract: bio,
                                                      url: "station-group:" + group.id),
                         column: column,
                         lead: Loc.get("Radio_GroupAbout"), capitalKeys: true, whole: true)
            .id(group.id)
    }

    private func rows(_ stations: [RadioStation]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(stations) { station in
                Button { onTune(station) } label: {
                    StationRow(station: station, playing: tuned.map { station.isFiled(as: $0) } ?? false,
                               saved: saved, onSave: onSave)
                }
                .buttonStyle(RowPress())
                // Pin it to the radio home's Quick selection, or save it.
                .stationHold(station)
            }
        }
    }

    // ── Elsewhere ──

    /// The group's links, one plate a line. Each plate has the link's name and, dimmer beside it,
    /// where it goes, so two links to one site can be told apart.
    private var elsewhere: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.get("TrackInfo_Elsewhere"))
                .font(RPMFont.display(19))

            VStack(spacing: 4) {
                ForEach(Array(group.links.enumerated()), id: \.offset) { at, link in
                    LinkPlate(name: linkName(link, at: at), address: link.shown) {
                        if let url = URL(string: link.url) { openURL(url) }
                    }
                }
            }
        }
        .padding(.horizontal, RPMLayout.margin)
    }

    /// What a link is called: the name the admin gave it, else its site's name (``LinkSite``). The
    /// first link to a site that is not known by name is the broadcaster's own site; any other is
    /// named by its host.
    private func linkName(_ link: StationLink, at: Int) -> String {
        if let name = link.name { return name }
        if let brand = link.site.brand { return brand }
        let own = group.links.firstIndex { $0.name == nil && $0.site == .other }
        return at == own ? Loc.get("TrackInfo_OfficialSite") : link.host
    }

    // ── the other groups ──

    /// The other suggested groups in a row under a heading, as a record's page shows Similar
    /// albums: each group's banner card as tall as the row's covers (``HomeRowView/art``), with its
    /// name and its description under it. A tap on a card opens its group's page.
    private var othersRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.get("Radio_GroupOthers"))
                .font(RPMFont.display(19))
                .padding(.horizontal, RPMLayout.margin)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(others) { other in
                        otherCard(other)
                    }
                }
                .padding(.horizontal, RPMLayout.margin)
            }
            .scrollClipDisabled()
        }
    }

    private func otherCard(_ other: StationGroup) -> some View {
        let tall = HomeRowView.art
        let wide = tall * GroupBanner.shape

        return VStack(alignment: .leading, spacing: 7) {
            GroupBanner(group: other) { onOpenGroup(other) }
                .frame(width: wide, height: tall)

            VStack(alignment: .leading, spacing: 1) {
                Text(other.name)
                    .font(RPMFont.text(12, weight: .medium))
                    .lineLimit(1)

                if let description = other.description {
                    Text(description)
                        .font(RPMFont.display(11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: wide, alignment: .leading)
    }
}

/// The group's logo as a record's sleeve, `edge` on a side, on a phone on its side: the group's own
/// logo picture, or else the logo of `lead`, the station the banner card would show, on its made
/// ground (``StationFace``). Drawn as the banner card's sleeve is.
private struct GroupSleeve: View {
    let group: StationGroup
    let lead: RadioStation?
    let edge: CGFloat

    /// The group's own logo, once read.
    @State private var logo: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)

        ZStack {
            Color.black.opacity(0x22 / 255)
            face
        }
        .frame(width: edge, height: edge)
        .clipShape(shape)
        .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
        .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
        .task(id: group.logo) {
            logo = group.logo.flatMap { PictureCache.shared.held($0) }
            guard logo == nil, let address = group.logo else { return }
            let found = await PictureCache.shared.image(address)
            guard !Task.isCancelled else { return }
            logo = found
        }
    }

    @ViewBuilder
    private var face: some View {
        if group.logo != nil {
            mark
            if let logo {
                Image(uiImage: logo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        } else if let lead {
            // The logo kept in from the edge by the share the banner's sleeve keeps it (14 of 124).
            StationFace(station: lead, edge: edge, inset: edge * 14 / 124, onWearing: { _ in }) {
                mark
            }
        } else {
            mark
        }
    }

    private var mark: some View {
        Text(Glyph.radio)
            .font(RPMFont.icon(52))
            .foregroundStyle(RPMInk.white(0x3A / 255))
    }
}

/// One link: a plate the width of the page, a little lighter while it is pressed, as the desktop's
/// link buttons are (`InkPlate`, `InkPlateLit`, a 6 corner). Taller than the desktop's, so a finger
/// finds it.
private struct LinkPlate: View {
    let name: String
    let address: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text(name)
                    .font(RPMFont.text(13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .layoutPriority(1)

                Text(address)
                    .font(RPMFont.text(13))
                    .foregroundStyle(RPMInk.white(0x99 / 255))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlatePress())
        .accessibilityHint(address)
    }
}

/// The link plate's face: white at a low opacity, lighter while pressed.
private struct PlatePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? RPMInk.white(0x2E / 255) : RPMInk.white(0x18 / 255))
            }
    }
}
