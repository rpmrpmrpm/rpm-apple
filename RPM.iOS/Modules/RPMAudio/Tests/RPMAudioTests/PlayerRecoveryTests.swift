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

    /// **A store that keeps failing is not asked a thousand times.** The stream stalls part way,
    /// and from then on the store answers 503. The outside answers, so the network works and the
    /// store is the fault: three tries, then the record stands with its sentence, at its place.
    @Test func aServerFaultStopsAfterThreeTries() async throws {
        let store = SilentStore()
        try await store.start()
        defer { store.stop() }
        store.stalls("t0", after: 44 + 2 * 176_400)

        let rpm = Player(source: SilenceSigned(store: store), shelves: AnyShelf(), copies: NoCopies(),
                         nearby: NothingNearby(), reach: NetworkReach(probe: OutsideSwitch(answering: true)),
                         levelling: .album, levelsClassical: false, classical: { _ in false },
                         cover: { _ in nil })
        rpm.stallAfter = .milliseconds(300)
        defer { rpm.stop() }
        let asked = { store.asked.filter { $0 == "t0" }.count }

        await rpm.play([track("t0")], from: 0, because: .somebodyAskedForIt)
        try await until("the record to play") { rpm.isPlaying }
        store.refuses("t0", with: 503)
        let before = asked()

        try await until("three tries", within: .seconds(12)) { asked() == before + 3 }
        try await Task.sleep(for: .seconds(3))
        #expect(asked() == before + 3)
        #expect(!rpm.isPlaying)
        #expect(rpm.trouble != nil)
        #expect(!rpm.silenceWhileWaiting)
        #expect(rpm.position.seconds > 1.5, "the place in the record was lost between tries")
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
