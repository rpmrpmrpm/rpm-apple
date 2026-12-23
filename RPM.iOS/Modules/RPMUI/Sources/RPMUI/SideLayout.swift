import SwiftUI
import RPMKit

/// The pages laid out for a phone on its side.
///
/// **Turned with the player down, the pages are laid out on their side.** The tabs stand one above
/// the other in a glass rail at the leading edge (``RPMTabRail``), the mini player floats along the
/// foot of the pages, no wider than ``miniMost``, and every page keeps clear of the rail
/// (``SwiftUI/View/footRoom(_:_:)`` adds the room). A page's ground ignores the safe area, so it runs
/// on under the rail and the page does not end at a hard edge. The Android phone has the same
/// layout and the same figures.
///
/// Turned with the player up, the stage or the player on its side shows, as before.
public enum SideLayout {
    /// Whether a screen of this size lays its pages out on their side: it is clearly wider than it
    /// is tall.
    public static func applies(to size: CGSize) -> Bool {
        size.width > size.height * ratio
    }

    /// How much wider than tall the screen has to be for the side layout.
    static let ratio: CGFloat = 1.2

    /// The width of the rail of tabs, the glass included. A tab in it is as wide as a tab in the
    /// upright capsule.
    static let railWidth: CGFloat = 80

    /// The space between the sensor housing and the rail. The safe area is already a margin of its
    /// own there, so the rail stands close beside it.
    static let pastCutout: CGFloat = 2

    /// How far the rail stands in from a plain edge of the screen, as the upright chrome does.
    static let edge: CGFloat = 16

    /// What the pages keep clear at the top of a screen on its side where the phone keeps nothing
    /// clear (``RPMSafeArea/addedTop``). The rail of tabs and the back key then start as far below
    /// the top of the screen as the rail and the mini player end above its foot
    /// (``RPMChrome/gapBelow``).
    @MainActor static var top: CGFloat {
        RPMChrome.gapBelow - backInset
    }

    /// How far below the top of its row the back key starts: the key is 40 points, centred in the
    /// row. The keys on a library view's title line start this far below the title on a phone on
    /// its side (``PageHeading``), so they start on the same line as the back key.
    static let backInset: CGFloat = (RPMLayout.backRow - 40) / 2

    /// The widest the mini player is drawn on a phone on its side. A strip across the whole page
    /// would be hard to read.
    public static let miniMost: CGFloat = 560

    /// The height of home's banner, the radio home's banner and an artist's band on a phone on its
    /// side. The screen is short there, so the card along the banner's foot stays clear of the mini
    /// player, and the artist's name and keys are on the screen.
    public static let bandHeight: CGFloat = 232

    /// The widest a panel of quick selection is drawn. Upright a panel is nearly the screen's
    /// width. On its side two panels then stand side by side, and the lines stay short enough to
    /// read.
    public static let panelMost: CGFloat = 400

    /// The widest the content of a page that rises over a profile is drawn, in the middle of the
    /// screen. Its ground still fills the screen. Upright the screen is narrower than this, so
    /// nothing changes there.
    public static let sheetColumn: CGFloat = 600

    /// How much of the screen's height a cover on a wall may take on a phone on its side.
    static let wallShare: Double = 0.4

    /// The most columns a wall shows on a phone on its side.
    static let wallColumns = 8

    /// Where the rail starts, from the leading edge of the safe area: close beside the sensor
    /// housing, or ``edge`` in from a plain edge of the screen.
    @MainActor static var railStart: CGFloat {
        RPMSafeArea.leading > 0 ? pastCutout : edge
    }

    /// The room a page keeps free at its leading edge for the rail, from the leading edge of the
    /// safe area.
    @MainActor public static var room: CGFloat { railStart + railWidth }

    /// A wall's cover size and its most columns, for the way the phone is held. Upright they are
    /// as given. On its side the screen is short, so a cover is kept to about half the screen's
    /// height (``wallShare``) and more columns go across, up to ``wallColumns``. Otherwise one row
    /// of covers would fill the screen.
    @MainActor static func wall(stride: Double, most: Int, sideways: Bool) -> (stride: Double, most: Int) {
        guard sideways else { return (stride, most) }
        let tall = Double(RPMSafeArea.window.height)
        guard tall > 0 else { return (stride, most) }
        return (min(stride, tall * wallShare), max(most, wallColumns))
    }

    /// The height of a banner or a band: `upright` while the phone is upright, ``bandHeight`` on its side.
    public static func band(_ upright: CGFloat, sideways: Bool) -> CGFloat {
        sideways ? min(upright, bandHeight) : upright
    }
}

// ── whether the pages are on their side ──

private struct SideLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the pages are laid out for a phone on its side (``SideLayout``). The app sets it
    /// from the size of its window, and every page reads it.
    public var sideLayout: Bool {
        get { self[SideLayoutKey.self] }
        set { self[SideLayoutKey.self] = newValue }
    }
}

extension View {
    /// The content of a page that rises over a profile, kept to a column at most
    /// ``SideLayout/sheetColumn`` wide in the middle of the screen. Upright the screen is narrower
    /// than that, so it changes nothing there.
    public func sheetColumn() -> some View {
        frame(maxWidth: SideLayout.sheetColumn)
            .frame(maxWidth: .infinity)
    }
}

// ── the room at the top ──

extension View {
    /// Adds ``RPMSafeArea/addedTop`` to the safe area of the pages. The views that keep the safe
    /// area (the back key, the headings, the rail of tabs) then start as far down as the views
    /// that ignore it and place themselves from ``RPMSafeArea/top``. A page's ground still runs to
    /// the top of the screen.
    ///
    /// Apply it where the pages are shown: on the shell, outside the rail of tabs, and on every
    /// cover that shows pages. It does not reach a page inside a `NavigationStack`. Such a page
    /// adds the same margin through ``footRoom(_:_:)`` (``RPMDesign/PageTopRoom``).
    @MainActor public func pagesTopRoom() -> some View {
        safeAreaPadding(.top, RPMSafeArea.addedTop)
    }
}

// ── the rail of tabs ──

extension View {
    /// The rail of tabs over the leading edge of the app, while `shown`: from the top of the pages'
    /// back key, level with it, down to the foot of the mini player, or where its foot would be. It
    /// stands close beside the sensor housing, or in from a plain edge (``SideLayout/railStart``).
    /// Only the rail takes touches; the pages keep clear of it themselves (``footRoom(_:_:)``).
    @MainActor public func tabRail(_ shown: Bool, showing: Binding<RPMTab>,
                                   onAgain: @escaping (RPMTab) -> Void) -> some View {
        overlay(alignment: .topLeading) {
            if shown {
                RPMTabRail(showing: showing, onAgain: onAgain)
                    // The back key is 40 points, centred in its row under the top of the safe area.
                    .padding(.top, (RPMLayout.backRow - 40) / 2)
                    .padding(.bottom, RPMChrome.foot)
                    .padding(.leading, SideLayout.railStart)
            }
        }
    }
}

/// The tabs one above the other in a glass rail, for a phone on its side (``SideLayout``).
///
/// **The rail is as tall as its caller makes it, and the tabs share its height evenly.** Each tab
/// keeps the size it has in the upright capsule and stands in the middle of its share. The selected
/// tab sits on a white pill as tall as its share, which slides to the new tab with the capsule's
/// spring. Only the rail and the pill stretch, never a tab's mark or name.
public struct RPMTabRail: View {
    @Binding private var showing: RPMTab

    /// Called for a tap on the tab that is already shown. See ``RPMTabBar``.
    private let onAgain: (RPMTab) -> Void

    /// Shared by the tabs so the pill slides from the old tab to the new one.
    @Namespace private var pill

    public init(showing: Binding<RPMTab>, onAgain: @escaping (RPMTab) -> Void) {
        self._showing = showing
        self.onAgain = onAgain
    }

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(RPMTab.allCases, id: \.self) { tab in
                Button { tapped(tab) } label: { face(tab) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(showing == tab ? .isSelected : [])
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showing)
        .padding(4)
        .frame(width: SideLayout.railWidth)
        .frame(maxHeight: .infinity)
        .rpmGlass(RoundedRectangle(cornerRadius: Self.corner + 4, style: .continuous))
    }

    /// The pill's corners: the rail's corners less its padding, so the pill follows the rail's
    /// corners at its two ends.
    private static let corner: CGFloat = 26

    private func tapped(_ tab: RPMTab) {
        if tab == showing {
            onAgain(tab)
        } else {
            showing = tab
        }
    }

    /// One tab: its mark over its name, at the upright capsule's sizes, in the middle of its share.
    private func face(_ tab: RPMTab) -> some View {
        let lit = showing == tab
        return VStack(spacing: 2) {
            Text(tab.glyph)
                .font(RPMFont.icon(17))
                .foregroundStyle(lit ? .white : RPMInk.white(0x99 / 255))
            Text(tab.name)
                .font(RPMFont.text(10, weight: lit ? .semibold : .regular))
                .foregroundStyle(lit ? .white : RPMInk.white(0x80 / 255))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if lit {
                RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
                    .fill(RPMInk.white(0x24 / 255))
                    .matchedGeometryEffect(id: "pill", in: pill)
            }
        }
        .contentShape(Rectangle())
    }
}
