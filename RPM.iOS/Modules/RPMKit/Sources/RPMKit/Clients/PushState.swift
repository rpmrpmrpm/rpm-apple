import Foundation
import Observation
import os

/// What ``PushState`` needs from the system and the server. The app passes the real ones (UserNotifications,
/// UIApplication, the community API, UserDefaults); the tests pass a fake.
@MainActor
public protocol PushSystem: AnyObject {
    /// The account that turned the switch on, on this phone. Kept between launches.
    var switchOnFor: String? { get set }
    /// The token the server was last told about. Kept between launches.
    var sent: String? { get set }

    func authorization() async -> PushAuthorization
    /// The account signed in now. Nil when nobody is signed in.
    func signedIn() async -> String?
    /// Shows the system prompt and returns when the person has answered it.
    func requestAuthorization() async
    /// Opens this app's notification settings in the system Settings.
    func openSettings() async
    /// Asks the system for a device token. It arrives later, in ``PushState/tokenArrived(_:)``.
    func askForToken()
    func register(_ token: String) async throws
    func remove(_ token: String) async throws
}

/// Whether this phone receives push notifications for the Feed, and the only path to registering and removing its
/// device token.
///
/// It keeps no flag for "registered". Each pass reads the facts when it runs (``PushFacts``) and carries out what
/// ``PushPlan`` says for them. **Every trigger only asks for a refresh**: one pass runs at a time, and an ask during a
/// pass makes one more pass after it, which reads the facts again. So the order in which a sign-out, a new token or
/// a change in the system Settings arrive does not matter.
@MainActor
@Observable
public final class PushState {
    private let system: any PushSystem
    private let log = Logger(subsystem: "com.rpm.player", category: "push")

    public init(system: any PushSystem) {
        self.system = system
    }

    /// The facts the switch is drawn from, read at the last refresh.
    private var facts: PushFacts?

    /// Whether a turn-on is in progress, from the tap until the facts after it are read. The switch is drawn on
    /// meanwhile, so it does not jump back while the system prompt is open or while the facts are read.
    private var turningOn = false

    /// The device token of this launch, from the delegate. Nil until the system gives one.
    private var token: String?

    /// Whether the session has been read at launch. Before that, "nobody signed in" is not yet a fact, and a pass
    /// would remove the token of a person who is signed in.
    private var sessionRead = false

    private var running = false
    private var again = false

    /// Numbers the reads of the facts, so an older read does not replace a newer one.
    private var reads = 0

    public var showsOn: Bool { turningOn || facts.map(PushPlan.switchShowsOn) == true }
    public var showsDenied: Bool { !turningOn && facts.map(PushPlan.showsDenied) == true }

    /// The switch turned on. It records the wish for the account signed in, then asks the system when it never
    /// asked. When the system already said no, only the system Settings open, and the line under the switch says why.
    ///
    /// The switch is drawn on from the tap, except in that last case. The wish is written before the prompt, so a
    /// sign-out while the prompt is open clears it after.
    @discardableResult
    public func turnOn() -> Task<Void, Never> {
        turningOn = facts?.authorization != .denied
        return Task { await turnOnNow() }
    }

    private func turnOnNow() async {
        guard let account = await system.signedIn() else {
            turningOn = false
            return
        }
        system.switchOnFor = account
        switch await system.authorization() {
        case .notAsked:
            await system.requestAuthorization()
        case .denied:
            await system.openSettings()
        case .allowed:
            break
        }
        _ = await readFacts()
        turningOn = false
        await refresh()
    }

    /// The switch turned off, or the account forgotten on this phone. The switch is drawn off at once: the facts
    /// are changed here, and a read that started before is not kept.
    @discardableResult
    public func turnOff() -> Task<Void, Never> {
        system.switchOnFor = nil
        turningOn = false
        if let f = facts {
            reads += 1
            facts = PushFacts(switchOnFor: nil, signedIn: f.signedIn, authorization: f.authorization,
                              token: f.token, sent: f.sent)
        }
        return Task { await refresh() }
    }

    public func tokenArrived(_ data: Data) async {
        token = data.map { String(format: "%02x", $0) }.joined()
        await refresh()
    }

    /// Called once at launch, when the session has been read from the Keychain.
    @discardableResult
    public func sessionWasRead() -> Task<Void, Never> {
        sessionRead = true
        return Task { await refresh() }
    }

    public func refresh() async {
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
        let authorization = await system.authorization()
        let signedIn = await system.signedIn()
        let now = PushFacts(switchOnFor: system.switchOnFor, signedIn: signedIn, authorization: authorization,
                            token: token, sent: system.sent)
        if read == reads { facts = now }
        return now
    }

    private func carryOut(_ step: PushStep) async {
        switch step {
        case .askForToken:
            system.askForToken()
        case .register(let token):
            do {
                try await system.register(token)
                system.sent = token
            } catch {
                log.error("push register failed: \(error.localizedDescription, privacy: .public)")
            }
        case .remove(let token):
            do {
                try await system.remove(token)
                if system.sent == token { system.sent = nil }
            } catch {
                log.error("push remove failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
