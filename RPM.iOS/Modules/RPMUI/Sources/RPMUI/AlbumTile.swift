import SwiftUI
import Observation
import RPMKit
import RPMUpload
import RPMLibrary
import RPMDesign
import RPMArt

/// A sleeve, and what colour it is.
///
/// The two are kept together because only the code that loaded the bytes can say: reading
/// a picture's colour needs a decode and a downscale, and a wall of two thousand cards
/// that each worked it out would do that two thousand times for the ten answers it can
/// have.
public struct Cover: Sendable {
    public let image: Image

    /// Everything the picture was read for, in one reading (see ``SleeveColours``). The room a
    /// banner card is lit in is painted from these, so they travel with the picture
    /// and nobody has to read them a second time.
    public let colours: SleeveColours

    /// The accent this sleeve snapped to, or nil where it has no colour in it to be
    /// near anything. See `RPMPalette.nearest`: a black-and-white press shot keeps
    /// the tone the picture actually gave.
    public var accent: Accent? { colours.accent }

    public init(image: Image, colours: SleeveColours) {
        self.image = image
        self.colours = colours
    }

    /// A picture with only its accent known. What a preview and a stand-in store have.
    public init(image: Image, accent: Accent?) {
        self.init(image: image,
                  colours: SleeveColours(accent: accent, dominant: nil, highlight: nil))
    }
}

/// Where a cover comes from.
///
/// A protocol, so the wall can be built and looked at before the artwork pipeline
/// exists, and so a preview can hand over pictures without a network. The store
/// answers nil for a record it has nothing for, which is the ordinary case on a
/// first scroll and not a failure.
public protocol CoverStore: Sendable {
    /// `edge` is the width the sleeve will be drawn at, **in points**. The store
    /// decodes to fit it: a card a hundred and seventy points wide has no use for a
    /// three-thousand-pixel scan, and decoding one for each of six hundred records
    /// uses so much memory that the system can end the app.
    func cover(for album: CloudAlbum, edge: Double) async -> Cover?

    /// Which widths this store would answer with the same picture.
    ///
    /// **What stops a pinch being a fetch per frame.** A card is a different number
    /// of points at every step of a gesture, and a tile that re-asked on each one
    /// would ask sixty times a second. A tile re-asks when this number changes, so
    /// a store that keeps three sizes is asked at most three times across a whole
    /// pinch, and a sleeve is still redrawn sharp instead of staying at the size it
    /// first arrived at.
    func band(for edge: Double) -> Int

    /// The picture a PLAYLIST shows, which is a different question from a record's.
    ///
    /// A playlist has a cover of its own: for one the app cut, the photograph shipped for it
    /// where it has one and otherwise the figure the computer drew; for one somebody made, four
    /// records or a photograph, drawn on the computer and sent up. Nil is the ordinary answer
    /// and means the row falls back to the sleeve of the record the playlist opens on.
    ///
    /// Takes a ``ListPicture`` rather than an id, because a generated list's cut decides which of
    /// the two it shows. See ``CloudCovers/picture(of:edge:)``.
    func picture(of list: ListPicture, edge: Double) async -> Cover?

    /// A photograph of an ARTIST, which is not a cover of anything.
    ///
    /// The one picture in the app that is looked up by name. A cover guessed from a name can
    /// be the wrong pressing without anything on screen saying so, but a photograph of the
    /// wrong band is easy to see. Nil is the ordinary answer,
    /// because most artists in most libraries have no photograph anywhere.
    func portrait(of artist: String, edge: Double) async -> Cover?

    /// An artist's photograph this phone already has, in memory or on its disk, without asking the
    /// catalogue. For loading ahead of the wall (``ReadAhead``).
    func portraitKept(of artist: String, edge: Double) async -> Cover?

    /// The disc the record page takes out of its sleeve, `edge` points across: the record's own
    /// photographed disc where the desktop uploaded one, and otherwise a CD printed with its sleeve.
    /// Nil where there is neither.
    func disc(for album: CloudAlbum, edge: Double) async -> ScannedDisc?

    /// The sleeve the store already holds for this record, at this size or the nearest, read at
    /// once. **What stops a screen shown again from popping its pictures in**: a view starts from
    /// this on its first frame, and still asks ``cover(for:edge:)``, whose answer replaces it.
    func coverHeld(for album: CloudAlbum, edge: Double) -> Cover?

    /// An artist's photograph the store already holds, read at once. See ``coverHeld(for:edge:)``.
    func portraitHeld(of artist: String, edge: Double) -> Cover?

    /// A playlist's picture the store already holds, read at once. See ``coverHeld(for:edge:)``.
    func pictureHeld(of list: ListPicture, edge: Double) -> Cover?
}

extension CoverStore {
    /// One band, for a store where every width is the same answer.
    public func band(for edge: Double) -> Int { 0 }

    /// Nothing, for a store that has no pictures of artists (the stand-ins a preview
    /// and a test hand over).
    public func portrait(of artist: String, edge: Double) async -> Cover? { nil }

    public func portraitKept(of artist: String, edge: Double) async -> Cover? { nil }

    /// Nothing, for a store that has no pictures of playlists (the stand-ins a preview
    /// and a test hand over).
    public func picture(of list: ListPicture, edge: Double) async -> Cover? { nil }

    public func disc(for album: CloudAlbum, edge: Double) async -> ScannedDisc? { nil }

    /// Nothing held, for a store that keeps nothing in memory (a preview's, a test's).
    public func coverHeld(for album: CloudAlbum, edge: Double) -> Cover? { nil }
    public func portraitHeld(of artist: String, edge: Double) -> Cover? { nil }
    public func pictureHeld(of list: ListPicture, edge: Double) -> Cover? { nil }

    /// The sleeve of the record a **track** belongs to.
    ///
    /// A track does not carry a cover; a record does. So a playlist shows the sleeve
    /// of whatever it opens with, which is the closest true thing it has to one of
    /// its own. The way to that picture is the same grouping key the wall drew
    /// the record under.
    public func cover(for track: CloudTrack, edge: Double) async -> Cover? {
        await cover(for: Self.record(of: track), edge: edge)
    }

    /// The sleeve the store already holds for the record a track belongs to. See
    /// ``coverHeld(for:edge:)``.
    public func coverHeld(for track: CloudTrack, edge: Double) -> Cover? {
        coverHeld(for: Self.record(of: track), edge: edge)
    }

    /// The record a track belongs to, under the same grouping key the wall drew it under.
    private static func record(of track: CloudTrack) -> CloudAlbum {
        CloudAlbum(key: AlbumGrouping.key(for: track), album: track.album ?? "",
                   artist: track.artist ?? "", tracks: [track])
    }
}

/// One record on the wall: the sleeve, its name, and who made it.
///
/// Every figure comes from `AlbumCaption`, and none of them is written here.
/// **Every card in a row shares an art edge and therefore shares its height**, and
/// a card that sized its own writing would be a row of a different height from the
/// one beside it.
public struct AlbumTile: View {
    private let album: CloudAlbum
    private let art: Double
    private let covers: any CoverStore

    @State private var cover: Cover?

    /// Whether this record can be played now. Offline, a record with nothing on the phone
    /// is greyed: still there to look at, not there to play.
    @Environment(\.rpmPlayable) private var playable

    /// The albums of an upload from this phone that still wait for tracks. Set on the own collection
    /// only.
    @Environment(\.rpmUploadAlbums) private var uploading

    public init(album: CloudAlbum, art: Double, covers: any CoverStore) {
        self.album = album
        self.art = art
        self.covers = covers
        // What the store already holds, so a wall shown again has its sleeves on its first frame.
        _cover = State(initialValue: covers.coverHeld(for: album, edge: art))
    }

    private var caption: AlbumCaption { .of(art: art) }

    public var body: some View {
        let progress = uploading.progress(of: album)

        return VStack(alignment: .leading, spacing: 0) {
            sleeve
                .frame(width: art, height: art)
                // An album still being uploaded: how many of its picked tracks are in, as a line
                // along the bottom of the cover, clipped by its rounding.
                .overlay(alignment: .bottomLeading) {
                    if let progress {
                        Rectangle()
                            .fill(RPMInk.cyan)
                            .frame(width: art * Double(progress.done) / Double(max(1, progress.total)), height: 2)
                            .shadow(color: RPMInk.cyan.opacity(0.6), radius: 2.5)
                    }
                }
                // The rounding every cover has (``CoverCorner``). One rounded shape
                // carries the ground, the hairline and the clip: a rounded corner is a
                // clipped layer, and a wall has many of them, so it costs frame time.
                .clipShape(RoundedRectangle(cornerRadius: CoverCorner.radius(art), style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: CoverCorner.radius(art), style: .continuous)
                        .strokeBorder(RPMInk.cardBorder, lineWidth: 1)
                }

            Spacer().frame(height: AlbumCaption.artGap)

            // The E after the title of an explicit record. See ``MarkedTitle``.
            MarkedTitle(album.album, explicit: album.isExplicit, edge: caption.badge)
                .font(RPMFont.text(caption.album, weight: .medium))
                .lineLimit(1)
                .feathered()
                .frame(height: caption.albumLine, alignment: .leading)

            Spacer().frame(height: AlbumCaption.lineGap)

            Text(progress.map(Self.arriving) ?? album.artist)
                .font(RPMFont.display(caption.artist))
                .foregroundStyle(progress == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(RPMInk.cyan))
                .lineLimit(1)
                .feathered()
                .frame(height: caption.artistLine, alignment: .leading)

            Spacer().frame(height: AlbumCaption.below)
        }
        .frame(width: art, height: caption.card, alignment: .topLeading)
        .saturation(playable.canPlay(album.key) ? 1 : 0)
        .opacity(playable.canPlay(album.key) ? 1 : 0.35)
        .animation(.easeOut(duration: 0.25), value: playable.canPlay(album.key))
        // The whole card answers a tap, not just the sleeve: a finger aimed at the
        // title of a record is aimed at the record.
        .contentShape(Rectangle())
        // A long press offers the record's menu: play next, and Quick selection. On the tile, so
        // the wall, the home rows, an artist's and a genre's records all carry it.
        .albumHold(album)
        .task(id: Wanted(album: album.key, band: covers.band(for: art))) { await load() }
    }

    /// "6 of 10 tracks": the tracks of the album that are in, of those picked.
    private static func arriving(_ progress: (done: Int, total: Int)) -> String {
        progress.total == 1 ? Loc.get("Upload_AlbumProgressOne", progress.done.formatted())
            : Loc.get("Upload_AlbumProgress", progress.done.formatted(), progress.total.formatted())
    }

    /// The empty sleeve, as the desktop draws it: the card's own dark ground with a
    /// faint record on it. The album page, the shelf rows and the mini player use the same
    /// well and glyph, so a record with no cover looks the same everywhere.
    private var sleeve: some View {
        ZStack {
            Color.black.opacity(0x22 / 255)

            if let cover {
                Sleeve(image: cover.image)
            } else {
                // Sized from the art edge rather than fixed at the desktop's 34: the
                // wall here is pinched between one column and four, and a glyph that
                // suits two across is huge at one and tiny at four. Limited to the
                // sizes the rest of the app draws it at: 16 on a shelf row and 52 on an
                // album page.
                Text(Glyph.record)
                    .font(RPMFont.icon(min(max(art * 0.2, 16), 52)))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
    }

    /// What this card is waiting for: which record, at which of the sizes the store
    /// keeps. Both, because a recycled cell changes the first and a pinch changes
    /// the second.
    private struct Wanted: Hashable {
        let album: String
        let band: Int
    }

    private func load() async {
        // Replaced first, so a recycled card never shows the last record's sleeve for a frame
        // while this one's is being fetched: with what the store holds for this one, else nothing.
        cover = covers.coverHeld(for: album, edge: art)
        if let fetched = await covers.cover(for: album, edge: art) {
            cover = fetched
        } else if !Task.isCancelled {
            cover = nil
        }
    }
}

/// How round the corners of a cover are: the same share of its side on every cover, so a record,
/// a playlist and a folder look alike at any size.
///
/// The user chooses the share on the Appearance settings (``CoverRounding``), from square corners
/// to quite round ones. The usual share is the one of the album covers on the home screen:
/// 10 points on a 132-point cover, the desktop card's corner. A small cover in a row gets small
/// corners and a large one on a pinched wall gets large ones, and they all look equally round.
///
/// Every view that calls ``radius(_:)`` in its body reads the setting, so it is drawn again when
/// the setting changes.
@MainActor
enum CoverCorner {
    /// Ten points on the home screen's 132-point covers.
    static let usual: CGFloat = 10.0 / 132

    /// The roundest corner offered: a little under a quarter of the side.
    static let roundest: CGFloat = 0.22

    /// The share chosen.
    static var share: CGFloat { CoverRounding.shared.share }

    /// The corner radius for a cover `edge` points wide.
    static func radius(_ edge: CGFloat) -> CGFloat {
        edge * share
    }
}

/// The rounding of the covers the user chose, kept in the app's settings. See ``CoverCorner``.
@MainActor
@Observable
final class CoverRounding {
    static let shared = CoverRounding()

    static let key = "look.coverCorner"

    /// A share of the side, from 0 (square) to ``CoverCorner/roundest``.
    var share: CGFloat {
        didSet { UserDefaults.standard.set(Double(share), forKey: Self.key) }
    }

    private init() {
        let stored = UserDefaults.standard.object(forKey: Self.key) as? Double
        share = stored.map { min(max(CGFloat($0), 0), CoverCorner.roundest) } ?? CoverCorner.usual
    }
}

/// A cover's rounded rectangle for a card whose size the layout decides: a genre's portrait card,
/// an artist's wide tile. The corner follows ``CoverCorner`` from the card's shorter side, so the
/// card is as round as a cover of that size.
struct CoverShape: InsettableShape {
    private var inset: CGFloat = 0

    /// The share of ``CoverCorner``, read when the shape is made in a view's body, so the view is
    /// drawn again when the setting changes.
    private let share: CGFloat

    @MainActor
    init() {
        share = CoverCorner.share
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) * share
        return RoundedRectangle(cornerRadius: max(0, radius - inset), style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: inset))
    }

    func inset(by amount: CGFloat) -> CoverShape {
        var inner = self
        inner.inset += amount
        return inner
    }
}

private struct UploadAlbumsKey: EnvironmentKey {
    static let defaultValue = UploadAlbums.none
}

extension EnvironmentValues {
    /// The albums of an upload from this phone that still wait for tracks, for the line under their
    /// covers (``AlbumTile``). The app sets it on its own collection; everywhere else it is
    /// ``UploadAlbums/none``.
    public var rpmUploadAlbums: UploadAlbums {
        get { self[UploadAlbumsKey.self] }
        set { self[UploadAlbumsKey.self] = newValue }
    }
}
