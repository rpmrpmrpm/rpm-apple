import Foundation

/// Where the keys on a library view's title line go, and how much room that leaves the line under
/// the title. `PageHeading` in RPMUI measures its parts and places them by these answers.
///
/// **Upright, the keys are centred on the title's line.** They are taller than the letters, so
/// they reach above the line's top. The status bar is above them there, so that does not matter.
///
/// **On its side, the keys do not start above the back key.** An iPhone on its side keeps nothing
/// clear at the top, and the pages keep a margin of their own (``PageTopRoom``). The back key on a
/// pushed page and the rail of tabs start on one line below that margin. Centred keys would start
/// above that line, closer to the top of the screen than everything else, so on its side they
/// start on it.
public enum TitleKeys {
    /// How far below the top of the title the keys start. Negative when they start above it.
    ///
    /// - Parameters:
    ///   - keys: the height of the keys.
    ///   - line: the height of the title's line.
    ///   - sideways: whether the phone is on its side.
    ///   - backInset: how far below the top of its row the back key starts.
    public static func top(keys: Double, line: Double, sideways: Bool, backInset: Double) -> Double {
        let centred = (line - keys) / 2
        guard sideways else { return centred }
        return max(centred, backInset)
    }

    /// The width the line under the title may take. When the keys reach down to the line's top, a
    /// long line would run under them, so it ends a `gap` before them. Otherwise it may take the
    /// whole width.
    ///
    /// - Parameters:
    ///   - width: the width of the heading.
    ///   - keysWidth: the width of the keys.
    ///   - keysBottom: how far below the top of the title the keys end.
    ///   - lineTop: how far below the top of the title the line starts.
    ///   - gap: the space between the end of the line and the keys.
    public static func lineRoom(width: Double, keysWidth: Double, keysBottom: Double,
                                lineTop: Double, gap: Double) -> Double {
        guard keysBottom > lineTop else { return max(0, width) }
        return max(0, width - keysWidth - gap)
    }
}
