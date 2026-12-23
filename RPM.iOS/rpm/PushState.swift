import Foundation
import UIKit
import UserNotifications
import os
import RPMKit

/// Whether this phone receives push notifications for the Feed, and the only path to registering and removing its
/// device token.
///
/// It keeps no flag for "registered". Each pass reads the facts when it runs (``PushFacts``) and carries out what
/// ``PushPlan`` says for them. **Every trigger only asks for a refresh**: one pass runs at a time, and an ask during a
/// pass makes one more pass after it, which reads the facts again. So the order in which a sign-out, a new token or
/// a change in iOS Settings arrive does not matter.
@MainActor
@Observable
final class PushState {
    private let community: RPMCommunityClient
    private let auth: AuthClient
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "com.rpm.player", category: "push")

    /// The account that turned the switch on, on this phone.
    private static let onForKey = "push.onFor"

    /// The token the server was last told about. Written only after the server answered, and cleared only when the
    /// token removed is still the one here.
    private static let sentKey = "push.sent"

    init(community: RPMCommunityClient, auth: AuthClient) {
        self.community = community
        self.auth = auth
    }

    /// The facts the switch is drawn from, read at the last refresh.
    private var facts: PushFacts?

    /// Whether the system prompt is open. The switch is drawn on while the person answers it.
    private var asking = false

    /// The device token of this launch, from the delegate. Nil until the system gives one.
    private var token: String?

    /// Whether the session has been read at launch. Before that, "nobody signed in" is not yet a fact, and a pass
    /// would remove the token of a person who is signed in.
    private var sessionRead = false

    private var running = false
    private var again = false

    /// Numbers the reads of the facts, so an older read does not replace a newer one.
    private var reads = 0

    var showsOn: Bool { asking || facts.map(PushPlan.switchShowsOn) == true }
    var showsDenied: Bool { !asking && facts.map(PushPlan.showsDenied) == true }

    /// The switch turned on. It records the wish for the account signed in, then asks the system when it never
    /// asked. When the system says no, iOS Settings opens instead, and the line under the switch says why.
    func turnOn() async {
        guard let account = await auth.current?.userId else { return }
        defaults.set(account, forKey: Self.onForKey)
        switch Self.authorization(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus) {
        case .notAsked:
            asking = true
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            asking = false
        case .denied:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                await UIApplication.shared.open(url)
            }
        case .allowed:
            break
        }
        await refresh()
    }

    /// The switch turned off, or the account forgotten on this phone.
    func turnOff() {
        defaults.removeObject(forKey: Self.onForKey)
        Task { await refresh() }
    }

    func tokenArrived(_ data: Data) async {
        token = data.map { String(format: "%02x", $0) }.joined()
        await refresh()
    }

    /// Called once at launch, when the session has been read from the Keychain.
    func sessionWasRead() {
        sessionRead = true
        Task { await refresh() }
    }

    func refresh() async {
        _ = await readFacts()
        guard sessionRead else { return }
        guard !running else { again = true; return }
        running = true
        defer { running = false }
        repeat {
            again = false
            for step in PushPlan.steps(await readFacts()) { await carryOut(step) }
        } while again
    }

    private func readFacts() async -> PushFacts {
        reads += 1
        let read = reads
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let signedIn = await auth.current?.userId
        let now = PushFacts(switchOnFor: defaults.string(forKey: Self.onForKey), signedIn: signedIn,
                            authorization: Self.authorization(status), token: token,
                            sent: defaults.string(forKey: Self.sentKey))
        if read == reads { facts = now }
        return now
    }

    private func carryOut(_ step: PushStep) async {
        switch step {
        case .askForToken:
            UIApplication.shared.registerForRemoteNotifications()
        case .register(let token):
            do {
                try await community.registerPushDevice(token: token, environment: Self.environment,
                                                       appVersion: Self.appVersion)
                defaults.set(token, forKey: Self.sentKey)
            } catch {
                log.error("push register failed: \(error.localizedDescription, privacy: .public)")
            }
        case .remove(let token):
            do {
                try await community.removePushDevice(token: token)
                if defaults.string(forKey: Self.sentKey) == token { defaults.removeObject(forKey: Self.sentKey) }
            } catch {
                log.error("push remove failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func authorization(_ status: UNAuthorizationStatus) -> PushAuthorization {
        switch status {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    /// The APNs server the token is from: a debug build is signed for the sandbox, TestFlight and App Store builds
    /// for production.
    private static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
