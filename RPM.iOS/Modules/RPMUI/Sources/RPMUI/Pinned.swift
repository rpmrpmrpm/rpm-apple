import SwiftUI
import RPMKit
import RPMLibrary
import RPMDesign

// ── shelves of rows over a view ──
//
// The playlists view shows the lists the person pinned as rows over its tree (``PlaylistsPage``).
// The records view and the artists view show the records and the artists the person pinned in
// the same way, over the grid and over the list alike. A long press on a record or an artist
// anywhere offers to pin it, or to let it go (``Holds``).
//
// A shelf is ordinary content at the top of the scroller, so a shelf that comes in while the view
// is at its top is in view. A SwiftUI scroll view keeps its offset and does not hold on to the
// first row in view.

/// The records the person pinned, over the top of the records view, in the order they were
/// pinned: one row each, with the thin line under them that sets them apart from the wall. A
/// pinned record also stays in its own place on the wall.
struct PinnedAlbums: View {
    let albums: [CloudAlbum]
    let covers: any CoverStore
    let onOpen: (CloudAlbum) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(albums) { album in
                Button { onOpen(album) } label: { row(album) }
                    .buttonStyle(RowPress())
                    .albumHold(album)
            }

            ShelfRule()
        }
    }

    private func row(_ album: CloudAlbum) -> some View {
        ShelfLine(title: album.album, detail: album.artist, end: Glyph.pin) {
            PlaylistSleeve(track: album.tracks.first, glyph: Glyph.record, edge: 44, mark: 16,
                           covers: covers)
        }
    }
}

/// The artists the person pinned, over the top of the artists view, in the order they were
/// pinned, drawn as ``PinnedAlbums`` draws records. A row shows the artist's photograph, or the
/// sleeve of one of their records where there is none, as the artist's box does (``ArtistBox``).
struct PinnedArtists: View {
    let artists: [ArtistWallItem]

    /// The records by key, for the sleeve of an artist with no photograph.
    let albums: [String: CloudAlbum]

    let covers: any CoverStore
    let onOpen: (ArtistWallItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(artists) { artist in
                Button { onOpen(artist) } label: { row(artist) }
                    .buttonStyle(RowPress())
                    .artistHold(artist.name)
            }

            ShelfRule()
        }
    }

    private func row(_ artist: ArtistWallItem) -> some View {
        ShelfLine(title: artist.name, detail: Self.records(artist.own.count), end: Glyph.pin) {
            ShelfFace(artist: artist,
                      first: artist.own.lazy.compactMap { albums[$0] }.first,
                      covers: covers)
        }
    }

    /// How many records of theirs are here, as the counts line says it.
    private static func records(_ count: Int) -> String {
        count == 1 ? Loc.get("Stats_AlbumsOne") : Loc.get("Stats_Albums", count)
    }
}

/// One row of a shelf over a view: a row like the playlists tree's own, with its own picture
/// and a quiet mark at its end that says why it stands up here.
struct ShelfLine<Picture: View>: View {
    let title: String
    let detail: String
    let end: String
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        HStack(spacing: 12) {
            picture()

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(RPMFont.display(15))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(detail)
                    .font(RPMFont.display(11))
                    .foregroundStyle(RPMInk.white(0x88 / 255))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(end)
                .font(RPMFont.icon(12))
                .foregroundStyle(RPMInk.white(0x55 / 255))
        }
        .padding(.horizontal, RPMLayout.margin)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }
}

/// The thin line under a shelf of rows over a view, which sets them apart from what follows.
struct ShelfRule: View {
    var body: some View {
        Rectangle()
            .fill(RPMInk.white(0x1A / 255))
            .frame(height: 1)
            .padding(.horizontal, RPMLayout.margin)
            .padding(.vertical, 8)
    }
}

/// The square at the start of a pinned artist's row: their photograph, else the sleeve of one of
/// their own records, else the microphone. A view and not a function, because it holds the
/// picture: see ``PlaylistSleeve``.
private struct ShelfFace: View {
    let artist: ArtistWallItem
    let first: CloudAlbum?
    let covers: any CoverStore

    @State private var picture: Cover?

    private static let edge: Double = 44

    init(artist: ArtistWallItem, first: CloudAlbum?, covers: any CoverStore) {
        self.artist = artist
        self.first = first
        self.covers = covers
        // What the store already holds, so a row shown again has its picture from the first frame.
        _picture = State(initialValue: covers.portraitHeld(of: artist.name, edge: Self.edge)
                         ?? first.flatMap { covers.coverHeld(for: $0, edge: Self.edge) })
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoverCorner.radius(Self.edge),
                                     style: .continuous)

        return ZStack {
            shape.fill(Color.black.opacity(0x22 / 255))
                .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }

            if let picture {
                Color.clear
                    .overlay {
                        picture.image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                    .clipShape(shape)
                    .transition(.opacity)
            } else {
                Text(Glyph.microphone)
                    .font(RPMFont.icon(16))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
        .frame(width: Self.edge, height: Self.edge)
        .animation(.easeOut(duration: 0.2), value: picture != nil)
        .task(id: artist.name) {
            if let found = await covers.portrait(of: artist.name, edge: Self.edge) {
                picture = found
            } else if let first, let sleeve = await covers.cover(for: first, edge: Self.edge) {
                picture = sleeve
            }
        }
    }
}
