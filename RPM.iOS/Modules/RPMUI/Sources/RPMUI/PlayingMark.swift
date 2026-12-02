import SwiftUI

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

    /// - Parameters:
    ///   - read: the `rpmId` of the song with the mark, or nil. Called in the body of each view that
    ///     draws the mark.
    ///   - playing: whether that song is playing now, not paused: the bars move only then.
    public init(_ read: @escaping @MainActor @Sendable () -> String?,
                playing: @escaping @MainActor @Sendable () -> Bool = { true }) {
        self.read = read
        self.readPlaying = playing
    }

    /// The `rpmId` of the song with the mark, or nil when no song has it. Read it in the body of
    /// the view that draws the mark, and nowhere above it.
    @MainActor public var rpmId: String? { read() }

    /// Whether the song with the mark is playing, not paused. Read it where ``rpmId`` is read.
    @MainActor public var isPlaying: Bool { readPlaying() }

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
/// The slot is narrow and takes no room of its own in the row: the mark is drawn over it, centred, so a mark that comes
/// or goes never moves the number or the title. It reads which song plays by itself, so a change of track draws this
/// and not the page. See ``IfPlaying``.
struct SongRowMark: View {
    /// The song on the row. Nil for a row that is not a song: it never has a mark.
    let rpmId: String?

    /// The page's download key, for the download mark. Nil where songs show none.
    var download: DownloadKey?

    /// The slot's own width in the row, and its height.
    var slot: CGFloat = 3
    var tall: CGFloat = 28

    @Environment(\.playingMark) private var mark

    var body: some View {
        Color.clear
            .frame(width: slot, height: tall)
            .overlay {
                if let rpmId, mark.rpmId == rpmId {
                    PlayingBars(moving: mark.isPlaying)
                        .fixedSize()
                } else if let rpmId, let download {
                    RowDownloadMark(key: download, rpmId: rpmId)
                        .fixedSize()
                }
            }
    }
}
