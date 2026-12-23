import SwiftUI
import RPMSharedUI
import RPMKit
import RPMLibrary
import RPMRadio

// A recommendation as the cards draw it: what it is ("Recommends a song"), the cover or logo, and the names. The
// Favourites tab draws its rows with the same views, and a tap on either does the same (``RecommendedTap``).

extension RPMRecommend {
    /// A song of the reader's collection. Nil for a song with no title.
    public static func of(_ track: CloudTrack, on album: CloudAlbum? = nil) -> RPMRecommend? {
        let title = (track.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return .song(RPMSong(artist: track.artist ?? album?.artist ?? "", title: title,
                             album: track.album ?? album?.album ?? "", albumId: nil))
    }

    /// A record of the reader's collection, by its album artist and title. Nil for a record with no title.
    public static func of(_ album: CloudAlbum) -> RPMRecommend? {
        guard !album.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let year = album.tracks.lazy.compactMap { $0.tags?.year }.first { $0 > 0 } ?? 0
        return .album(RPMAlbumRef(artist: album.artist, title: album.album, year: year))
    }

    /// A station, as the saved stations send it.
    public static func of(_ station: RadioStation) -> RPMRecommend {
        .station(CloudListenedStation(of: station))
    }

    /// The line over the item: "Recommends a song".
    var kicker: String {
        switch self {
        case .song: Loc.get("Rpm_Profile_RecommendsSong")
        case .album: Loc.get("Rpm_Profile_RecommendsAlbum")
        case .station: Loc.get("Rpm_Profile_RecommendsStation")
        }
    }

    /// The first line of the row: the song's, the record's or the station's name.
    var title: String {
        switch self {
        case .song(let song): song.title
        case .album(let album): album.title
        case .station(let station): station.name
        }
    }

    /// The lines under the name: the artist and the record, the artist and the year, or the country.
    var lines: [String] {
        let all: [String] = switch self {
        case .song(let song): [song.artist, song.album]
        case .album(let album): [album.artist, album.year > 0 ? String(album.year) : ""]
        case .station(let station): [station.country ?? ""]
        }
        return all.filter { !$0.isEmpty }
    }

    /// The artist and the record a cover is looked up by; nil for a station, which has a logo, and for a song with no
    /// record.
    var coverNames: (artist: String, album: String)? {
        switch self {
        case .song(let song):
            if song.album.isEmpty { return nil }
            return (artist: song.artist, album: song.album)
        case .album(let album):
            return (artist: album.artist, album: album.title)
        case .station:
            return nil
        }
    }
}

/// The item of a recommendation in a card: what it is, over its row.
struct RecommendBlock: View {
    let item: RPMRecommend

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(Glyph.bullhorn).font(RPMFont.icon(10))
                Text(item.kicker).font(RPMFont.display(12)).lineLimit(1)
            }
            .foregroundStyle(RPMInk.white(0xAA / 255))

            RecommendItemRow(item: item, edge: 56)
                .padding(8)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RPMInk.white(0x0E / 255))
                }
        }
    }
}

/// A song, a record or a station in a row: its cover or logo, its name and the lines under it. A tap does what
/// ``RecommendedTap`` finds; when it finds nothing the row has no press state.
struct RecommendItemRow: View {
    let item: RPMRecommend
    var edge: CGFloat = 48

    @Environment(\.recommendedTap) private var tap

    /// What a tap does, found once for the item: finding it walks the reader's collection.
    @State private var action: (() -> Void)?

    var body: some View {
        Group {
            if let action {
                Button(action: action) { face }
                    .buttonStyle(.plain)
            } else {
                face
            }
        }
        .task(id: item.key) { action = tap?(item) }
    }

    private var face: some View {
        HStack(spacing: 12) {
            ItemPicture(item: item, edge: edge)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(RPMFont.text(14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                ForEach(Array(item.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(RPMFont.display(12))
                        .foregroundStyle(RPMInk.white(0xAA / 255))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// A record in a tile: its cover over its title, and the artist and the year. The Favourites tab's records.
struct RecommendTile: View {
    let item: RPMRecommend
    var edge: CGFloat = 120

    @Environment(\.recommendedTap) private var tap
    @State private var action: (() -> Void)?

    var body: some View {
        Group {
            if let action {
                Button(action: action) { face }
                    .buttonStyle(.plain)
            } else {
                face
            }
        }
        .task(id: item.key) { action = tap?(item) }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 4) {
            ItemPicture(item: item, edge: edge)
            Text(item.title)
                .font(RPMFont.text(13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(item.lines.joined(separator: " · "))
                .font(RPMFont.display(11))
                .foregroundStyle(RPMInk.white(0xAA / 255))
                .lineLimit(1)
        }
        .frame(width: edge, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The cover of a song's record or of a record, found by ``EnvironmentValues/albumCover``, or a station's logo. The
/// record mark, or the radio mark, shows while it is found and when there is none.
///
/// **A station's logo is its ``StationFace``, as on the Radio page.** That asks rpm's own copy of the logo first and the
/// directory's addresses after it. The `favicon` stored with a recommendation is only the directory's address at the
/// time it was sent, and it is empty for many stations that rpm has a logo for.
struct ItemPicture: View {
    let item: RPMRecommend
    let edge: CGFloat

    @Environment(\.albumCover) private var albumCover
    @State private var image: Image?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: edge > 80 ? 10 : 6, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(0x22 / 255))
            if let station {
                StationFace(station: station, edge: edge, inset: edge * 0.1, onWearing: { _ in }) { markView }
            } else {
                markView
                if let image {
                    image.resizable().scaledToFill()
                }
            }
        }
        .frame(width: edge, height: edge)
        .clipShape(shape)
        .overlay { shape.strokeBorder(RPMInk.glassEdge, lineWidth: 1) }
        .task(id: item.key) {
            guard let names = item.coverNames, let albumCover else { return }
            image = await albumCover(names.artist, names.album, edge)
        }
        .accessibilityHidden(true)
    }

    /// The record mark, or the radio mark for a station.
    private var markView: some View {
        Text(station == nil ? Glyph.record : Glyph.radio)
            .font(RPMFont.icon(edge * 0.4))
            .foregroundStyle(RPMInk.white(0x3A / 255))
    }

    /// The recommended station, or nil for a song, a record, or a station row that names nothing playable.
    private var station: RadioStation? {
        guard case .station(let listened) = item else { return nil }
        return RadioStation(listened: listened)
    }
}
