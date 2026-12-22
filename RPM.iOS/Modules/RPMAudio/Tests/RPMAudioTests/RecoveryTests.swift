import Testing
@testable import RPMAudio

/// What the player does after a record stopped short, decided from facts alone.
///
/// The rules follow Media3's `DefaultLoadErrorHandlingPolicy`: a failure that another go cannot
/// fix is not tried again, a failure that can be fixed is tried again after a wait that grows by
/// one second up to five, and a track gets three tries. One thing is added: when the phone has no
/// working network (its path is down, or no host outside rpm answers), the player waits for the
/// network, and that wait does not use the track's tries.
@Suite("What the player does after a record stopped short")
struct RecoveryTests {

    /// A file the decoder refused, an address the store does not know (404, 410, 416) and a
    /// record that was put down are the same the next time. Another go would fail the same way.
    @Test func aFailureTheNetworkCannotFixGivesUp() {
        let step = Recovery.step(networkCanFix: false, pathOnline: true, outsideAnswered: true, tries: 1)
        #expect(step == .giveUp)
    }

    @Test func aPathThatIsDownWaitsForTheNetwork() {
        let step = Recovery.step(networkCanFix: true, pathOnline: false, outsideAnswered: false, tries: 1)
        #expect(step == .waitForTheNetwork)
    }

    /// The phone says it is connected, but nobody outside rpm answers: weak reception, or a
    /// network that needs a sign-in page. The network is the fault, not the store.
    @Test func nobodyOutsideAnsweringWaitsForTheNetwork() {
        let step = Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: false, tries: 1)
        #expect(step == .waitForTheNetwork)
    }

    /// A drive through a long tunnel must not use up the track: the wait is not a try.
    @Test func waitingForTheNetworkDoesNotDependOnTheTries() {
        let step = Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: false, tries: 9)
        #expect(step == .waitForTheNetwork)
    }

    /// The network works and the stream failed anyway: one bad connection. The first try goes
    /// at once.
    @Test func theFirstTryWithAWorkingNetworkGoesAtOnce() {
        let step = Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: true, tries: 1)
        #expect(step == .tryAgain(after: .zero))
    }

    @Test func theNextTriesWaitLonger() {
        #expect(Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: true, tries: 2)
                == .tryAgain(after: .seconds(1)))
        #expect(Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: true, tries: 3)
                == .tryAgain(after: .seconds(2)))
    }

    /// The outside answers and the store keeps failing: that is the store's fault, and asking it
    /// a thousand times does not fix it.
    @Test func aServerFaultGivesUpAfterThreeTries() {
        let step = Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: true, tries: 4)
        #expect(step == .giveUp)
    }

    /// Media3's delay: `min((errorCount - 1) * 1000, 5000)` milliseconds.
    @Test func theWaitGrowsByASecondUpToFive() {
        let waits = (1...8).map { Recovery.wait(after: $0) }
        #expect(waits == [0, 1, 2, 3, 4, 5, 5, 5].map { Duration.seconds($0) })
    }

    /// While the player waits for the network it measures after 1, 2, 3 and 4 seconds, and then
    /// every 5 seconds.
    @Test func theNetworkIsMeasuredSoonAndThenEveryFiveSeconds() {
        let waits = (0..<8).map { Recovery.probeWait(round: $0) }
        #expect(waits == [1, 2, 3, 4, 5, 5, 5, 5].map { Duration.seconds($0) })
    }
}
