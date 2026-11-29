import Foundation

/// The description a person writes about themselves ("bio"): a line or three under the badges on their page, above
/// the counts. The server holds the same rules (`Bio.Clean` and `ProfilePageLimits.MaxBio` in the cloud API); change
/// both.
///
/// **Lengths are counted in UTF-16 units, as the server counts them**, not in the characters Swift counts. An emoji
/// is one character here and two units there, and a description the edit page let through would then be refused.
public enum RPMBio {
    /// The most units a description holds.
    public static let most = 160

    /// The most lines a description holds.
    public static let lines = 4

    /// How long `text` is, as the server measures it. The edit page shows this under the field.
    public static func count(_ text: String) -> Int {
        text.utf16.count
    }

    /// What the field keeps of what was typed: at most ``lines`` lines and at most ``most`` units. Whatever goes
    /// beyond is cut. It is cut at whole characters, so an emoji is never split in two.
    public static func typed(_ text: String) -> String {
        var kept = ""
        var units = 0
        var breaks = 0
        for character in text {
            if character.isNewline {
                breaks += 1
                // The line break that would start one line too many ends the text.
                if breaks >= lines { break }
            }
            let size = character.utf16.count
            if units + size > most { break }
            kept.append(character)
            units += size
        }
        return kept
    }

    /// The description as the server keeps it: no control characters but the line break, no spaces at the end of a
    /// line, no blank line at the start or the end, never two blank lines in a row, and trimmed. Nil when it is still
    /// longer than ``most`` units or ``lines`` lines after that: the server refuses it.
    public static func clean(_ text: String) -> String? {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var kept: [String] = []
        for raw in unified.components(separatedBy: "\n") {
            let line = trimmedEnd(withoutControls(raw))
            // A blank line is kept only after a line with words in it.
            if line.isEmpty && (kept.last?.isEmpty ?? true) { continue }
            kept.append(line)
        }
        while kept.last?.isEmpty == true { kept.removeLast() }
        guard kept.count <= lines else { return nil }
        let bio = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return count(bio) > most ? nil : bio
    }

    /// The line without control characters (the Unicode "Cc" category), as the server's `char.IsControl`. Format
    /// characters such as the joiner inside a family emoji stay.
    private static func withoutControls(_ line: String) -> String {
        var out = String.UnicodeScalarView()
        out.append(contentsOf: line.unicodeScalars.filter { $0.properties.generalCategory != .control })
        return String(out)
    }

    /// The line without white space at its end.
    private static func trimmedEnd(_ line: String) -> String {
        var line = Substring(line)
        while line.last?.isWhitespace == true { line = line.dropLast() }
        return String(line)
    }
}
