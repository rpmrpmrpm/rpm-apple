// Back from a page on a navigation stack.
//
// A page stays on the screen and takes taps while it slides away, so its back key can be pressed
// again after the first press took the page off the stack. A stack can also be replaced while a page
// is open, for example by Go to album in the player. Back therefore takes a page off only while that
// page is the top of the stack, and does nothing otherwise. A plain `removeLast()` would take off the
// page under it, or stop the app on an empty stack.

extension Array where Element: Equatable {
    /// Takes `page` off the stack while it is the page on top. Does nothing otherwise.
    public mutating func back(from page: Element) {
        guard last == page else { return }
        removeLast()
    }
}

extension Array where Element: AnyObject {
    /// Takes `page` off the stack while it is the page on top, compared as the same object. Does
    /// nothing otherwise.
    public mutating func back(from page: Element) {
        guard last === page else { return }
        removeLast()
    }
}
