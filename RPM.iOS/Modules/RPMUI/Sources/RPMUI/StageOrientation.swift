import UIKit

/// Which ways up this app will go, and who decides.
///
/// **The app turns with the phone.** Turned with the player down, the pages are laid out on their
/// side, with the tabs in a rail at the leading edge (``SideLayout``). Turned with the player up,
/// the player is the stage, or with the Modern style the player itself laid out on its side.
/// Upside-down is left out: nobody holds a phone that way, and iOS does not offer it on phones
/// with a notch anyway. With the rotation lock on, iOS keeps the app upright as it keeps every
/// other app.
///
/// **The one exception is the stage's portrait key** (``requestPortrait()``). It holds the app
/// upright until the phone is held upright, and then lets go, so the next turn turns the app
/// again. Stopping the music lets go too.
///
/// **Two halves, and both are needed.** The policy is what the app delegate returns from
/// `supportedInterfaceOrientationsFor`, and iOS caches that answer: it asks once and then
/// rotates by it. So a change of policy does nothing until the root controller is told that its
/// answer has changed. That is the documented way, and the calls below use it in the same order.
@MainActor
public enum StageOrientation {
    /// Whether the portrait key holds the app upright.
    private static var portraitAsked = false

    /// The watch on the phone's own orientation, while the portrait key holds the app upright.
    private static var watching: NSObjectProtocol?

    /// What the app supports right now. The delegate reads it every time iOS asks, which is at
    /// every rotation and every time iOS is told to ask again.
    public static var supported: UIInterfaceOrientationMask {
        portraitAsked ? .portrait : [.portrait, .landscapeLeft, .landscapeRight]
    }

    /// Says whether there is a record on the deck. When the music stops, a portrait asked for by
    /// the stage's key is let go, so the app follows the phone again.
    public static func allow(loaded: Bool) {
        guard !loaded, portraitAsked else { return }
        letGo()
    }

    /// Back to portrait, from the stage's portrait key: the way to the upright app for somebody
    /// who does not want to turn the phone. Tilting the phone upright does the same.
    ///
    /// **The order matters and is the documented one.** A scene only reconsiders which way up it
    /// should be after the view controller has been asked to update what it supports, so the
    /// request is made second. In the other order it is dropped, and the key does nothing.
    public static func requestPortrait() {
        portraitAsked = true
        askAgain()
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        watch()
    }

    /// Lets go of the asked-for portrait once the phone is held upright, so the next turn turns
    /// the app again. With the rotation lock on, the phone reports no turns: the portrait then
    /// lasts until the music stops, which is what the lock asks for anyway.
    private static func watch() {
        guard watching == nil else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        watching = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if UIDevice.current.orientation == .portrait { letGo() }
                }
            }
    }

    private static func letGo() {
        portraitAsked = false
        if let watching {
            NotificationCenter.default.removeObserver(watching)
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
        watching = nil
        askAgain()
    }

    /// Makes iOS ask again. Without it, the app keeps whatever it was allowed to be when the
    /// screen last turned.
    private static func askAgain() {
        scene?.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    private static var scene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
}
