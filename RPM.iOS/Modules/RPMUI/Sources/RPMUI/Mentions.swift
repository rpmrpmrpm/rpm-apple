import SwiftUI
import RPMKit

// The @mentions in a post, and the developers' mark. The Android app's `Mentions.kt` draws the same.

private struct MentionOpenerKey: EnvironmentKey {
    static var defaultValue: ((String) -> Void)? { nil }
}

extension EnvironmentValues {
    /// Opens the page of the person an @mention names, by their username, lower case. The app sets it once for the
    /// pages that show posts: it asks the server whose username it is (``RPMCommunityClient/person(username:)``)
    /// and opens that person's page. Nil where nothing can be opened; a mention is then coloured but not tappable.
    public var openMention: ((String) -> Void)? {
        get { self[MentionOpenerKey.self] }
        set { self[MentionOpenerKey.self] = newValue }
    }
}

/// The words of a post or a reply, with every @mention (``RPMMentions``) in the app's cyan and semibold. A tap on a
/// mention opens that person's page (``SwiftUI/EnvironmentValues/openMention``). The rest of the text passes its
/// taps on, so a tap there still opens the post.
///
/// The text is in the display face at `size`; the caller sets its colour, as for any `Text`. A mention keeps its own
/// colour.
struct PostText: View {
    private let text: String
    private let size: CGFloat

    @Environment(\.openMention) private var openMention

    init(_ text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }

    /// A mention is a link to this scheme, with the username after it. Only this view opens it.
    private static let scheme = "rpm-mention"

    var body: some View {
        let mentions = RPMMentions.find(in: text)
        if mentions.isEmpty {
            Text(text).font(RPMFont.display(size))
        } else {
            Text(marked(mentions))
                .font(RPMFont.display(size))
                // A link is drawn in the tint, whatever colour its run carries.
                .tint(RPMInk.cyan)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == Self.scheme else { return .systemAction }
                    let username = String(url.absoluteString.dropFirst(Self.scheme.count + 1))
                    openMention?(username)
                    return .handled
                })
        }
    }

    private func marked(_ mentions: [RPMMention]) -> AttributedString {
        var out = AttributedString()
        var at = text.startIndex
        for mention in mentions {
            out.append(AttributedString(String(text[at..<mention.range.lowerBound])))
            var name = AttributedString(String(text[mention.range]))
            name.foregroundColor = RPMInk.cyan
            name.font = RPMFont.text(size, weight: .semibold)
            if openMention != nil {
                name.link = URL(string: Self.scheme + ":" + mention.username)
            }
            out.append(name)
            at = mention.range.upperBound
        }
        out.append(AttributedString(String(text[at...])))
        return out
    }
}

/// The colour of an author's name: a developer's in the developers' colour, a supporter's in gold, anyone else's
/// white. A developer who also supports rpm is drawn as a developer.
func authorInk(developer: Bool, gold: Bool) -> Color {
    if developer { return RPMInk.developer }
    return gold ? RPMInk.gold : .white
}

/// The mark after a developer's name: the code glyph in the developers' colour. Developers are made only on the
/// admin site.
struct DeveloperMark: View {
    var size: CGFloat = 11

    var body: some View {
        Text(Glyph.code)
            .font(RPMFont.icon(size))
            .foregroundStyle(RPMInk.developer)
            .accessibilityLabel(Loc.get("Profile_Developer"))
    }
}

/// The pill under a developer's name on their own page: the code glyph and "rpm developer".
struct DeveloperPill: View {
    var body: some View {
        let pill = Capsule(style: .continuous)
        HStack(spacing: 7) {
            Text(Glyph.code).font(RPMFont.icon(11))
            Text(Loc.get("Profile_Developer")).font(RPMFont.text(13, weight: .semibold))
        }
        .foregroundStyle(RPMInk.developer)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background { pill.fill(RPMInk.developer.opacity(0.14)) }
        .overlay { pill.strokeBorder(RPMInk.developer.opacity(0.6), lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}
