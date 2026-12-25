import Foundation

/// Where a track is filed: the relative path it is stored under. A later restore to a desktop puts the
/// file under the same name, so the rules are the desktop's NamingTemplate and PathSanitizer, as the web
/// has them.
public enum Filing {
    public static let defaultPattern = "{albumartist}/{album}/{track:00} - {title}"
    static let unknownArtist = "Unknown Artist"

    /// The longest segment, in UTF-16 units, as the desktop and the web count it.
    private static let maxSegment = 120

    private static let reserved: Set<String> = Set(["CON", "PRN", "AUX", "NUL"]
        + (1...9).flatMap { ["COM\($0)", "LPT\($0)"] })

    private static let dropped: Set<Unicode.Scalar> = ["<", ">", ":", "\"", "|", "?", "*"]

    /// One folder or file name with what no file system allows taken out, or `fallback` when nothing is
    /// left.
    public static func sanitizeSegment(_ segment: String?, fallback: String = "Unknown") -> String {
        guard let segment, !JSText.trimming(segment).isEmpty else { return fallback }

        var out = String.UnicodeScalarView()
        var lastWasSpace = false
        for raw in segment.unicodeScalars {
            var scalar = raw
            if scalar == "/" || scalar == "\\" || JSText.isSpace(scalar) {
                scalar = " "
            } else if scalar.properties.generalCategory == .control || dropped.contains(scalar) {
                continue
            }
            if scalar == " " {
                if lastWasSpace { continue }
                lastWasSpace = true
            } else {
                lastWasSpace = false
            }
            out.append(scalar)
        }

        var result = Array(JSText.trimming(String(out)).unicodeScalars)
        while result.last == "." { result.removeLast() }
        guard !result.isEmpty else { return fallback }

        if result.reduce(0, { $0 + $1.utf16.count }) > maxSegment {
            // The cut is at the last whole scalar within the limit. JavaScript can cut a surrogate pair
            // in half; a Swift string cannot hold half a pair, so the whole character goes.
            var units = 0
            var kept = 0
            for scalar in result {
                guard units + scalar.utf16.count <= maxSegment else { break }
                units += scalar.utf16.count
                kept += 1
            }
            result.removeLast(result.count - kept)
            while let last = result.last, last == " " || last == "." { result.removeLast() }
        }

        var view = String.UnicodeScalarView()
        view.append(contentsOf: result)
        let name = String(view)
        return reserved.contains(name.uppercased()) ? name + "_" : name
    }

    /// The title a track is listed under in the store: its title tag, or its file name when it has none.
    /// Without it the apps draw a row with no name. Nil when the file has no name either.
    public static func listedTitle(_ tags: TrackTags, fileName: String) -> String? {
        if let title = tags.text(.title), !JSText.trimming(title).isEmpty { return title }
        return filled(JSText.trimming(withoutExtension(fileName)))
    }

    /// The path a track is stored under, with the extension (".m4a") at its end.
    public static func relativePath(_ tags: TrackTags, fileName: String, extension: String) -> String {
        let artist = filled(tags.text(.artist)) ?? unknownArtist
        let albumArtist = filled(tags.text(.albumArtist)) ?? artist
        let album = tags.text(.album) ?? ""
        let title = filled(tags.text(.title)) ?? withoutExtension(fileName)
        let work = tags.text(.work) ?? ""

        let segments = defaultPattern.components(separatedBy: "/")
        var rendered: [String] = []
        for (index, segment) in segments.enumerated() {
            let isFolder = index < segments.count - 1
            // A track with no album belongs one level up, and not in an "Unknown" folder.
            if isFolder && album.isEmpty && segment.contains("{album}") { continue }
            if isFolder && work.isEmpty && segment.contains("{work}") { continue }
            rendered.append(sanitizeSegment(render(segment, tags, artist: artist, albumArtist: albumArtist,
                                                   album: album, title: title)))
        }
        return rendered.joined(separator: "/") + `extension`
    }

    /// JavaScript's `a || b` for text: an empty string counts as not given.
    private static func filled(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private static func withoutExtension(_ fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: ".") else { return fileName }
        return String(fileName[..<dot])
    }

    private static func render(_ segment: String, _ tags: TrackTags, artist: String, albumArtist: String,
                               album: String, title: String) -> String {
        let movement = tags.text(.movementName).flatMap { JSText.trimming($0).isEmpty ? nil : $0 } ?? title
        let year = tags.whole(.year)
        let rendered = segment
            .replacingOccurrences(of: "{albumartist}", with: albumArtist)
            .replacingOccurrences(of: "{artist}", with: artist)
            .replacingOccurrences(of: "{album}", with: album)
            .replacingOccurrences(of: "{movement}", with: movement)
            .replacingOccurrences(of: "{work}", with: tags.text(.work) ?? "")
            .replacingOccurrences(of: "{title}", with: title)
            .replacingOccurrences(of: "{genre}", with: tags.text(.genre) ?? "")
            .replacingOccurrences(of: "{year}", with: year != 0 ? String(year) : "")
        return numberToken(numberToken(rendered, "track", tags.whole(.trackNumber)), "disc", tags.whole(.discNumber))
    }

    /// Puts a number in place of `{name}` or `{name:00}`, padded to the length of the format. With no
    /// number the token goes, and so does the separator it leaves at the start ("  - Title").
    private static func numberToken(_ input: String, _ name: String, _ value: Int) -> String {
        let open = "{" + name
        guard let start = input.range(of: open),
              let close = input[start.lowerBound...].firstIndex(of: "}") else { return input }

        let token = String(input[start.lowerBound...close])
        // Keeps {disc} from matching a longer token.
        let after = token[token.index(token.startIndex, offsetBy: open.count)]
        guard after == ":" || after == "}" else { return input }

        let format = token.firstIndex(of: ":").map { String(token[token.index(after: $0)..<token.index(before: token.endIndex)]) } ?? ""
        let digits = value > 0 ? String(value) : ""
        let text = value > 0 ? String(repeating: "0", count: max(0, format.count - digits.count)) + digits : ""
        let replaced = input.replacingOccurrences(of: token, with: text)
        guard text.isEmpty else { return replaced }

        var scalars = Substring(replaced).unicodeScalars[...]
        while let first = scalars.first, JSText.isSpace(first) || first == "-" || first == "_" || first == "." {
            scalars.removeFirst()
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

/// JavaScript's white space and trim, so names come out as the web and the desktop make them.
enum JSText {
    /// The characters JavaScript's `\s` matches: the space separators, tab, the line breaks, and U+FEFF.
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x2028, 0x2029, 0xFEFF: true
        default: scalar.properties.generalCategory == .spaceSeparator
        }
    }

    static func trimming(_ text: String) -> String {
        trimmingEnd(String(String.UnicodeScalarView(text.unicodeScalars.drop(while: isSpace))))
    }

    static func trimmingEnd(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}
