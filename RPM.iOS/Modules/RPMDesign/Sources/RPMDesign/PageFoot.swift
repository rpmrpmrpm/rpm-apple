import Foundation

/// Where a page stands relative to the app's chrome. This decides how much of the foot of the
/// screen the page has already been given.
///
/// **Stated at every call site rather than defaulted.** The two answers differ by the full height
/// of the bar, and by the full height of the keyboard when it is up. A page with the wrong answer
/// runs its last row under the mini player, or ends its list a keyboard's height above the keys.
/// Neither problem shows until someone scrolls to the end of a long list.
public enum PageFoot: Sendable {
    /// The shell's own `safeAreaInset` reaches this page, and the shell ignores the keyboard. The
    /// page keeps its full height whether the keys are up or not. The chrome is already reserved,
    /// and the keyboard is left to the lists inside.
    case underTheChrome

    /// A `NavigationStack` sits between the shell and this page. The stack is a UIKit container. It
    /// gives its content the window's insets, so neither the shell's inset nor the shell's
    /// `ignoresSafeArea(.keyboard)` reaches the page. The page must reserve the chrome itself. The
    /// stack has already shortened the page to the top of the keyboard.
    case insideAStack
}

/// How much room a page reserves at the end of its scroll for what is drawn over the foot of it.
///
/// There are two parts, because they are applied in two places. The page reserves the chrome,
/// because the page's foot is where the bar stands. The scrolling list reserves the keyboard. An
/// inset on the page for the keys would shrink the area the list is laid out in. The list's own
/// dissolve mask would then be drawn over part of that area and hide the rest.
///
/// Both answers depend on where the page is. One of them also depends on the keyboard. A page
/// inside a stack has already been shortened to the keys by the stack. With the keys up, the page
/// reserves nothing for a bar that is now behind them, and the list inside reserves nothing at all.
public enum PageFootRoom {
    /// What a page reserves for the chrome.
    ///
    /// - Parameters:
    ///   - chrome: how tall the bar is, as the chrome reports it.
    ///   - below: what the phone keeps clear at the bottom of the screen. This is the home
    ///     indicator's inset, and zero on a phone with a home button.
    ///   - keys: how far up the screen the keyboard reaches. Zero while it is down.
    ///
    /// What the chrome covers is its own height plus the inset below it. The bar is laid out inside
    /// the safe area, and then drawn down into the home indicator. If the page reserves the bar less
    /// that inset, the last row is left under the bar by exactly the inset. The mini player then sits
    /// on the last line of text.
    ///
    /// Inside a stack, the page has already been given the deeper of the two: the indicator's inset
    /// or the keyboard. So what is left to reserve is the part of the bar that reaches above that. With
    /// the keyboard up, that part is nothing. The bar is behind the keys. Reserving it anyway would
    /// leave a band of empty space between the content and the keys.
    public static func chrome(_ chrome: Double, below: Double, keys: Double,
                              at place: PageFoot) -> Double {
        guard chrome.isFinite, below.isFinite, keys.isFinite else { return 0 }

        let bar = max(0, chrome)
        let indicator = max(0, below)
        let given = max(indicator, max(0, keys))

        return switch place {
        case .underTheChrome: 0
        case .insideAStack: max(0, bar + indicator - given)
        }
    }

    /// What a list reserves for the keyboard, on a page that has already reserved the chrome.
    ///
    /// The keys come up over the chrome, not under it. Under the chrome the page keeps its full
    /// height. So the list only owes the part of the keyboard that reaches past the bar. Reserving
    /// the whole keyboard would end the list a bar's height above the keys, with a band of empty
    /// space between.
    ///
    /// Inside a stack the answer is zero. The stack has already shortened the page to the top of the
    /// keyboard. If the list reserved the keyboard again, it would stop short. It would leave a gap
    /// the height of the keyboard under its last row.
    public static func keyboard(_ keys: Double, chrome: Double, below: Double,
                                at place: PageFoot) -> Double {
        guard keys.isFinite, chrome.isFinite, below.isFinite else { return 0 }

        return switch place {
        case .underTheChrome: max(0, keys - max(0, chrome) - max(0, below))
        case .insideAStack: 0
        }
    }
}

/// How much room a page adds at its top, beyond the safe area it is given, for the margin the
/// pages keep on a phone on its side.
///
/// An iPhone on its side hides the status bar and keeps nothing clear at the top. The shell then
/// adds a margin to the safe area of the pages (`pagesTopRoom()` in RPMUI), so the back key, the
/// headings and the rail of tabs do not start at the top edge of the screen. That margin reaches
/// only the pages that the shell's own safe area reaches.
public enum PageTopRoom {
    /// - Parameters:
    ///   - added: the margin the shell adds at the top of the pages. Zero upright, and on a screen
    ///     that keeps its own room at the top.
    ///   - place: where the page stands.
    ///
    /// Under the chrome the shell's margin already reaches the page, so the page adds nothing. Inside
    /// a stack it does not: the stack gives its content the window's insets only (see
    /// ``PageFoot/insideAStack``), so the page adds the same margin itself. Without it the back key
    /// and the headings start at the top edge of the screen while the rail of tabs starts below it.
    public static func added(_ added: Double, at place: PageFoot) -> Double {
        guard added.isFinite else { return 0 }

        return switch place {
        case .underTheChrome: 0
        case .insideAStack: max(0, added)
        }
    }
}
