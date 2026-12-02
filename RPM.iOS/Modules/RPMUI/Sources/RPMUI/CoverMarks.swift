import SwiftUI
import RPMKit
import RPMLibrary
import RPMRadio

/// The marks drawn over the cover of a row that has one (search, Quick selection, an artist's popular songs, a
/// playlist's songs), where the other rows have a slot in front (``SongRowMark``):
/// - while the song or the station plays, the playing bars in a dark circle in the middle of the cover
///   (``CoverPlayingMark``);
/// - else, on a song with a download mark, that mark in a small dark circle on the cover's bottom right corner
///   (``CoverDownloadBadge``): the tick while the song is on the phone, the ring while it arrives.
///
/// Never both. The rest of the cover is left as it is. A playlist's rows show no badge: their download marks stand at
/// the row's end, before the length, as on an album page (``SongEnd``). Lay it over the cover (`.overlay`), with the
/// cover's side as `edge`. The Android phone's `CoverMarks`, the same.
struct CoverMarks: View {
    let playing: Bool

    /// The download marks to show, or nil where the row shows none.
    let download: DownloadKey?

    /// The song on the row. Nil for a row that is not a song: it has no download mark.
    let rpmId: String?

    /// The cover's side.
    let edge: CGFloat

    var body: some View {
        ZStack {
            if playing {
                CoverPlayingMark(edge: edge)
            } else if let download, let rpmId {
                CoverDownloadBadge(key: download, rpmId: rpmId)
                    .padding(Self.inset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(width: edge, height: edge)
    }

    /// How far the download badge stands in from the cover's bottom and right edges.
    static let inset: CGFloat = 2
}

/// The cover marks of a song's row (``CoverMarks``): the bars while the song plays, else its tick while it is on the
/// phone (``PlayingMark/songDownloads``). It reads both itself, so a change of track draws the marks again and not
/// the row. Nothing for a row that is not a song.
struct SongCoverMarks: View {
    let rpmId: String?
    let edge: CGFloat

    /// Whether the song's download mark stands on the cover's corner. False on a playlist's rows, which show it at
    /// the row's end (``SongEnd``).
    var badge = true

    @Environment(\.playingMark) private var mark

    var body: some View {
        CoverMarks(playing: rpmId != nil && mark.rpmId == rpmId,
                   download: badge && rpmId != nil ? mark.songDownloads : nil,
                   rpmId: rpmId, edge: edge)
    }
}

/// The cover mark of a station's row: the bars while the station plays, else nothing. It reads which station plays
/// by itself (``PlayingMark/station``).
struct StationCoverMark: View {
    let station: RadioStation
    let edge: CGFloat

    @Environment(\.playingMark) private var mark

    var body: some View {
        CoverMarks(playing: station.uuid == mark.station, download: nil, rpmId: nil, edge: edge)
    }
}

/// The playing bars in the middle of a cover of side `edge`, in a circle of black at 40 % (``dim``) that is
/// ``share`` of the cover's side. The bars take ``barsShare`` of the circle's height, so a ring of the circle shows
/// around them. They bob and settle as the bars do everywhere else.
struct CoverPlayingMark: View {
    let edge: CGFloat

    @Environment(\.playingMark) private var mark

    /// The black of the circle: black at 40 %, which dims the cover under it.
    static let dim = Color.black.opacity(0.4)

    /// How much of the cover's side the circle takes.
    static let share: CGFloat = 0.6

    /// How much of the circle's height the bars take.
    static let barsShare: CGFloat = 0.55

    var body: some View {
        let circle = edge * Self.share
        PlayingBars(moving: mark.isPlaying)
            .scaleEffect(circle * Self.barsShare / PlayingBars.height)
            .frame(width: circle, height: circle)
            .background(Circle().fill(Self.dim))
    }
}

/// A song's download mark as a badge on its cover's corner: a small dark circle (``dim``) with the tick while the
/// song is on the phone, or the row's own mark while it waits, arrives or is stuck (``RowDownloadMark``, which decides
/// whether there is one). Nothing at all, not even the circle, where the song has no mark. The song's state is read
/// here, so a song that moves on draws this badge again and not the row.
struct CoverDownloadBadge: View {
    let key: DownloadKey
    let rpmId: String

    /// The badge's side.
    static let side: CGFloat = 16

    /// The black of the badge: a little stronger than ``CoverPlayingMark/dim``, so the small tick reads on a light
    /// cover.
    static let dim = Color.black.opacity(0.55)

    var body: some View {
        if TrackDownloadMark.of(page: key.standing, track: key.track(rpmId)) == .done {
            Text(Glyph.check)
                .font(RPMFont.icon(8))
                .foregroundStyle(RPMInk.white(0xEE / 255))
                .frame(width: Self.side, height: Self.side)
                .background(Circle().fill(Self.dim))
                .accessibilityElement()
                .accessibilityLabel(Loc.get("Rpm_Download_OnPhone"))
        } else {
            // The circle goes with the mark: for a song with no mark the row's mark is empty, and
            // so is everything laid on it.
            RowDownloadMark(key: key, rpmId: rpmId)
                .frame(width: Self.side, height: Self.side)
                .background(Circle().fill(Self.dim))
        }
    }
}
