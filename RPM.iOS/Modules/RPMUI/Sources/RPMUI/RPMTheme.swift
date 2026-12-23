import SwiftUI
import UIKit
import RPMSharedUI
import RPMKit
import RPMLibrary
import CoreText
import Foundation

/// The app's own ink and surfaces. They come from `RPM.Mobile/Themes/RPMTheme.xaml`.
///
/// **Not named `RPM`**, because that is the app target's own module name. A type with that name
/// would be ambiguous with the module in every file of the app itself.
///
/// Every value here is the one in that file, converted from ARGB hex. The values are not
/// re-chosen and not rounded to something tidier: the phone app and the desktop app should look
/// the same, and a card that is a little lighter on one of them looks like a mistake on the
/// other.
public enum RPMInk {
    /// The ground the whole app is drawn on. `#0E1520`.
    public static let ground = Color(red: 0x0E / 255, green: 0x15 / 255, blue: 0x20 / 255)

    /// `#FF6B6B`. It is the only colour in the app that carries a meaning.
    public static let red = Color(red: 1, green: 0x6B / 255, blue: 0x6B / 255)

    /// The supporter's gold: a supporter's name on their page, beside the gold badge (``SupporterMark``).
    public static let gold = Color(red: 0xEB / 255, green: 0xC6 / 255, blue: 0x5A / 255)

    /// The one accent colour that the app has of its own. It is used rarely: for the supporter's
    /// metal and for an @mention in a post (``PostText``). All other colour comes from the record that is playing.
    public static let cyan = Color(red: 0x04 / 255, green: 0xC8 / 255, blue: 1)

    /// The developers' colour, `#6CF0C2`: a developer's name and their code mark (``DeveloperMark``), where a
    /// supporter's name is gold. The Android app's `DEVELOPER` is the same value.
    public static let developer = Color(red: 0x6C / 255, green: 0xF0 / 255, blue: 0xC2 / 255)

    /// The wash on the selected key of a two-key switch: the desktop's `SelectedSegment`, the
    /// deep end of the brand gradient (`#0371D0`) at alpha 0x3A.
    static let selectedWash = Color(red: 0x03 / 255, green: 0x71 / 255, blue: 0xD0 / 255)
        .opacity(0x3A / 255)

    /// White at some fraction, which is what almost everything here is. The alpha is the leading
    /// hex byte of the XAML value divided by 255, so a value can be read from the theme file and
    /// typed in directly.
    public static func white(_ alpha: Double) -> Color { Color.white.opacity(alpha) }

    // ── glass ──

    /// The wash over the live blur, and the ONE value for it. Every card uses it, and so does the
    /// chrome at the foot before iOS 26 (on iOS 26 the chrome is Liquid Glass).
    ///
    /// It is black and not the desktop's white `#38FFFFFF`, because what is under it is a plain
    /// dark blur (see `RPMFrost`) and not the system's material. A white frost over the material
    /// would be two frosts, and the card would be a grey slab with the record hidden behind it.
    static let glassWash = Color.black.opacity(0x22 / 255)

    /// A settings section's fill: white at 7%, flat, over the page. This is the iOS 26 grouped
    /// section, which is a plain panel and not glass.
    static let sectionFill = white(0x12 / 255)

    /// The card's edge: almost transparent at the top, with a little more light along the bottom.
    /// This is the opposite way round from the sheen, and it makes a flat rectangle look like it
    /// has thickness.
    static let cardBorder = LinearGradient(
        stops: [.init(color: white(0x05 / 255), location: 0),
                .init(color: white(0x12 / 255), location: 0.5),
                .init(color: white(0x24 / 255), location: 1)],
        startPoint: .top, endPoint: .bottom)

    /// The hairline every glass face wears. `#22FFFFFF`.
    static let glassEdge = white(0x22 / 255)

    /// A brighter frost, for the primary button.
    static let primaryFace = white(0x33 / 255)

    /// The quiet one, for any button that is not the single main action of a screen.
    static let ghostFace = white(0x14 / 255)
}

// ── glass on glass ──

/// Whether a view is drawn on a glass surface. Every glass surface in this file sets it for what
/// it holds, and every glass face in this file reads it.
///
/// **No glass on glass.** This is Apple's rule for Liquid Glass (WWDC25, "Meet Liquid Glass"): a
/// control placed on glass uses a fill, not a second layer of the material. So a face on glass
/// draws ``GlassFill`` instead, which is the translucent white and hairline that the faces use
/// before iOS 26. Without this, the buttons, keys and fields of a popup card would be glass on
/// a glass card.
///
/// It is file-private, so only the faces and surfaces in this file can read or set it. A new glass
/// face belongs in this file for that reason.
///
/// The value flows to everything a surface holds, overlays included. Every popup card is mounted
/// over a page or the root view, and that keeps its own card as glass: one mounted inside another
/// card or inside the chrome's capsule is drawn as a fill.
private struct OnGlassKey: EnvironmentKey {
    static let defaultValue = false
}

fileprivate extension EnvironmentValues {
    var onGlass: Bool {
        get { self[OnGlassKey.self] }
        set { self[OnGlassKey.self] = newValue }
    }
}

/// What a glass face draws on glass, and what the button and field faces draw before iOS 26: a
/// flat translucent fill with the glass hairline, and a white veil while pressed.
///
/// The colour the user chose (``AppColour``) is a wash over the fill.
private struct GlassFill<S: InsettableShape>: ViewModifier {
    let shape: S
    let fill: Color
    let pressed: Bool

    @AppStorage(AppColour.key) private var colour = ""

    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(fill)
                if let tint = AppColour.shown(colour) { shape.fill(tint.opacity(AppColour.onFill)) }
                if pressed { shape.fill(RPMInk.white(0x28 / 255)) }
            }
            .overlay { shape.strokeBorder(RPMInk.glassEdge, lineWidth: 1) }
    }
}

// ── the card ──

/// A panel that floats over the page: a picker, a sheet's body, a notice.
///
/// Liquid Glass on iOS 26 and later. Before iOS 26 it is the app's frost (`RPMFrost`, the same
/// blur that the chrome uses) with the wash and the card's edge over it.
///
/// Everything on the card is on glass, so its buttons, keys and fields draw a fill and not glass.
/// See `OnGlassKey`.
public struct GlassCard: ViewModifier {
    private let radius: CGFloat

    @Environment(\.onGlass) private var onGlass

    /// The colour the user chose for the glass. See ``AppColour``.
    @AppStorage(AppColour.key) private var colour = ""

    public init(radius: CGFloat = 18) { self.radius = radius }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    public func body(content: Content) -> some View {
        let held = content.environment(\.onGlass, true)

        if onGlass {
            held.modifier(GlassFill(shape: shape, fill: RPMInk.ghostFace, pressed: false))
        } else if #available(iOS 26, *) {
            held.glassEffect(.regular.tint(AppColour.shown(colour)?.opacity(AppColour.onGlass)),
                             in: shape)
        } else {
            held
                .background {
                    RPMFrost().clipShape(shape)
                    shape.fill(RPMInk.glassWash)
                    if let tint = AppColour.shown(colour) { shape.fill(tint.opacity(AppColour.onFill)) }
                }
                .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
                .clipShape(shape)
        }
    }
}

extension View {
    public func rpmGlassCard(radius: CGFloat = 18) -> some View {
        modifier(GlassCard(radius: radius))
    }

    /// A settings section: a flat translucent panel with no border and no glass, as iOS 26 draws
    /// the section of a grouped list. Use it for content on a page. ``rpmGlassCard(radius:)`` is
    /// for what floats over a page.
    ///
    /// The colour the user chose (``AppColour``) is a light wash over the panel.
    public func rpmSection() -> some View {
        modifier(SectionFace())
    }
}

private struct SectionFace: ViewModifier {
    @AppStorage(AppColour.key) private var colour = ""

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return content.background {
            shape.fill(RPMInk.sectionFill)
            if let tint = AppColour.shown(colour) { shape.fill(tint.opacity(AppColour.onSection)) }
        }
    }
}

// ── buttons ──

/// A glass face in the button's own rounded rectangle.
///
/// On iOS 26 and later it is Liquid Glass, which reacts to a press itself. The primary weight is
/// tinted white so that it stands out from the ghost one. Before iOS 26 it is a frosted face with
/// a hairline, and a press shows as a white veil. The stock button lights up in the system
/// accent, which this design does not use, so the stock button is not used.
///
/// On a glass card it is the frosted face on every iOS version. See `OnGlassKey`.
public struct RPMGlassButton: ButtonStyle {
    public enum Weight { case primary, ghost }

    @Environment(\.isEnabled) private var enabled

    private let weight: Weight
    private let radius: CGFloat
    private let height: CGFloat
    private let stretches: Bool
    private let inset: CGFloat

    /// - Parameters:
    ///   - stretches: whether it takes the whole width it is offered. True for the one key that
    ///     a screen is about, such as Play or Sign in. **False beside another key**: a button as
    ///     wide as the space it happens to get has a size that says nothing about what it does.
    public init(_ weight: Weight = .ghost, radius: CGFloat = 10, height: CGFloat = 44,
                stretches: Bool = true, inset: CGFloat = 20, size: CGFloat = 15) {
        self.weight = weight
        self.radius = radius
        self.height = height
        self.stretches = stretches
        self.inset = inset
        self.size = size
    }

    /// Set here and not by the caller: a `ButtonStyle` puts its font on the label, which is inside
    /// whatever the call site asked for, so a `.font` on the button never wins.
    private let size: CGFloat

    private var ink: Color { weight == .primary ? RPMInk.white(0xF5 / 255) : RPMInk.white(0xF0 / 255) }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return configuration.label
            .font(RPMFont.text(size, weight: .semibold))
            .foregroundStyle(ink)
            // The glass stays lit and only the label greys out. This is the desktop's rule: a
            // disabled button that goes dark looks like a hole in the card.
            .opacity(enabled ? 1 : 0.35)
            // Padding INSIDE the fill, not outside it. Done the other way, the button asks for
            // the whole width it was offered and then adds `inset` points on each side. In a
            // scroll view that makes the page too wide, and everything centred in it sits off
            // to one side.
            .padding(.horizontal, inset)
            .frame(maxWidth: stretches ? .infinity : nil, minHeight: height)
            .contentShape(shape)
            .modifier(Face(shape: shape, weight: weight, pressed: configuration.isPressed))
    }

    private struct Face: ViewModifier {
        let shape: RoundedRectangle
        let weight: Weight
        let pressed: Bool

        @Environment(\.onGlass) private var onGlass

        /// The colour the user chose for the glass. See ``AppColour``.
        @AppStorage(AppColour.key) private var colour = ""

        private var fill: GlassFill<RoundedRectangle> {
            GlassFill(shape: shape, fill: weight == .primary ? RPMInk.primaryFace : RPMInk.ghostFace,
                      pressed: pressed)
        }

        func body(content: Content) -> some View {
            let held = content.environment(\.onGlass, true)

            if onGlass {
                held.modifier(fill)
            } else if #available(iOS 26, *) {
                let tint = AppColour.shown(colour)
                held.glassEffect(weight == .primary
                                     ? .regular.tint(tint?.opacity(AppColour.onPill)
                                                        ?? RPMInk.primaryFace).interactive()
                                     : .regular.tint(tint?.opacity(AppColour.onGlass)).interactive(),
                                 in: shape)
            } else {
                held.modifier(fill)
            }
        }
    }
}

/// A round glass key: close, back, the stage's keys. The label brings its own glyph, size and
/// colour; this style sets the circle and the glass.
public struct RPMGlassKey: ButtonStyle {
    private let edge: CGFloat

    public init(edge: CGFloat = 40) { self.edge = edge }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: edge, height: edge)
            .contentShape(Circle())
            .rpmGlass(Circle())
            // Liquid Glass reacts to a press itself; the frost before iOS 26 does not.
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// The back key: the chevron on a glass circle. Every page and sheet that steps back uses this
/// one, so they cannot drift apart.
public struct RPMBackKey: View {
    /// The space between the key and a title beside it.
    public static let besideTitle: CGFloat = 12

    private let label: String
    private let action: () -> Void

    /// - Parameter label: what VoiceOver reads. Each page says where back goes, so it is passed in.
    public init(label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(Glyph.back)
                .font(RPMFont.icon(15))
                .foregroundStyle(RPMInk.white(0xB8 / 255))
        }
        .buttonStyle(RPMGlassKey(edge: 40))
        .accessibilityLabel(label)
    }
}

extension View {
    /// Floats a back key over the top left of a page with no header, in the row that
    /// ``RPMLayout/backRow`` keeps free under the status bar.
    public func rpmFloatingBack(_ key: RPMBackKey) -> some View {
        overlay(alignment: .topLeading) {
            key
                .frame(height: RPMLayout.backRow)
                .padding(.leading, RPMLayout.margin)
        }
    }
}

/// The chrome's glass in `shape`. See ``SwiftUI/View/rpmGlass(_:)``.
private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S

    @Environment(\.onGlass) private var onGlass

    /// The colour the user chose for the glass. See ``AppColour``.
    @AppStorage(AppColour.key) private var colour = ""

    func body(content: Content) -> some View {
        let held = content.environment(\.onGlass, true)

        if onGlass {
            held.modifier(GlassFill(shape: shape, fill: RPMInk.ghostFace, pressed: false))
        } else if #available(iOS 26, *) {
            held.glassEffect(.regular.tint(AppColour.shown(colour)?.opacity(AppColour.onGlass))
                                 .interactive(),
                             in: shape)
        } else {
            held.background {
                ZStack {
                    RPMFrost()
                    shape.fill(RPMInk.glassWash)
                    if let tint = AppColour.shown(colour) { shape.fill(tint.opacity(AppColour.onFill)) }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(RPMInk.white(0x1A / 255), lineWidth: 1) }
            }
        }
    }
}

extension View {
    /// The chrome's glass in `shape`: Liquid Glass on iOS 26 and later, and the app's frost with a
    /// hairline edge before it. On another glass surface it is a fill instead (see `OnGlassKey`).
    func rpmGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(GlassSurface(shape: shape))
    }

    /// A row of plain header keys on one glass capsule, the way iOS groups the buttons
    /// in a toolbar. The keys inside keep `.plain` and a 40-point square frame.
    public func rpmGlassGroup() -> some View {
        padding(.horizontal, 2).rpmGlass(Capsule())
    }
}

// ── text ──

extension View {
    /// The small line under a title: quiet, semibold, and set solid.
    ///
    /// **Solid on purpose.** The Uno app's own style asks for 0.08 em of letter spacing here, but
    /// its renderer does not show it: "Continue with" on its sign-in card is drawn with no
    /// spacing at all. If the value is used as written, Core Text spreads every letter apart,
    /// which looks like spaced-out text beside a title that is not. The same applies to
    /// `RPMFont.headerTracking`.
    public func rpmKicker() -> some View {
        font(RPMFont.text(11, weight: .semibold))
            .tracking(0)
            .foregroundStyle(RPMInk.white(0x88 / 255))
            // The artist page's soft outline, where it asks for it. See ``TextFeatherKey``.
            .feathered()
    }
}

/// A text field's face: the ghost button's glass, in the field's own rounded rectangle.
///
/// Liquid Glass on iOS 26 and later, as every key in the app is, so a field and the button
/// beside it are one material. Before iOS 26 it is the ghost button's frosted face and hairline.
/// The field does not draw its own dark fill or a hairline that brightens towards the bottom,
/// because that looks like altered glass.
///
/// On a glass card it is the ghost face on every iOS version, as the buttons beside it are.
/// See `OnGlassKey`.
public struct RPMFieldFace: ViewModifier {
    private let radius: CGFloat

    @Environment(\.onGlass) private var onGlass

    public init(radius: CGFloat) { self.radius = radius }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let held = content.environment(\.onGlass, true)

        if onGlass {
            held.modifier(GlassFill(shape: shape, fill: RPMInk.ghostFace, pressed: false))
        } else if #available(iOS 26, *) {
            held.glassEffect(.regular.interactive(), in: shape)
        } else {
            held.modifier(GlassFill(shape: shape, fill: RPMInk.ghostFace, pressed: false))
        }
    }
}

/// A field on its glass face, sized to the 44pt touch target.
///
/// **A fixed height, not a minimum.** A field never changes height between empty and typed in.
public struct RPMFieldStyle: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        content
            .font(RPMFont.display(15))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .modifier(RPMFieldFace(radius: 10))
    }
}

/// The search box shared by the records wall and the artists page.
///
/// It has no clear key: the pages put their close key right beside the box, and a second cross
/// there is one too many. Its height is set here, so it matches that key.
public struct RPMSearchBox: View {
    /// The box's height, the same as the glass close key that the pages put beside it.
    public static let height: CGFloat = 38

    @Binding private var text: String
    private let prompt: String
    private let typing: FocusState<Bool>.Binding

    public init(text: Binding<String>, prompt: String, typing: FocusState<Bool>.Binding) {
        _text = text
        self.prompt = prompt
        self.typing = typing
    }

    public var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $text,
                      prompt: Text(prompt).foregroundStyle(RPMInk.white(0x77 / 255)))
                .font(RPMFont.display(14))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(typing)
                .submitLabel(.search)
                // The words are searched as they are typed, so Return has nothing left to
                // submit: it hides the keyboard and leaves the results visible.
                .onSubmit { typing.wrappedValue = false }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .rpmFieldFace(radius: 8)
    }
}

extension View {
    public func rpmField() -> some View { modifier(RPMFieldStyle()) }

    /// The face alone, for a field that lays out its own insides: a search box with a clear
    /// key in it.
    public func rpmFieldFace(radius: CGFloat) -> some View { modifier(RPMFieldFace(radius: radius)) }
}

// ── type ──

/// The app's faces, and the two glyph sets.
///
/// **Registered at runtime and not declared in the app's plist.** The fonts belong to this
/// package, and a package cannot write the app's `Info.plist`. The documented way in is
/// `CTFontManagerRegisterFontsForURL`, and the name to use afterwards is read from the file and
/// not written in the code. A family name with one wrong character falls back to the system
/// face and gives no warning.
public enum RPMFont {
    /// The body and display face. `Cabin`, the desktop's own.
    public static func display(_ size: CGFloat) -> Font { face(.cabinMedium, size) }
    public static func displayBold(_ size: CGFloat) -> Font { face(.cabinBold, size) }

    /// The body face for a size and a weight given as for the system face: `Cabin Medium`, and
    /// `Cabin Bold` from semibold up. The app ships Cabin in these two weights only. Every text in
    /// the app is set in Cabin; a script that Cabin does not have, such as Chinese, falls back to
    /// the system face letter by letter.
    public static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch weight {
        case .semibold, .bold, .heavy, .black: return displayBold(size)
        default: return display(size)
        }
    }

    /// The tab and page titles. `Thiamine RPM` draws its capitals at 0.247 of the em, against
    /// 0.70 for Cabin. The same size number is therefore nearly three times smaller in it, so
    /// this face is never given a body-text size.
    public static func header(_ size: CGFloat = 96) -> Font { face(.thiamine, size) }

    /// The letter spacing for the title face, which is none.
    ///
    /// **The face is already fitted.** The Uno app asks for 0.06 em on this same style, and the
    /// desktop app asks for the same on its dial labels, but neither renders it the way Core Text
    /// does. Here, even a third of that value spells the title out letter by letter. Drawn solid,
    /// "library" reads as a word and the tight letter pairs that the face was drawn with stay
    /// intact.
    ///
    /// It is kept as a function and not removed from the pages, so the spacing is one value in
    /// one place if this face is ever replaced by one that needs some.
    public static func headerTracking(_ size: CGFloat = 96) -> CGFloat { 0 }

    /// How much of the title face's descent a word leaves unused, in points.
    ///
    /// **The face reserves its descent for every word.** Thiamine's descent is 0.185 of the em,
    /// and the letters y, g and j reach all of it, so "library" uses the whole descent and
    /// "artists" uses none. If this is not corrected, the line under a title with no descender
    /// sits as far below the letters as the line under "library" sits below the tail of the y,
    /// and the two pages look like two different layouts.
    ///
    /// It is measured from the word's own glyphs and not assumed, so a title in any of the five
    /// languages gives its own answer.
    public static func headerDescentSlack(_ said: String, size: CGFloat = 96) -> CGFloat {
        loaded.descentSlack(said, size: size)
    }

    /// How far across the word the last letter that reaches below the baseline ends, in points
    /// from the word's start. Zero for a word with no descender.
    ///
    /// For ``PageHeading``, which sets the line under a title beside the last descender and not
    /// below it. It is measured from the word's own glyphs, like the slack above.
    public static func headerDescenderEnd(_ said: String, size: CGFloat = 96) -> CGFloat {
        loaded.descenderEnd(said, size: size)
    }

    /// How far across the word the first letter that reaches below the baseline starts, in
    /// points from the word's start. Zero for a word with no descender.
    ///
    /// For ``PageHeading``: a line short enough to end before this point is set under the title
    /// at the left, and not beside the last descender.
    public static func headerDescenderStart(_ said: String, size: CGFloat = 96) -> CGFloat {
        loaded.descenderStart(said, size: size)
    }

    /// A title cut into the parts the title face draws and the parts it has no letters for, such
    /// as Chinese. See ``HeaderRun``. A title the face draws whole is one run.
    public static func headerRuns(_ said: String, size: CGFloat = 96) -> [HeaderRun] {
        loaded.runs(said, size: size)
    }

    /// How tall the ink of an ideograph stands, as a share of the title face's capital height.
    ///
    /// **Not the same point size.** Thiamine's capitals are a quarter of the em, and an ideograph
    /// fills most of its em. A fallback face at the title's point size draws a Chinese title about
    /// three times too big. A square ideograph looks larger than a capital of the same height, but
    /// a lowercase title such as "settings" also reaches below the baseline, so the ideograph is
    /// made a little taller than the capitals. It still fits in the title's line box. Android's
    /// `IDEOGRAPH_OVER_CAPITAL` (HeaderText.kt) is the same value.
    static let ideographOverCapital: CGFloat = 1.15

    /// Font Awesome, solid and hollow. They are two separate faces, which is how a heart can show
    /// filled or empty without a change of colour, size or place.
    public static func icon(_ size: CGFloat) -> Font { face(.solid, size) }
    public static func iconOutline(_ size: CGFloat) -> Font { face(.regular, size) }

    /// The brand marks. They have their own face, separate from the solid one.
    public static func brand(_ size: CGFloat) -> Font { face(.brands, size) }

    public static var brandAvailable: Bool { name(of: .brands) != nil }

    // ── the files ──

    enum Face: String, CaseIterable {
        case cabinMedium = "Cabin-Medium"
        case cabinBold = "Cabin-Bold"
        case thiamine = "ThiamineRPM"
        case solid = "fa-solid-900"
        case regular = "fa-regular-400"
        case brands = "fa-brands-400"

        var suffix: String { self == .thiamine ? "otf" : "ttf" }
    }

    /// The registered name of the bold body face, for the one drawing that sets text into a
    /// picture and not into a view: see ``PlaylistFrame``.
    ///
    /// **The name and not a `Font`.** A cover's name is measured before it is drawn (the size is
    /// whatever makes a gauge as tall as the band), and SwiftUI's `Font` cannot be measured. It
    /// is nil where the face did not load, and the caller then asks for the system face instead
    /// of drawing nothing.
    static var boldFace: String? { name(of: .cabinBold) }

    /// The registered name of the body face that ``display(_:)`` draws, for text that is measured
    /// before it is drawn: see ``CentredAboutText``. Nil where the face did not load.
    static var mediumFace: String? { name(of: .cabinMedium) }

    /// Sets Cabin on the controls that SwiftUI draws with UIKit, where a `.font` does not reach:
    /// the segmented pickers. The menus that open from a `Menu` are the system's own and keep the
    /// system face. Called once, as the app starts.
    @MainActor
    public static func dressUIKit() {
        let segments = UISegmentedControl.appearance()
        segments.setTitleTextAttributes([.font: displayFace(13)], for: .normal)
        let bold = name(of: .cabinBold).flatMap { UIFont(name: $0, size: 13) }
            ?? .systemFont(ofSize: 13, weight: .semibold)
        segments.setTitleTextAttributes([.font: bold], for: .selected)
    }

    /// The body face as a UIKit font, for text that UIKit lays out (``WrappedText``).
    static func displayFace(_ size: CGFloat) -> UIFont {
        guard let name = name(of: .cabinMedium), let font = UIFont(name: name, size: size) else {
            return .systemFont(ofSize: size, weight: .medium)
        }
        return font
    }

    private static func face(_ which: Face, _ size: CGFloat) -> Font {
        guard let name = name(of: which) else { return .system(size: size) }
        return .custom(name, size: size)
    }

    /// Each face is loaded once, on first use. A face that nobody asks for is never read from
    /// disk. On a phone that is the difference between a launch that reads about two megabytes
    /// of fonts and one that reads about eighty kilobytes.
    private static let loaded = Registry()

    private static func name(of face: Face) -> String? { loaded.name(of: face) }

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [Face: String?] = [:]

        /// Measured words, by size and word. A title is measured on every pass of its header's
        /// body, and the answer for one word never changes.
        private var inks: [String: Ink] = [:]

        /// Titles cut into runs (``HeaderRun``), by size and word.
        private var cut: [String: [HeaderRun]] = [:]

        /// What a word's ink does below the baseline. See ``measure(_:size:name:)``.
        private struct Ink {
            let start: CGFloat
            let end: CGFloat
            let slack: CGFloat
        }

        func name(of face: Face) -> String? {
            lock.withLock { name(of: face, locked: true) }
        }

        /// - Parameter locked: passed in and not defaulted, because the lock is not recursive
        ///   and only the caller knows whether it already holds the lock. `descentSlack` measures
        ///   inside the lock and needs the face's name there.
        func name(of face: Face, locked: Bool) -> String? {
            if let already = known[face] { return already }

            let found = Self.register(face)
            known[face] = found
            return found
        }

        /// The part of the face's descent that this word does not reach into.
        ///
        /// The ink is measured and not the line box. That is the whole point: the line box has
        /// the same depth for every word.
        func descentSlack(_ said: String, size: CGFloat) -> CGFloat {
            ink(said, size: size).slack
        }

        func descenderEnd(_ said: String, size: CGFloat) -> CGFloat {
            ink(said, size: size).end
        }

        func descenderStart(_ said: String, size: CGFloat) -> CGFloat {
            ink(said, size: size).start
        }

        func runs(_ said: String, size: CGFloat) -> [HeaderRun] {
            lock.withLock { runs(said, size: size, locked: true) }
        }

        /// - Parameter locked: see ``name(of:locked:)``.
        private func runs(_ said: String, size: CGFloat, locked: Bool) -> [HeaderRun] {
            let asked = "\(size)|\(said)"
            if let already = cut[asked] { return already }

            let answer = Self.split(said, size: size, name: name(of: .thiamine, locked: true))
            cut[asked] = answer
            return answer
        }

        /// What a title's ink does below the baseline, measured once for each word and size.
        private func ink(_ said: String, size: CGFloat) -> Ink {
            lock.withLock {
                let asked = "\(size)|\(said)"
                if let already = inks[asked] { return already }

                let answer = Self.measure(runs(said, size: size, locked: true), size: size,
                                          name: name(of: .thiamine, locked: true))
                inks[asked] = answer
                return answer
            }
        }

        /// The ink of a title below the baseline: how deep it goes, and the left-hand edge of the
        /// first glyph that goes below the baseline and the right-hand edge of the last one.
        ///
        /// Each glyph is measured in the font that Core Text draws it with, so a letter from a
        /// fallback face is measured in that face. A run that is lifted (``HeaderRun/lift``) is
        /// measured where it is drawn.
        private static func measure(_ runs: [HeaderRun], size: CGFloat, name: String?) -> Ink {
            guard let name else { return Ink(start: 0, end: 0, slack: 0) }

            let font = CTFontCreateWithName(name as CFString, size, nil)
            let liftKey = NSAttributedString.Key(liftName)
            let text = NSMutableAttributedString()
            for run in runs {
                text.append(NSAttributedString(string: run.text, attributes: [
                    .font: CTFontCreateWithName(name as CFString, run.size, nil),
                    liftKey: NSNumber(value: Double(run.lift)),
                ]))
            }
            let line = CTLineCreateWithAttributedString(text)

            var start: CGFloat = .infinity
            var end: CGFloat = 0
            var depth: CGFloat = 0
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }

                let attributes = CTRunGetAttributes(run) as NSDictionary
                let runFont = attributes[kCTFontAttributeName] as! CTFont? ?? font
                let lift = CGFloat((attributes[liftName] as? NSNumber)?.doubleValue ?? 0)

                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                var ink = [CGRect](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, glyphs, &ink, count)

                for i in 0..<count where !ink[i].isEmpty {
                    let bottom = ink[i].minY + lift
                    depth = max(depth, -bottom)

                    // Half a point below the baseline, so a round letter that dips slightly under
                    // it is not counted as a descender.
                    if bottom < -0.5 {
                        start = min(start, positions[i].x + ink[i].minX)
                        end = max(end, positions[i].x + ink[i].maxX)
                    }
                }
            }
            return Ink(start: start.isFinite ? max(0, start) : 0, end: start.isFinite ? end : 0,
                       slack: max(0, CTFontGetDescent(font) - depth))
        }

        /// The attribute that carries a run's lift into the measured line.
        private static let liftName = "RPMHeaderLift"

        /// The title cut into the letters the face has and the letters it lacks. A space stays in
        /// the run it is in. The text is composed first, so an accent typed as a separate mark is
        /// looked up as the one letter the face has.
        private static func split(_ said: String, size: CGFloat, name: String?) -> [HeaderRun] {
            let whole = [HeaderRun(text: said, size: size, lift: 0, inTitleFace: true)]
            guard let name, !said.isEmpty else { return whole }

            let font = CTFontCreateWithName(name as CFString, size, nil)
            var parts: [(text: String, has: Bool)] = []
            for letter in said.precomposedStringWithCanonicalMapping {
                let has = letter.isWhitespace || Self.has(font, letter)
                if let last = parts.last, last.has == has || letter.isWhitespace {
                    parts[parts.count - 1].text.append(letter)
                } else {
                    parts.append((text: String(letter), has: has))
                }
            }
            guard parts.contains(where: { !$0.has }) else { return whole }

            let capital = CTFontGetCapHeight(font)
            return parts.map { part in
                part.has ? HeaderRun(text: part.text, size: size, lift: 0, inTitleFace: true)
                         : Self.standIn(part.text, font: font, size: size, capital: capital)
            }
        }

        /// Whether the face itself has this letter. Core Text does not fall back here.
        private static func has(_ font: CTFont, _ letter: Character) -> Bool {
            let units = Array(String(letter).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count)
        }

        /// A run that the title face lacks, sized for the face Core Text draws it with.
        ///
        /// Ideographs are sized by the ink of a plain one, and lifted so it stands on the
        /// baseline (see ``RPMFont/ideographOverCapital``). Other scripts are sized so the
        /// stand-in face's capitals are as tall as the title face's.
        private static func standIn(_ text: String, font: CTFont, size: CGFloat,
                                    capital: CGFloat) -> HeaderRun {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: text, attributes: [.font: font]))
            let first = (CTLineGetGlyphRuns(line) as? [CTRun])?.first
            let drawn = first.map { CTRunGetAttributes($0) as NSDictionary }
                .flatMap { $0[kCTFontAttributeName] as! CTFont? } ?? font

            if text.unicodeScalars.contains(where: isIdeographic), let ink = ideographInk(drawn) {
                let scale = capital * RPMFont.ideographOverCapital / ink.height
                return HeaderRun(text: text, size: size * scale, lift: -ink.minY * scale,
                                 inTitleFace: false)
            }

            let theirs = CTFontGetCapHeight(drawn)
            let scale = theirs > 0 ? capital / theirs : 1
            return HeaderRun(text: text, size: size * scale, lift: 0, inTitleFace: false)
        }

        /// The ink of the ideograph for "country", a plain square one, in this face. Nil when the
        /// face does not have it.
        private static func ideographInk(_ font: CTFont) -> CGRect? {
            var unit: UniChar = 0x56FD
            var glyph: CGGlyph = 0
            guard CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1) else { return nil }

            var ink = CGRect.zero
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &ink, 1)
            return ink.height > 0 ? ink : nil
        }

        /// Han, kana, Hangul and the full-width forms: the scripts drawn as square ideographs.
        private static func isIdeographic(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF,
                 0x20000...0x3FFFF:
                return true
            default:
                return false
            }
        }

        private static func register(_ face: Face) -> String? {
            // Cabin Bold ships in RPMSharedUI, which uses it to set the text in the generated
            // lists' frames.
            guard let url = Bundle.module.url(forResource: face.rawValue, withExtension: face.suffix)
                    ?? SharedFaces.url(face.rawValue, extension: face.suffix),
                  let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
                    as? [CTFontDescriptor],
                  let first = descriptors.first
            else { return nil }

            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String
        }
    }
}

/// The glyphs this app draws, named by what they are and not by their codepoint.
///
/// They are escaped and not pasted: these are private-use codepoints, and a raw one in a source
/// file is lost as soon as an editor changes the file's encoding.
public enum Glyph {
    public static let apple = "\u{f179}"
    public static let google = "\u{f1a0}"
    public static let play = "\u{f04b}"
    public static let shuffle = "\u{f074}"
    public static let heart = "\u{f004}"
    public static let record = "\u{f51f}"
    public static let back = "\u{f053}"
    public static let explicit = "\u{f26c}"
    public static let pause = "\u{f04c}"

    /// The Notifications card in Settings.
    public static let bell = "\u{f0f3}"

    /// Step to the next track, for a bar with no room. The transport's own keys are the wider
    /// pair below.
    public static let next = "\u{f051}"
    public static let previous = "\u{f048}"

    public static let forward = "\u{f04e}"
    public static let backward = "\u{f04a}"

    /// Stop. This is a decision and not a transport key, and the stage is the one screen with
    /// room to offer it.
    public static let stop = "\u{f04d}"

    /// Back to portrait, off the stage.
    public static let compress = "\u{f066}"

    /// Keeps the stage's chrome visible instead of letting it hide.
    public static let pin = "\u{f08d}"
    public static let more = "\u{f141}"

    /// Three bars: the menu of a playlist page, at the top right where a record has its heart.
    public static let menu = "\u{f0c9}"
    public static let search = "\u{f002}"
    public static let sort = "\u{f0dc}"

    /// Which order a list is in. ``sort`` is different: it is the caret on a box that opens a
    /// menu. The desktop's radio pane uses this glyph for the same button.
    public static let sortAmount = "\u{f160}"
    /// Font Awesome's `tags`, for the genres view of the library.
    public static let genres = "\u{f02c}"
    public static let refresh = "\u{f2f1}"

    /// A palette, for the card that chooses the colour of the app's glass.
    public static let palette = "\u{f53f}"

    /// A square, for the card that chooses how round the covers are.
    public static let corners = "\u{f0c8}"

    /// A tick, for the row that is already the current choice.
    public static let check = "\u{f00c}"

    /// The upload from this phone: the strip's sleeve while it starts, and the ring key.
    public static let upload = "\u{f0ee}"

    /// The upload waits for Wi-Fi or for a connection.
    public static let wifi = "\u{f1eb}"

    /// A problem that stops the upload, such as a full store.
    public static let warning = "\u{f071}"

    /// Try again.
    public static let again = "\u{f01e}"

    /// The Upload key of the picker, and the empty collection while an upload from this phone runs.
    public static let cloudUpload = "\u{f382}"

    /// A computer, beside the line that points to rpm on a computer.
    public static let desktop = "\u{f108}"

    /// A clock, beside the line that says the upload goes on in the background.
    public static let clock = "\u{f017}"

    /// The download key on an album page, and the other two glyphs for its three states.
    public static let download = "\u{f019}"
    public static let downloaded = "\u{f058}"
    public static let stuck = "\u{f06a}"
    public static let home = "\u{f015}"
    public static let library = "\u{f001}"

    /// One song. This is the desktop's mark for a track in the quick selection, and it is the
    /// same note that the library tab uses.
    public static let song = "\u{f001}"
    public static let playlists = "\u{f8c9}"

    /// A place and not a list. It is the only row on the playlists tab that goes somewhere
    /// instead of opening something.
    public static let folder = "\u{f07b}"

    /// The folder of the decades. The desktop's `SmartPlaylistFace.DecadesFolderGlyph`.
    public static let decades = "\u{f017}"

    /// The mark of one mood's folder, by the kind the computer sent, or nil for a kind the
    /// desktop has no mark for. These are the desktop's `SmartPlaylistFace.Glyph`.
    public static func mood(_ kind: String) -> String? {
        moodMarks[kind]
    }

    /// The marks by the kind the computer sends. The kinds are keys from the computer, never shown.
    private static let moodMarks: [String: String] = [
        "Calm": "\u{f52d}",           // feather
        "Energetic": "\u{f0e7}",      // bolt
        "Danceable": "\u{f70c}",      // person running
        "Focus": "\u{f140}",          // bullseye
        "Sleep": "\u{f236}",          // bed
        "Melancholy": "\u{f73d}",     // cloud with rain
        "Happy": "\u{f185}",          // sun
        "Angry": "\u{f7e4}",          // curved flame
        "Romantic": "\u{f5ce}",       // wine glass
        "Zen": "\u{f5bb}",            // lotus
        "NewYearsEve": "\u{f79f}",    // two champagne glasses
        "Christmas": "\u{f1bb}",      // tree
        "Classical": song,
    ]

    /// The chevron on a row that steps into something.
    public static let into = "\u{f054}"

    /// The two ways the playlists are read: covers in a grid, or rows in a list. This is the
    /// desktop's own pair, on the segment above its tree.
    public static let grid = "\u{f00a}"
    public static let rows = "\u{f03a}"

    public static let plus = "\u{f067}"
    public static let grip = "\u{f7a4}"
    public static let remove = "\u{f2ed}"

    /// What is playing, as a list. It is not the transport's play mark: this stands for the queue
    /// itself.
    public static let queue = "\u{f8d9}"

    public static let cloud = "\u{f0c2}"

    /// The glyphs of what supporters get that are not used elsewhere. See ``SupporterPerk``.
    public static let waveform = "\u{f8f1}"
    public static let fingerprint = "\u{f577}"
    public static let sliders = "\u{f1de}"
    public static let microphone = "\u{f130}"
    public static let people = "\u{f0c0}"

    /// A picture, for the card that chooses the app's background.
    public static let picture = "\u{f03e}"
    public static let speaker = "\u{f028}"

    /// A balance scale, for volume levelling. The desktop's Sound settings put the same glyph
    /// beside it.
    public static let levelling = "\u{f24e}"
    public static let phone = "\u{f3cd}"
    public static let about = "\u{f05a}"

    /// The About screen's links. A sheet of paper for a licence whose text ships, an arrow out of
    /// a box for terms that are only ever hosted by their publisher, a chain for a project's own
    /// page, and a terminal for an offer of source.
    public static let license = "\u{f15c}"
    public static let outward = "\u{f35d}"
    public static let link = "\u{f0c1}"
    public static let code = "\u{f121}"

    /// A padlock: a username chosen for good, on the edit page.
    public static let lock = "\u{f023}"
    public static let radio = "\u{f519}"

    /// A radio set with its dial: the key on the radio home that opens the tuner.
    public static let tuner = "\u{f8d7}"
    /// A cassette tape: a mixtape of songs like one song, kept apart from the internet radio's mark.
    public static let mixtape = "\u{f8ab}"
    public static let profile = "\u{f007}"

    /// A cog, for the settings tab.
    public static let settings = "\u{f013}"

    /// Sliders, for the general section of the settings page. The cog is the tab's own mark.
    public static let general = "\u{f1de}"

    /// A speech bubble, for Send feedback.
    public static let feedback = "\u{f075}"

    /// Thumbs up and down, for likes and dislikes on a post or a reply, and the arrow of Reply.
    public static let like = "\u{f164}"
    public static let dislike = "\u{f165}"
    public static let reply = "\u{f3e5}"

    /// A speech bubble, for the replies under a post.
    public static let comment = "\u{f075}"

    /// A newspaper, for the Feed tab.
    public static let feed = "\u{f1ea}"

    /// A star, for the Reviews tab of a profile page.
    public static let star = "\u{f005}"

    /// A bullhorn: a recommendation, and the Recommendations tab of a profile page. The thumbs are the votes.
    public static let bullhorn = "\u{f0a1}"

    /// A cross, for a key that closes a sheet or cancels a choice.
    public static let close = "\u{f00d}"

    /// A pencil: the photo still to be chosen on the last page of the Feed tab's introduction, and its setup key.
    public static let pencil = "\u{f303}"
}


// ── where the phone is ──



// ── what can be played here ──

/// Which records can be played **right now**: all of them while the phone is online, and only
/// the ones with a track on the phone while it is not.
///
/// It is one value handed down the tree and not a question that each tile works out, so every
/// tile and every row greys out by the same rule. The rule reads two facts that each hold
/// whenever they are asked, the settled network reading and what the download book holds, so a
/// tile drawn at any moment shows the right answer.
public struct PlayableHere: Equatable, Sendable {
    public let isOnline: Bool

    /// The keys of albums with at least one track on the phone.
    public let onPhone: Set<String>

    public init(isOnline: Bool, onPhone: Set<String>) {
        self.isOnline = isOnline
        self.onPhone = onPhone
    }

    /// Everything plays. A preview, or a screen drawn before the app has the real answer, must
    /// assume this, or it greys out a whole wall that works.
    public static let everything = PlayableHere(isOnline: true, onPhone: [])

    /// A starter record (``StarterTracks``) is inside the app, so it always plays.
    public func canPlay(_ albumKey: String) -> Bool {
        isOnline || onPhone.contains(albumKey) || StarterTracks.isStarterKey(albumKey)
    }
}

private struct PlayableHereKey: EnvironmentKey {
    static let defaultValue = PlayableHere.everything
}

extension EnvironmentValues {
    public var rpmPlayable: PlayableHere {
        get { self[PlayableHereKey.self] }
        set { self[PlayableHereKey.self] = newValue }
    }
}

/// The drag handle at the top of a panel that is pulled down to close: the system sheet's own
/// grabber, 36 by 5 points in the tertiary label colour. It is drawn here because the player and
/// the queue are not system sheets and so do not get the system's one.
struct Grabber: View {
    var body: some View {
        Capsule()
            .fill(Color(uiColor: .tertiaryLabel))
            .frame(width: 36, height: 5)
    }
}
