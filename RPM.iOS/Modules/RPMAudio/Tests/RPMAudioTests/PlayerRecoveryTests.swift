import Testing
import Foundation
import RPMKit
import RPMLibrary
@testable import RPMAudio

private func until(_ what: String, within: Duration = .seconds(10),
                   _ done: @MainActor () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: within)
    while ContinuousClock.now < end {
        if await done() { return }
        try await Task.sleep(for: .milliseconds(25))
    }
    Issue.record("timed out waiting for \(what)")
}

private func track(_ id: String) -> CloudTrack {
    var tags = CloudTrackTags()
    tags.durationSeconds = 20
    return CloudTrack(rpmId: id, relativePath: "x/\(id).flac", title: id,
                      artist: "Talk Talk", album: "Spirit of Eden", tags: tags)
}

/// What the player does after a record stopped short: it waits for the network when no host
/// outside rpm answers, tries again when one does, and stops trying a store that keeps failing.
///
/// Each test runs the whole path: a local store serves real bytes, the engine plays them, and the
/// probe is a switch the test turns. The waits between measurements are shortened.
@MainActor
@Suite("Waiting for the network", .serialized)
struct PlayerRecoveryTests {

    @MainActor
    private struct Rig {
        let store: SilentStore
        let outside: OutsideSwitch
        let reach: NetworkReach
        let rpm: Player

        func asked(_ rpmId: String) -> Int { store.asked.filter { $0 == rpmId }.count }

        func done() {
            rpm.stop()
            store.stop()
        }
    }

    /// A player on a record that plays.
    private func playing(_ ids: [String] = ["t0", "t1", "t2"]) async throws -> Rig {
        let store = SilentStore()
        try await store.start()

        let outside = OutsideSwitch(answering: true)
        let reach = NetworkReach(probe: outside)
        let rpm = Player(source: SilenceSigned(store: store), shelves: AnyShelf(), copies: NoCopies(),
                         nearby: NothingNearby(), reach: reach, levelling: .album,
                         levelsClassical: false, classical: { _ in false }, cover: { _ in nil })
        rpm.measureAfter = { _ in .milliseconds(30) }

        await rpm.play(ids.map(track), from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        return Rig(store: store, outside: outside, reach: reach, rpm: rpm)
    }

    /// The record stops short while nobody outside answers.
    private func stoppedWithNoNetwork(_ rig: Rig) async {
        rig.outside.answering = false
        _ = await rig.reach.measure()
        rig.rpm.queueRanOut(Ending(why: .theBytesStopped, reachedItsEnd: false))
    }

    /// **The network is the fault, so the store is not asked.** A drive through a long tunnel
    /// must not use up the record's tries, and the app must stay running (the silence) so it can
    /// carry on with the phone locked.
    @Test func aRecordWaitsForTheNetworkAndAsksTheStoreNothingWhileItIsDown() async throws {
        let rig = try await playing()
        defer { rig.done() }
        await stoppedWithNoNetwork(rig)
        let asked = rig.asked("t0")

        #expect(rig.rpm.failure == .offline)
        #expect(!rig.rpm.isPlaying)
        #expect(rig.rpm.silenceWhileWaiting)

        try await until("the probe to be asked again") { rig.outside.timesAsked >= 5 }
        #expect(rig.asked("t0") == asked, "a try was made while nobody outside answered")
        #expect(rig.rpm.failure == .offline)
        #expect(rig.rpm.silenceWhileWaiting)
    }

    /// The outside answers again, with no path report from iOS: the record carries on from where
    /// it stopped, and the silence stops.
    @Test func theOutsideAnsweringPicksTheRecordUpWhereItStopped() async throws {
        let rig = try await playing()
        defer { rig.done() }
        await stoppedWithNoNetwork(rig)
        let asked = rig.asked("t0")

        rig.outside.answering = true

        try await until("the record to play again") { rig.rpm.isPlaying }
        #expect(rig.asked("t0") > asked)
        #expect(rig.rpm.index == 0)
        #expect(rig.rpm.failure == .none)
        try await until("the silence to stop") { !rig.rpm.silenceWhileWaiting }
    }

    /// **Pause means the person stopped waiting.** The silence stops at once, so the lock screen
    /// shows the record as paused, and the record does not start by itself later.
    @Test func aPauseEndsTheWait() async throws {
        let rig = try await playing()
        defer { rig.done() }
        await stoppedWithNoNetwork(rig)
        let asked = rig.asked("t0")

        rig.rpm.pause()
        #expect(!rig.rpm.silenceWhileWaiting)

        rig.outside.answering = true
        try await Task.sleep(for: .milliseconds(400))
        #expect(!rig.rpm.isPlaying)
        #expect(rig.asked("t0") == asked)
    }

    /// Play after the pause opens the record again at once, as before.
    @Test func playAfterAPauseInTheWaitOpensTheRecord() async throws {
        let rig = try await playing()
        defer { rig.done() }
        await stoppedWithNoNetwork(rig)
        rig.rpm.pause()

        rig.outside.answering = true
        _ = await rig.reach.measure()
        rig.rpm.resume()

        try await until("the record to play again") { rig.rpm.isPlaying }
        #expect(rig.rpm.index == 0)
    }

    /// Another record chosen during the wait is what plays, and the wait for the old one ends.
    @Test func aNewStartEndsTheWait() async throws {
        let rig = try await playing()
        defer { rig.done() }
        await stoppedWithNoNetwork(rig)

        rig.outside.answering = true
        _ = await rig.reach.measure()
        await rig.rpm.play(["t0", "t1", "t2"].map(track), from: 2, because: .somebodyAskedForIt)

        try await until("the new record to play") { rig.rpm.isPlaying }
        try await until("the silence to stop") { !rig.rpm.silenceWhileWaiting }
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.rpm.index == 2)
    }

    /// A player on a store the test controls, with the waits shortened.
    private func player(_ store: SilentStore, reach: NetworkReach) -> Player {
        let rpm = Player(source: SilenceSigned(store: store), shelves: AnyShelf(), copies: NoCopies(),
                         nearby: NothingNearby(), reach: reach,
                         levelling: .album, levelsClassical: false, classical: { _ in false },
                         cover: { _ in nil })
        rpm.stallAfter = .milliseconds(300)
        rpm.measureAfter = { _ in .milliseconds(30) }
        return rpm
    }

    /// **A store that keeps failing is not asked a thousand times, and the record is kept.** The
    /// stream stalls part way, and from then on the store answers 503. The outside answers, so
    /// the network works and rpm is the fault: three tries, then the record waits for rpm at its
    /// place, with the app kept running, and asks nothing more until the first trial is due.
    @Test func aServerFaultIsTriedThreeTimesAndThenWaitsForRpm() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        rpm.trialAfter = { _ in .seconds(60) }
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        store.refuses("t0", with: 503)
        let before = asked()

        try await until("three tries", within: .seconds(12)) { asked() == before + 3 }
        try await Task.sleep(for: .seconds(3))
        #expect(asked() == before + 3)
        #expect(!rpm.isPlaying)
        #expect(rpm.index == 0, "it went on to the next record")
        #expect(rpm.failure == .serverFault)
        #expect(rpm.silenceWhileWaiting)
        #expect(rpm.position.seconds > 1.5, "the place in the record was lost between tries")
    }

    /// **rpm coming back picks the record up where it stopped**, with nothing pressed.
    @Test func rpmComingBackPicksTheRecordUpWhereItStopped() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        var trials = 0
        rpm.trialAfter = { _ in trials += 1; return .milliseconds(300) }
        defer { rpm.stop() }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        store.refuses("t0", with: 503)

        try await until("the wait for rpm", within: .seconds(12)) { trials > 0 }
        #expect(rpm.failure == .serverFault)
        store.servesAgain("t0")

        try await until("the record to play again", within: .seconds(5)) { rpm.isPlaying }
        #expect(rpm.index == 0)
        #expect(rpm.position.seconds > 1.5, "the record started again from its top")
        try await until("the silence to stop") { !rpm.silenceWhileWaiting }
    }

    /// **A trial that fails keeps the place.** Each trial is a start, and a start begins at the top
    /// of its record; only a start that worked moves on to the place. After three tries and a trial
    /// that failed, the last trial still carries on from where the record stopped.
    @Test func aTrialThatFailsKeepsThePlace() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        var counts: [Int] = []
        rpm.trialAfter = { counts.append($0); return .milliseconds(500) }
        defer { rpm.stop() }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        store.refuses("t0", with: 503)

        try await until("a trial that failed", within: .seconds(12)) { counts.count >= 2 && !rpm.isBusy }
        #expect(rpm.position.seconds > 1.5, "the place shown while waiting is not the record's place")
        store.servesAgain("t0")

        try await until("the record to play again", within: .seconds(5)) { rpm.isPlaying }
        #expect(rpm.index == 0)
        #expect(rpm.position.seconds > 1.5, "a trial that failed lost the place")
    }

    /// **rpm is tried twice more, then the record stops with a sentence.** About thirty seconds in
    /// all, not minutes: a start, three tries, two trials, and then "Playback failed. Please try
    /// again later." The record keeps its place and the next record is not started.
    @Test func rpmIsTriedTwiceMoreAndThenTheRecordStops() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        var waits: [Int] = []
        rpm.trialAfter = { waits.append($0); return .milliseconds(100) }
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        store.refuses("t0", with: 503)
        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)

        try await until("the record to stop", within: .seconds(10)) { rpm.failure == .stoppedTrying }
        #expect(rpm.trouble == PlaybackFailure.stoppedTrying.said)
        #expect(waits == [0, 1])
        #expect(asked() == 6, "a start, three tries and two trials")
        #expect(rpm.index == 0, "it went on to the next record")
        #expect(!store.asked.contains("t1"))
        try await until("the silence to stop") { !rpm.silenceWhileWaiting }

        try await Task.sleep(for: .milliseconds(500))
        #expect(asked() == 6, "rpm was asked again after the record stopped")

        // Play tries again.
        store.servesAgain("t0")
        rpm.resume()
        try await until("the record to play again", within: .seconds(5)) { rpm.isPlaying }
        #expect(rpm.index == 0)
    }

    /// **A wait ends at its time, counted from when it began**, although every try fails and sets
    /// the failure again. The record then stands with a sentence that does not say it is retrying.
    @Test func aWaitEndsAtItsTimeAlthoughEachTryFails() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        rpm.trialAfter = { _ in .milliseconds(100) }
        // The tries come at 0, 1 and 2 seconds; the time is up before the third.
        rpm.stillWaiting = 1.8
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        store.refuses("t0", with: 503)
        await rpm.play([track("t0")], from: 0, because: .somebodyAskedForIt)

        try await until("the wait to end", within: .seconds(6)) { !rpm.silenceWhileWaiting }
        let after = asked()
        try await Task.sleep(for: .seconds(1.5))
        #expect(asked() == after, "a try was made after the wait ended")
        #expect(after == 3, "a start and two tries")
        #expect(rpm.failure == .stoppedTrying)
        #expect(!rpm.isPlaying)
    }

    /// A start refused by rpm with a server error waits for rpm too, and plays when rpm is back.
    @Test func aStartThatRpmRefusesPlaysWhenRpmIsBack() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        rpm.trialAfter = { _ in .milliseconds(200) }
        defer { rpm.stop() }

        store.refuses("t0", with: 503)
        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        #expect(rpm.failure == .serverFault)
        #expect(rpm.silenceWhileWaiting)

        store.servesAgain("t0")
        try await until("the record to play", within: .seconds(8)) { rpm.isPlaying }
        #expect(rpm.index == 0)
    }

    /// **A trial that cannot reach rpm says rpm is the fault**, not that the phone is offline: Apple's
    /// pages answered just before it. The connection error alone reads as "No internet connection."
    @Test func aTrialThatCannotReachRpmSaysRpmIsTheFault() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        let source = Unreachable(store: store)

        let rpm = Player(source: source, shelves: AnyShelf(), copies: NoCopies(), nearby: NothingNearby(),
                         reach: NetworkReach(probe: OutsideSwitch(answering: true)), levelling: .album,
                         levelsClassical: false, classical: { _ in false }, cover: { _ in nil })
        rpm.measureAfter = { _ in .milliseconds(30) }
        var trials = 0
        rpm.trialAfter = { _ in trials += 1; return .milliseconds(500) }
        defer { rpm.stop() }

        await rpm.play([track("t0")], from: 0, because: .somebodyAskedForIt)
        #expect(rpm.failure == .offline)

        try await until("a trial that failed", within: .seconds(8)) { trials >= 2 && !rpm.isBusy }
        #expect(rpm.failure == .serverFault)

        source.down = false
        try await until("the record to play", within: .seconds(5)) { rpm.isPlaying }
    }

    // ── a record that fails while rpm answers ──

    /// **A record that keeps failing while rpm answers is passed over.** rpm's health route says rpm
    /// works, so the record itself fails: waiting for rpm would wait for nothing. Three tries, one
    /// question to rpm, and the queue moves on.
    @Test func aRecordThatFailsWhileRpmAnswersIsPassedOver() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        rpm.trialAfter = { _ in .seconds(60) }
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        store.refuses("t0", with: 503)
        let before = asked()

        try await until("the next record", within: .seconds(12)) { rpm.index == 1 && rpm.isPlaying }
        #expect(asked() == before + 3, "three tries, and no trial")
        #expect(store.healthAsked == 1)
        try await until("the silence to stop") { !rpm.silenceWhileWaiting }
    }

    /// The last record of the queue has nothing to move on to: it stands with "Playback failed.",
    /// and nothing more is tried.
    @Test func theLastRecordThatFailsWhileRpmAnswersStandsWithItsSentence() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        rpm.trialAfter = { _ in .milliseconds(100) }
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        store.refuses("t0", with: 503)
        await rpm.play([track("t0")], from: 0, because: .somebodyAskedForIt)

        try await until("the record to stop", within: .seconds(10)) { rpm.failure == .store }
        #expect(rpm.trouble == PlaybackFailure.store.said)
        #expect(asked() == 4, "a start and three tries")
        #expect(!rpm.isPlaying)
        try await until("the silence to stop") { !rpm.silenceWhileWaiting }
        try await Task.sleep(for: .milliseconds(500))
        #expect(asked() == 4, "the record was tried again")
    }

    /// **rpm is asked again after each trial that fails.** rpm was down, then answers while the
    /// record still fails: the record fails on its own now, and the queue moves on instead of
    /// stopping with "try again later".
    @Test func rpmAnsweringAfterATrialThatFailedPassesTheRecordOver() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.answersHealth = false

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        var trials = 0
        rpm.trialAfter = { _ in trials += 1; return .milliseconds(300) }
        defer { rpm.stop() }

        store.refuses("t0", with: 503)
        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)

        try await until("the wait for rpm", within: .seconds(10)) { trials > 0 }
        #expect(rpm.index == 0)
        store.answersHealth = true

        try await until("the next record", within: .seconds(8)) { rpm.index == 1 && rpm.isPlaying }
        #expect(rpm.failure != .stoppedTrying)
    }

    // ── a connection that breaks while the record plays ──

    /// **A connection lost while the record plays is continued at once, from the next byte**, and
    /// the sound plays on from what had arrived. The second request asks for exactly the byte where
    /// the first one stopped: a retry by seek would ask for the playing position instead.
    @Test func aDropWhileTheRecordPlaysIsContinuedWithoutAGap() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        let cut = 44 + 3 * 176_400
        store.lasts(5, for: "t0")
        store.drops("t0", after: cut)

        let rpm = player(store, reach: NetworkReach(probe: OutsideSwitch(answering: true)))
        defer { rpm.stop() }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the rest of the record to be asked for") {
            store.askedFrom.filter { $0.rpmId == "t0" }.count >= 2
        }

        #expect(store.askedFrom.filter { $0.rpmId == "t0" }.map(\.byte) == [0, cut])
        #expect(rpm.isPlaying)
        #expect(rpm.failure == .none)

        try await until("the next record", within: .seconds(8)) { rpm.index == 1 }
        #expect(store.askedFrom.filter { $0.rpmId == "t0" }.count == 2)
    }

    /// **With no network, the record plays on from what it has and nothing is asked for.** When
    /// the outside answers again, the rest is asked for from the next byte, and the sound did not
    /// stop.
    @Test func aDropWithNoNetworkPlaysOnAndContinuesWhenTheOutsideAnswers() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        let cut = 44 + 4 * 176_400
        store.lasts(8, for: "t0")
        store.stalls("t0", after: cut)

        let outside = OutsideSwitch(answering: true)
        let reach = NetworkReach(probe: outside)
        let rpm = player(store, reach: reach)
        rpm.stallAfter = .seconds(30)
        defer { rpm.stop() }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }

        outside.answering = false
        _ = await reach.measure()
        store.servesAgain("t0")
        store.letStallsGo()

        try await Task.sleep(for: .milliseconds(700))
        #expect(store.askedFrom.filter { $0.rpmId == "t0" }.count == 1, "the store was asked while nobody outside answered")
        #expect(rpm.isPlaying)

        outside.answering = true
        try await until("the rest of the record to be asked for", within: .seconds(3)) {
            store.askedFrom.filter { $0.rpmId == "t0" }.count >= 2
        }
        #expect(store.askedFrom.filter { $0.rpmId == "t0" }.last?.byte == cut)
        #expect(rpm.isPlaying)
        #expect(rpm.failure == .none)
    }

    /// A phone left in a pocket for a long time does not start music by itself when the network
    /// comes back.
    @Test func aWaitEndsAfterItsTime() async throws {
        let rig = try await playing()
        defer { rig.done() }
        rig.rpm.stillWaiting = 0.3
        await stoppedWithNoNetwork(rig)
        let asked = rig.asked("t0")

        try await until("the wait to end") { !rig.rpm.silenceWhileWaiting }
        rig.outside.answering = true
        try await Task.sleep(for: .milliseconds(400))
        #expect(!rig.rpm.isPlaying)
        #expect(rig.asked("t0") == asked)
    }

    /// A path report from iOS measures at once instead of at the next round.
    @Test func theLineComingBackMeasuresAtOnce() async throws {
        let rig = try await playing()
        defer { rig.done() }
        rig.rpm.measureAfter = { _ in .seconds(60) }
        await stoppedWithNoNetwork(rig)

        rig.outside.answering = true
        rig.rpm.theLineCameBack()

        try await until("the record to play again", within: .seconds(5)) { rig.rpm.isPlaying }
    }

    /// The app coming to the screen measures at once too.
    @Test func comingToTheScreenMeasuresAtOnce() async throws {
        let rig = try await playing()
        defer { rig.done() }
        rig.rpm.measureAfter = { _ in .seconds(60) }
        await stoppedWithNoNetwork(rig)

        rig.outside.answering = true
        rig.rpm.askTheNetworkNow()

        try await until("the record to play again", within: .seconds(5)) { rig.rpm.isPlaying }
    }

    /// **A connection that stays open and carries nothing is cut short.** Weak reception sends no
    /// error, only no bytes. Once the sound has run dry and nothing has arrived for a while, the
    /// request is ended and the record is asked for again, instead of waiting for the request to
    /// time out.
    @Test func aConnectionThatCarriesNothingIsCutShort() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = Player(source: SilenceSigned(store: store), shelves: AnyShelf(), copies: NoCopies(),
                         nearby: NothingNearby(), reach: NetworkReach(probe: Answers(answered: true)),
                         levelling: .album, levelsClassical: false, classical: { _ in false },
                         cover: { _ in nil })
        rpm.stallAfter = .milliseconds(500)
        defer { rpm.stop() }

        await rpm.play([track("t0")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }

        try await until("the record to be asked for again", within: .seconds(8)) {
            store.asked.filter { $0 == "t0" }.count >= 2
        }
    }

    /// **A stall in the middle of a record is tried again on that record**, at the place where it
    /// stopped, although the next record is already queued behind it. It does not go on to the
    /// next record.
    @Test func aStallInTheMiddleOfARecordIsTriedAgainOnThatRecord() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = Player(source: SilenceSigned(store: store), shelves: AnyShelf(), copies: NoCopies(),
                         nearby: NothingNearby(), reach: NetworkReach(probe: Answers(answered: true)),
                         levelling: .album, levelsClassical: false, classical: { _ in false },
                         cover: { _ in nil })
        rpm.stallAfter = .milliseconds(500)
        defer { rpm.stop() }

        await rpm.play([track("t0"), track("t1")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        try await until("the next record to be opened behind it") { store.asked.contains("t1") }

        try await until("the record to be asked for again", within: .seconds(8)) {
            store.asked.filter { $0 == "t0" }.count >= 2
        }
        #expect(rpm.index == 0, "it went on to the next record")
        #expect(rpm.position.seconds > 1.5, "the place in the record was lost")
    }
}

/// Signs addresses on the silent store, or fails to connect while `down`, as the sign call does
/// when rpm's hosts cannot be reached.
private final class Unreachable: StreamSource, @unchecked Sendable {
    private let store: SilentStore
    private let lock = NSLock()
    private var isDown = true

    init(store: SilentStore) { self.store = store }

    var down: Bool {
        get { lock.withLock { isDown } }
        set { lock.withLock { isDown = newValue } }
    }

    func stream(_ shelf: CloudShelf, rpmId: String,
                rate: AudioLadder.AskedRate) async throws -> (url: URL, kilobits: Int, kind: StreamKind, life: TimeInterval?) {
        if down { throw URLError(.cannotConnectToHost) }
        return (store.address(of: rpmId), rate.kilobits, .stored, nil)
    }

    func serviceAnswers() async -> Bool { !down }

    func headClips(_ rpmIds: [String]) async throws -> [String: Data] { [:] }
}
