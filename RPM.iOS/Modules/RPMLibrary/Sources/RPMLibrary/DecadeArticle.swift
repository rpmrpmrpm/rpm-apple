import Foundation
import RPMKit

/// The article that goes with a decade list: what the decade was known for in music, or what one
/// genre did in it.
///
/// This is a port of the desktop's `DecadeArticleText` and of the key rule in `DecadeCanon`, in
/// `RPM.Core`. The text is in `scripts/strings.json`, under `DecadeArticle_1980` for a decade and
/// `DecadeArticle_1980_HipHopRap` for a genre in it, in every language the app speaks. Change the
/// key rule in all three apps together.
///
/// The first paragraph is a lead written to stand alone under the list's name. The rest opens with
/// Read more.
public enum DecadeArticle {
    /// The whole article for a generated list, or nil for a list that is not a decade's own list.
    ///
    /// - Parameters:
    ///   - kind: the cut's kind, as the computer sends it. Only `Decade` has an article.
    ///   - genre: the genre the list is narrowed to, or nil for the whole decade.
    ///   - decade: the first year of the decade.
    public static func text(kind: String, genre: String?, decade: Int) -> String? {
        guard kind == "Decade", decade > 0 else { return nil }
        let key = key(decade: decade, genre: genre)
        let text = Loc.get(key).trimmingCharacters(in: .whitespacesAndNewlines)

        // A key with no text comes back as the key: an app whose strings are older than the lists
        // the computer sent. A key on screen says nothing to a listener.
        return text.isEmpty || text == key ? nil : text
    }

    /// The string key of the article about one decade, or about one genre in it.
    public static func key(decade: Int, genre: String?) -> String {
        guard let genre else { return "DecadeArticle_\(decade)" }
        return "DecadeArticle_\(decade)_\(slug(genre))"
    }

    /// A genre as a part of a string key: its letters and digits, each word starting with a
    /// capital. "Hip-Hop / Rap" is "HipHopRap", and "R&B" is "RB".
    public static func slug(_ genre: String) -> String {
        var slug = ""
        var wordStart = true
        for c in genre {
            guard c.isASCII, c.isLetter || c.isNumber else {
                wordStart = true
                continue
            }
            slug.append(wordStart ? Character(c.uppercased()) : c)
            wordStart = false
        }
        return slug
    }
}
