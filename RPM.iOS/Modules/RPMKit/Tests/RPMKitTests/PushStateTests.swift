import Foundation
import Testing
@testable import RPMKit

/// Holds a call until the test opens it. Once open, later calls pass straight through.
@MainActor
private final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false
    private(set) var reached = false

    func pass() async {
        reached = true
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Lets the main actor run until a call has reached the gate.
    func untilReached() async {
        for _ in 0..<1000 where !reached { await Task.yield() }
    }
}

private struct Refused: Error {}

@MainActor
private final class FakePushSystem: PushSystem {
    var switchOnFor: String?
    var sent: String?
    var allowed: PushAuthorization = .allowed
    /// What the person answers when the system prompt shows.
    var answer: PushAuthorization = .allowed
    var account: String? = "u-me"
    var calls: [String] = []
    var registerGate: Gate?
    var removeGate: Gate?
    var registerFails = false
    /// Runs at every read of the system's answer, so a test can see what the switch shows at that moment.
    var onRead: () -> Void = {}

    func authorization() async -> PushAuthorization {
        onRead()
        return allowed
    }

    func signedIn() async -> String? { account }

    func requestAuthorization() async {
        calls.append("prompt")
        allowed = answer
    }

    func openSettings() async { calls.append("settings") }

    func askForToken() { calls.append("askForToken") }

    func register(_ token: String) async throws {
        calls.append("register \(token)")
        await registerGate?.pass()
        if registerFails { throw Refused() }
    }

    func remove(_ token: String) async throws {
        calls.append("remove \(token)")
        await removeGate?.pass()
    }
}

@MainActor
struct PushStateTests {
    // ── what the switch shows ──

    @Test func turningOffShowsOffAtOnce() async {
        let fake = FakePushSystem()
        fake.switchOnFor = "u-me"
        let state = PushState(system: fake)
        await state.sessionWasRead().value
        #expect(state.showsOn)

        let pass = state.turnOff()

        #expect(!state.showsOn)
        await pass.value
        #expect(!state.showsOn)
    }

    @Test func turningOnWithPermissionShowsOnAtOnce() async {
        let fake = FakePushSystem()
        let state = PushState(system: fake)
        await state.sessionWasRead().value
        #expect(!state.showsOn)

        let pass = state.turnOn()

        #expect(state.showsOn)
        await pass.value
        #expect(state.showsOn)
        #expect(fake.switchOnFor == "u-me")
        #expect(fake.calls == ["askForToken"])
    }

    /// The switch stays on from the tap, through the prompt, until the facts after Allow are read.
    @Test func theSwitchStaysOnThroughThePromptAndAfterAllow() async {
        let fake = FakePushSystem()
        fake.allowed = .notAsked
        let state = PushState(system: fake)
        await state.sessionWasRead().value
        var seen: [Bool] = []
        fake.onRead = { seen.append(state.showsOn) }

        await state.turnOn().value

        #expect(fake.calls == ["prompt", "askForToken"])
        #expect(!seen.isEmpty)
        #expect(!seen.contains(false))
        #expect(state.showsOn)
    }

    @Test func dontAllowPutsTheSwitchBackAndShowsTheLine() async {
        let fake = FakePushSystem()
        fake.allowed = .notAsked
        fake.answer = .denied
        let state = PushState(system: fake)
        await state.sessionWasRead().value

        await state.turnOn().value

        #expect(fake.calls == ["prompt"])
        #expect(!state.showsOn)
        #expect(state.showsDenied)
    }

    /// The system said no before: the system Settings open, and the switch does not show on for a moment.
    @Test func turningOnWhenDeniedOpensSettingsAndStaysOff() async {
        let fake = FakePushSystem()
        fake.allowed = .denied
        let state = PushState(system: fake)
        await state.sessionWasRead().value
        var seen: [Bool] = []
        fake.onRead = { seen.append(state.showsOn) }

        let pass = state.turnOn()
        #expect(!state.showsOn)
        await pass.value

        #expect(fake.calls == ["settings"])
        #expect(!seen.contains(true))
        #expect(!state.showsOn)
        #expect(state.showsDenied)
    }

    // ── the passes ──

    @Test func nothingIsSentBeforeTheSessionIsRead() async {
        let fake = FakePushSystem()
        fake.account = nil
        fake.sent = "t1"
        let state = PushState(system: fake)

        await state.refresh()
        #expect(fake.calls.isEmpty)

        await state.sessionWasRead().value
        #expect(fake.calls == ["remove t1"])
        #expect(fake.sent == nil)
    }

    /// A new token during a register makes one more pass, which reads the facts again.
    @Test func anAskDuringAPassRunsOneMorePass() async {
        let fake = FakePushSystem()
        fake.switchOnFor = "u-me"
        let state = PushState(system: fake)
        await state.sessionWasRead().value
        let gate = Gate()
        fake.registerGate = gate

        let first = Task { await state.tokenArrived(Data([0xab])) }
        await gate.untilReached()
        await state.tokenArrived(Data([0xcd]))
        gate.release()
        await first.value

        #expect(fake.calls == ["askForToken", "register ab", "register cd", "remove ab"])
        #expect(fake.sent == "cd")
    }

    /// A removal that finishes after another token was written leaves that token's record alone.
    @Test func aRemovalClearsTheSentTokenOnlyWhileItIsStillTheOneRemoved() async {
        let fake = FakePushSystem()
        fake.sent = "t1"
        let state = PushState(system: fake)
        let gate = Gate()
        fake.removeGate = gate

        let pass = state.sessionWasRead()
        await gate.untilReached()
        fake.sent = "t2"
        gate.release()
        await pass.value

        #expect(fake.calls.first == "remove t1")
        #expect(fake.sent == "t2")
    }

    @Test func aRefusedRegisterLeavesNoTokenRecordedAsSent() async {
        let fake = FakePushSystem()
        fake.switchOnFor = "u-me"
        fake.registerFails = true
        let state = PushState(system: fake)
        await state.sessionWasRead().value

        await state.tokenArrived(Data([0xab]))

        #expect(fake.calls == ["askForToken", "register ab"])
        #expect(fake.sent == nil)
    }
}
