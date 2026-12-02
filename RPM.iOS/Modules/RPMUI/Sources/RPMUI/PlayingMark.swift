import SwiftUI
import RPMLibrary

/// Which song has the playing mark: the three bars in a list's margin (``PlayingBars``), and whether it plays.
///
/// **A reader, not a value.** The song changes on every change of track. A page that is given the
/// song as a value is built again by its parent each time, and so is every page kept open under it
/// in a navigation stack. This reader is set once, at the root of the app. The views that draw the
/// mark call it in their own body (``IfPlaying``), so a change of track draws only them again. The
/// app's reader reads an observable model, so SwiftUI records the dependency in the view that
/// calls it and not in the root.
public final class PlayingMark: Sendable {
    private let read: @MainActor @Sendable () -> String?
    private let readPlaying: @MainActor @Sendable () -> Bool
    private let readStation: @MainActor @Sendable () -> String?
    private let readOwn: @MainActor @Sendable () -> Bool
    private let readTrack: @MainActor @Sendable (String) -> TrackDownload
    private let readAlone: @MainActor @Sendable (String) -> Bool

    /// - Parameters:
    ///   - read: the `rpmId` of the song with the mark, or nil. Called in the body of each view that
    ///     draws the mark.
    ///   - playing: whether that song is playing now, not paused: the bars move only then.
    ///   - station: the uuid of the station playing, or nil. Called where a station's row draws
    ///     the mark (``StationCoverMark``).
    ///   - own: whether the shelf on the screen is the listener's own. Only its songs have
    ///     download marks.
    ///   - track: where one song stands on the phone, for the download marks of songs shown
    ///     outside an album page or a playlist page (``songDownloads``).
    ///   - alone: whether one song was downloaded on its own, for the same marks: such a song's
    ///     row shows its download coming, and not only the tick.
    public init(_ read: @escaping @MainActor @Sendable () -> String?,
                playing: @escaping @MainActor @Sendable () -> Bool = { true },
                station: @escaping @MainActor @Sendable () -> String? = { nil },
                own: @escaping @MainActor @Sendable () -> Bool = { false },
                track: @escaping @MainActor @Sendable (String) -> TrackDownload = { _ in .absent },
                alone: @escaping @MainActor @Sendable (String) -> Bool = { _ in false }) {
        self.read = read
        self.readPlaying = playing
        self.readStation = station
        self.readOwn = own
        self.readTrack = track
        self.readAlone = alone
    }

    /// The `rpmId` of the song with the mark, or nil when no song has it. Read it in the body of
    /// the view that draws the mark, and nowhere above it.
    @MainActor public var rpmId: String? { read() }

    /// Whether the song with the mark is playing, not paused. Read it where ``rpmId`` is read.
    @MainActor public var isPlaying: Bool { readPlaying() }

    /// The uuid of the station playing, or nil. Read it where the station's mark is drawn.
    @MainActor public var station: String? { readStation() }

    /// The download marks of songs shown outside an album page or a playlist page: search, the
    /// library's song lists, Quick selection, an artist's popular songs and the lists with no key
    /// of their own. No album or playlist stands behind those rows, so a song is marked only when
    /// it is on the phone, or while it comes when it was downloaded on its own from the song menu.
    /// Nil on a borrowed shelf, where no song is the account's own.
    @MainActor var songDownloads: DownloadKey? {
        guard readOwn() else { return nil }
        let track = readTrack
        let alone = readAlone
        // The key's reader is not marked for the main actor, and the marks call it from their
        // bodies, which are.
        return DownloadKey(standing: nil, onDownload: {}, onRemove: {},
                           track: { @Sendable rpmId in MainActor.assumeIsolated { track(rpmId) } },
                           alone: { @Sendable rpmId in MainActor.assumeIsolated { alone(rpmId) } })
    }

    /// No song has the mark. For a view that the app has not given a reader, such as a preview.
    public static let nobody = PlayingMark { nil }
}

private struct PlayingMarkKey: EnvironmentKey {
    static let defaultValue = PlayingMark.nobody
}

extension EnvironmentValues {
    /// Which song has the playing mark. See ``PlayingMark``.
    ///
    /// Set it once, with one object that lives as long as the screens. A new object on every pass
    /// of a body is a change of the environment, and every view that reads it would be drawn
    /// again with it.
    public var playingMark: PlayingMark {
        get { self[PlayingMarkKey.self] }
        set { self[PlayingMarkKey.self] = newValue }
    }
}

/// Draws its content with whether the song `rpmId` has the playing mark.
///
/// It reads ``SwiftUI/EnvironmentValues/playingMark`` in its own body. A change of track then
/// draws this small view again, and not the page that holds it.
struct IfPlaying<Content: View>: View {
    /// The song this content is for. Nil for a row that is not a song: it never has the mark.
    let rpmId: String?

    let content: (Bool) -> Content

    @Environment(\.playingMark) private var mark

    init(rpmId: String?, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.rpmId = rpmId
        self.content = content
    }

    var body: some View {
        content(rpmId != nil && mark.rpmId == rpmId)
    }
}

/// The playing mark: three thin bars that bob like a level meter, the desktop's `PlayingBars`. The bars bob at
/// different rates, a third of a turn apart, so the mark reads as sound and not as a progress bar. They move while the
/// song plays and settle to short stubs while it is paused.
///
/// Each bar is drawn at its full height and scaled from its foot, so a frame never changes the layout. The heights
/// follow the clock, so every mark on the screen is in step: it is the same sound.
struct PlayingBars: View {
    /// Whether the song plays: the bars bob. Paused, they stand still as stubs.
    let moving: Bool

    var colour: Color = RPMInk.white(0xEE / 255)

    /// One bar: its height at the tallest, the period of its bob in seconds, its shortest height, and where in the
    /// cycle it starts, in radians. The desktop's `Shape`.
    private struct Bar: Sendable {
        let full: CGFloat
        let period: Double
        let low: CGFloat
        let phase: Double
    }

    private static let bars = [
        Bar(full: 13, period: 1.28, low: 4, phase: 0),
        Bar(full: 12, period: 0.96, low: 5, phase: 2 * Double.pi / 3),
        Bar(full: 10, period: 1.52, low: 4, phase: 4 * Double.pi / 3),
    ]

    /// The height of every bar while the song is paused.
    static let rest: CGFloat = 4

    static let barWidth: CGFloat = 2.5
    static let gap: CGFloat = 2

    /// The mark's own size: three bars and two gaps wide, as tall as the tallest bar.
    static let width: CGFloat = 3 * barWidth + 2 * gap
    static let height: CGFloat = 13

    /// How often the bars are drawn while they move, as on the desktop: smooth enough, and not every frame.
    private static let beat: TimeInterval = 0.05

    var body: some View {
        TimelineView(.animation(minimumInterval: Self.beat, paused: !moving)) { time in
            let seconds = time.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: Self.gap) {
                ForEach(Self.bars.indices, id: \.self) { index in
                    let bar = Self.bars[index]
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(colour)
                        .frame(width: Self.barWidth, height: bar.full)
                        .scaleEffect(x: 1, y: tall(bar, at: seconds) / bar.full, anchor: .bottom)
                }
            }
            .frame(width: Self.width, height: Self.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    /// A bar's height now: between its shortest and its tallest on a sine of its own period, or the stub while paused.
    private func tall(_ bar: Bar, at seconds: Double) -> CGFloat {
        guard moving else { return Self.rest }
        let middle = (bar.low + bar.full) / 2
        let swing = (bar.full - bar.low) / 2
        return middle + swing * CGFloat(sin(2 * Double.pi * seconds / bar.period + bar.phase))
    }
}

/// The slot in a song row's left margin: the playing bars on the song that plays; otherwise the song's download mark
/// (``RowDownloadMark``), when the page has a download key; otherwise nothing. Never both.
///
/// The slot is ``room`` wide whatever it shows, so a mark that comes or goes never moves the number or the title. Every
/// row that has one stands it ``edge`` from the left edge, as far as the row's end is from the right, with ``gap``
/// after it, so the bars are on one line on every page that has it: an album (bars only; its download marks stand at
/// the row's end, ``SongEnd``), the library's song lists, the tuner's list and the queue panel. Rows with a cover
/// (search, Quick selection, a playlist) have no slot: their marks stand on the cover (``CoverMarks``). The Android
/// phone's `RowMarkSlot`, the same. It reads which song plays by itself, so a change of track draws this and not the
/// page. See ``IfPlaying``.
struct SongRowMark: View {
    /// The song on the row. Nil for a row that is not a song: it never has a mark.
    let rpmId: String?

    /// The page's download key, for the download mark. Nil where songs show none.
    var download: DownloadKey?

    /// Whether a row with no ``download`` key shows the tick on a song that is on the phone, from
    /// ``PlayingMark/songDownloads``: a row outside an album page or a playlist page.
    var loose = false

    var tall: CGFloat = 28

    /// The slot's width: the playing bars' (the download marks are a little narrower).
    static let room: CGFloat = 12

    /// How far the slot stands from the left edge: as far as the row's end stands from the right.
    static let edge = CGFloat(RPMLayout.margin)

    /// The space between the slot and what follows it.
    static let gap: CGFloat = 14

    @Environment(\.playingMark) private var mark

    var body: some View {
        MarkSlot(tall: tall) {
            if let rpmId, mark.rpmId == rpmId {
                PlayingBars(moving: mark.isPlaying)
            } else if let rpmId, let key = download ?? (loose ? mark.songDownloads : nil) {
                RowDownloadMark(key: key, rpmId: rpmId)
            }
        }
    }
}

/// The end of a song's row on an album page or a playlist page: the song's download mark (``RowDownloadMark``), then
/// its length. The mark takes no room while there is none, so the lengths stay on one line at the right. The Android
/// phone's `SongEnd`, the same.
struct SongEnd: View {
    let rpmId: String
    let length: String

    /// The page's download key, for the download mark. Nil where songs show none.
    var download: DownloadKey?

    /// Whether a row with no ``download`` key shows the tick on a song that is on the phone, from
    /// ``PlayingMark/songDownloads``: a list with no key of its own.
    var loose = false

    @Environment(\.playingMark) private var mark

    var body: some View {
        HStack(spacing: 8) {
            if let key = download ?? (loose ? mark.songDownloads : nil) {
                RowDownloadMark(key: key, rpmId: rpmId)
            }

            Text(length)
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0x66 / 255))
        }
    }
}

/// The slot of ``SongRowMark`` on a row that knows by itself whether it plays: the queue's, which
/// can hold one song twice, so the row's place says which one plays and not the song.
struct PlayingSlot: View {
    let playing: Bool
    var tall: CGFloat = 28

    @Environment(\.playingMark) private var mark

    var body: some View {
        MarkSlot(tall: tall) {
            if playing { PlayingBars(moving: mark.isPlaying) }
        }
    }
}

/// The slot itself: ``SongRowMark/room`` wide and `tall` high, its mark drawn over it, centred.
private struct MarkSlot<Mark: View>: View {
    let tall: CGFloat
    @ViewBuilder let mark: () -> Mark

    var body: some View {
        Color.clear
            .frame(width: SongRowMark.room, height: tall)
            .overlay { mark().fixedSize() }
    }
}
