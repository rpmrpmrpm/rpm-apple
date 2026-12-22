import Foundation

/// The explicit mark that some download tools add to the end of a song title, as in "Killah 🅴".
///
/// rpm draws its own explicit badge from the advisory flag, so a title that keeps the mark shows two
/// marks. The mark is taken off the title and sent as the advisory flag instead, as the web and the
/// desktop (ExplicitTitleMark) do. Only a mark at the end of the title, after a space, is taken off: a
/// mark anywhere else may be part of the name.
public enum ExplicitMark {
    /// U+1F174, NEGATIVE SQUARED LATIN CAPITAL LETTER E: the character the tools write.
    static let mark: Unicode.Scalar = "\u{1F174}"

    /// The advisory number for explicit, as the sidecar and the catalogue store it.
    public static let advisoryExplicit = 1

    /// The title without the mark at its end, and whether it had one. A title without the mark comes
    /// back exactly as it was given.
    public static func split(_ title: String?) -> (title: String?, marked: Bool) {
        guard let title else { return (nil, false) }

        var end = Array(JSText.trimmingEnd(title).unicodeScalars)
        guard end.last == mark else { return (title, false) }
        end.removeLast()
        guard let before = end.last, JSText.isSpace(before) else { return (title, false) }

        var rest = String.UnicodeScalarView()
        rest.append(contentsOf: end)
        return (JSText.trimmingEnd(String(rest)), true)
    }
}
