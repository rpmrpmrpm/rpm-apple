import SwiftUI
import UIKit
import RPMUI
import RPMLibrary
import RPMSharedUI
import RPMKit
import RPMUpload
import UserNotifications
import os

/// The entry point of the native Swift app.
///
/// It installs as `com.rpm.player`, the main phone app. The Uno app uses
/// `com.rpm.player.uno`, so both can be installed on one phone and the id shows which is which.
@main
struct RPMApp: App {
    /// **SwiftUI has no API for this.** The supported screen orientations come only from the
    /// application delegate, and there is no scene modifier for them. The delegate exists
    /// for that and for background download wake-ups.
    @UIApplicationDelegateAdaptor(RPMDelegate.self) private var delegate

    /// The language the user chose for the app (`Loc.chosenKey`). The screens read their words
    /// when they are drawn, so a new choice builds them again. The model is kept, so the music
    /// and the collection carry on.
    @AppStorage(Loc.chosenKey) private var language = ""

    var body: some Scene {
        WindowGroup {
            RootView(model: delegate.model)
                // Cabin for every text that does not choose its own face. See `RPMFont.text`.
                .font(RPMFont.display(17))
                .id(language)
        }
    }
}

/// Answers the UIKit questions: which orientations the app supports (the policy is
/// ``StageOrientation``), what to do when the system wakes the app for finished downloads or
/// uploads, and the push notifications: the device token, and a push that arrives or is tapped.
///
/// **The model is created here, not by the screen.** The system can launch the app in the
/// background for the download session without creating any scene. The session hands over
/// its finished files only to a session created again under the same name. Created here, the
/// model and its session exist on every launch, whether or not a window appears.
@MainActor
final class RPMDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    /// The crash handlers are installed first, so a crash anywhere after this point is recorded.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil)
        -> Bool {
        CrashWatch.install(arrived: { [model] in Task { await model.diagnostics.crashArrived() } })
        RPMFont.dressUIKit()
        // Set here, before the launch ends, so a tap that launched the app is delivered.
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await model.push.tokenArrived(deviceToken) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Logger(subsystem: "com.rpm.player", category: "push")
            .error("no device token: \(error.localizedDescription, privacy: .public)")
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask {
        StageOrientation.supported
    }

    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        switch identifier {
        case AlbumDownloads.sessionName:
            AlbumDownloads.wokenFor = completionHandler
            Task { await model.wokenForDownloads() }
        case BackgroundTransfer.sessionName:
            // The session hands over its events only once it exists again in this launch, so it is
            // created here, also when no account has signed in yet.
            BackgroundTransfer.wokenFor = completionHandler
            _ = BackgroundTransfer.shared
        default:
            completionHandler()
        }
    }
}

/// The system calls these methods on the main thread. The conformance is `@preconcurrency`, so Swift
/// checks that when they are called.
///
/// **Each method calls the system's completion handler itself, on the main thread, before it returns.**
/// UIKit's handler for a tap updates the app's snapshot and stops the app when it is not called on the
/// main thread. The `async` forms of these methods do not work here: Swift calls the handler from the
/// thread their task ends on, which for a `nonisolated` method is a background thread.
extension RPMDelegate: @preconcurrency UNUserNotificationCenterDelegate {
    /// A push that arrives while rpm is open. On the notifications list it shows no banner and the list reads again;
    /// elsewhere it shows, and the bell's count reads again. A push for another account shows nothing.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(present(Self.payload(of: notification)))
    }

    /// A push tapped, also one that launched the app. The root opens it as the bell does.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        tapped(Self.payload(of: response.notification))
        completionHandler()
    }

    private func present(_ payload: Data?) -> UNNotificationPresentationOptions {
        guard let note = Self.note(payload), note.to == model.who?.userId else { return [] }
        if let notices = model.notices, notices.onScreen {
            Task { await notices.read() }
            return []
        }
        if let notices = model.notices { Task { await notices.readUnread() } }
        return [.banner, .list, .sound]
    }

    private func tapped(_ payload: Data?) {
        // Whose it is, is checked by the root once the session is read: at a cold launch it is not read yet.
        guard let note = Self.note(payload) else { return }
        model.tappedPush = note
    }

    /// The push's `rpm` dictionary as JSON.
    private static func payload(of notification: UNNotification) -> Data? {
        guard let rpm = notification.request.content.userInfo["rpm"] as? [String: Any] else { return nil }
        return try? JSONSerialization.data(withJSONObject: rpm)
    }

    private static func note(_ payload: Data?) -> RPMPushNote? {
        payload.flatMap { try? RPMJSON.decoder.decode(RPMPushNote.self, from: $0) }
    }
}
