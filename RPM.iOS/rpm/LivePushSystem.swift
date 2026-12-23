import Foundation
import UIKit
import UserNotifications
import RPMKit

/// The system and server calls that ``PushState`` makes, on the phone: UserNotifications, UIApplication, the community
/// API and UserDefaults.
@MainActor
final class LivePushSystem: PushSystem {
    private let community: RPMCommunityClient
    private let auth: AuthClient
    private let defaults = UserDefaults.standard

    init(community: RPMCommunityClient, auth: AuthClient) {
        self.community = community
        self.auth = auth
    }

    var switchOnFor: String? {
        get { defaults.string(forKey: "push.onFor") }
        set { defaults.set(newValue, forKey: "push.onFor") }
    }

    var sent: String? {
        get { defaults.string(forKey: "push.sent") }
        set { defaults.set(newValue, forKey: "push.sent") }
    }

    func authorization() async -> PushAuthorization {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    func signedIn() async -> String? {
        await auth.current?.userId
    }

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func openSettings() async {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            await UIApplication.shared.open(url)
        }
    }

    func askForToken() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func register(_ token: String) async throws {
        try await community.registerPushDevice(token: token, environment: Self.environment, appVersion: Self.appVersion)
    }

    func remove(_ token: String) async throws {
        try await community.removePushDevice(token: token)
    }

    /// The APNs server the token is from, read from the build's provisioning profile (``APNsEnvironment``). A build
    /// run from Xcode has a development profile, also a Release build; TestFlight and App Store builds have none. The
    /// simulator has no profile and gets sandbox tokens.
    private static let environment: String = {
        #if targetEnvironment(simulator)
        "sandbox"
        #else
        APNsEnvironment.of(profile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) })
        #endif
    }()

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
