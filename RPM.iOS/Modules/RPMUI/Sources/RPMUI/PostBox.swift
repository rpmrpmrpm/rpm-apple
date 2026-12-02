import SwiftUI
import RPMKit

/// How a post or a reply went: posted; held back because the server finds it may offend, for the writer to decide
/// (`PersonPage.post(song:ask:)` with `ask`); failed, and the page says why; or there was nothing to send.
public enum PostResult: Sendable {
    case posted, mayOffend, failed, nothing
}

/// The box a post is written in: the words, the Post key, and while something plays, the switch that adds that song.
/// The reader's own profile page, the Feed tab and the profile setup's last step all draw it, over the same draft, so
/// a post started on one is still there on the others. It is the Android app's `PostBox`.
public struct PostBox: View {
    @Binding private var draft: String
    @Binding private var withSong: Bool
    private let playing: RPMSong?
    private let sending: Bool
    private let onSend: (() -> Void)?

    /// Whether the words are being typed: the keyboard is up for this box.
    @FocusState private var typing: Bool

    /// Raised by the page around the box when it is tapped outside the box. See ``View/letsThePostBoxGo()``.
    @Environment(\.postBoxLetGo) private var letGo

    /// - Parameters:
    ///   - playing: the song on this phone now, for the switch; nil when nothing plays, and the switch is not shown.
    ///   - sending: a post is on its way; the key shows a wheel and waits.
    ///   - onSend: sends the draft. Nil leaves the Post key out: the profile setup posts with its own key at the foot.
    public init(draft: Binding<String>, withSong: Binding<Bool>, playing: RPMSong?, sending: Bool,
                onSend: (() -> Void)?) {
        self._draft = draft
        self._withSong = withSong
        self.playing = playing
        self.sending = sending
        self.onSend = onSend
    }

    private var canSend: Bool {
        !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("", text: $draft,
                          prompt: Text(Loc.get("Rpm_Profile_PostPrompt"))
                              .foregroundStyle(RPMInk.white(0x66 / 255)),
                          axis: .vertical)
                    .lineLimit(1...6)
                    .font(RPMFont.display(15))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .focused($typing)
                    .padding(.vertical, 6)
                    // The server takes no more than this, so a long post is not refused after it
                    // was typed.
                    .onChange(of: draft) { _, typed in
                        if typed.count > RPMCommunityClient.longestWallPost {
                            draft = String(typed.prefix(RPMCommunityClient.longestWallPost))
                        }
                    }

                if let onSend {
                    Button(action: onSend) {
                        if sending {
                            ProgressView().tint(.white).scaleEffect(0.7)
                        } else {
                            Text(Loc.get("Rpm_Profile_Post"))
                        }
                    }
                    .buttonStyle(RPMGlassButton(.primary, radius: 15, height: 32,
                                                stretches: false, inset: 14, size: 13))
                    .disabled(!canSend)
                }
            }

            // Only while something plays: there is nothing to add otherwise.
            if let playing {
                Toggle(isOn: $withSong) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Loc.get("Rpm_Profile_WithSong"))
                            .font(RPMFont.display(12))
                            .foregroundStyle(RPMInk.white(0xB3 / 255))
                        Text(songLine(playing))
                            .font(RPMFont.display(11))
                            .foregroundStyle(RPMInk.white(0x77 / 255))
                            .lineLimit(1)
                    }
                }
                .rpmControlTint()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background {
            let card = RoundedRectangle(cornerRadius: 14, style: .continuous)
            card.fill(RPMInk.white(0x14 / 255))
                .overlay { card.strokeBorder(RPMInk.glassEdge, lineWidth: 1) }
        }
        // Where the box stands while it is typed in, so a tap outside it lets it go. Nothing while it rests.
        .background {
            GeometryReader { box in
                Color.clear.preference(key: PostBoxFrame.self, value: typing ? box.frame(in: .global) : .null)
            }
        }
        // A tap outside the box: the keyboard goes and the box rests. The words stay, to go on with later.
        .onChange(of: letGo) { _, _ in typing = false }
    }
}

/// Where the post box stands on the screen while it is typed in, in the screen's own coordinates; null while it rests.
struct PostBoxFrame: PreferenceKey {
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}

private struct PostBoxLetGoKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    /// Raised by one each time the page around a post box is tapped outside it. See ``View/letsThePostBoxGo()``.
    var postBoxLetGo: Int {
        get { self[PostBoxLetGoKey.self] }
        set { self[PostBoxLetGoKey.self] = newValue }
    }
}

/// See ``View/letsThePostBoxGo()``.
private struct LetsThePostBoxGo: ViewModifier {
    /// The box's frame while it is typed in; null while it rests.
    @State private var box: CGRect = .null
    @State private var letGo = 0

    func body(content: Content) -> some View {
        content
            .environment(\.postBoxLetGo, letGo)
            .onPreferenceChange(PostBoxFrame.self) { box = $0 }
            // Alongside the page's own taps and not instead of them: the tap outside also does what it does,
            // as a tap does anywhere on iOS while the keyboard is up. Only while the box is typed in.
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .global)
                    .onEnded { tap in
                        if !box.isNull, !box.contains(tap.location) { letGo += 1 }
                    },
                including: box.isNull ? .subviews : .all)
            // Scrolling the page lets the box go too.
            .scrollDismissesKeyboard(.immediately)
    }
}

extension View {
    /// A page with a post box in it (the Feed tab, the reader's own profile page): a tap anywhere outside the box, or a
    /// scroll, lets the box go. The keyboard hides and the box rests as before it was tapped; what was typed stays.
    func letsThePostBoxGo() -> some View {
        modifier(LetsThePostBoxGo())
    }
}
