import SwiftUI
import RPMKit

/// The key that shows the welcome and every first-run hint again (``FirstRun/replay()``), in the
/// Startup card on the General part of Settings. Once pressed, the key says the hints are back and
/// cannot be pressed again until the page is opened anew.
///
/// It is the same small key as the page's other keys (`SettingsPage.key`).
struct HintsKey: View {
    /// Whether the key was pressed while it is shown.
    @State private var back = false

    var body: some View {
        Button(Loc.get(back ? "Settings_HintsBack" : "Settings_ShowHintsAgain")) {
            Haptics.pick()
            back = true
            FirstRun.shared.replay()
        }
        .buttonStyle(RPMGlassButton(.ghost, radius: 9, height: 34, stretches: true, inset: 16, size: 13))
        .disabled(back)
    }
}
