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

    /// The outside answers and the store keeps failing after three tries: rpm is the fault. The
    /// record waits for rpm, with trials far apart (``Recovery/trialWait(after:share:)``), and
    /// is not given up or skipped.
    @Test func aServerFaultWaitsForRpmAfterThreeTries() {
        let step = Recovery.step(networkCanFix: true, pathOnline: true, outsideAnswered: true, tries: 4)
        #expect(step == .waitForRpm)
    }

    /// A trial while waiting for rpm waits twice as long each time, from 10 seconds up to 120,
    /// and a random half of each wait is left out ("equal jitter"), so phones that failed at the
    /// same moment do not all ask again at the same moment.
    @Test func rpmTrialsWaitTwiceAsLongEachTimeWithJitter() {
        #expect(Recovery.trialWait(after: 0, share: 0) == .seconds(5))
        #expect(Recovery.trialWait(after: 0, share: 1) == .seconds(10))
        #expect(Recovery.trialWait(after: 1, share: 1) == .seconds(20))
        #expect(Recovery.trialWait(after: 2, share: 1) == .seconds(40))
        #expect(Recovery.trialWait(after: 3, share: 1) == .seconds(80))
        #expect(Recovery.trialWait(after: 4, share: 1) == .seconds(120))
        #expect(Recovery.trialWait(after: 4, share: 0) == .seconds(60))
        #expect(Recovery.trialWait(after: 60, share: 1) == .seconds(120))
        #expect(Recovery.trialWait(after: 2, share: 0.5) == .seconds(30))
    }

    // ── a connection that broke while the record plays ──

    /// The network works: the rest of the file is asked for at once, as Media3's first retry.
    @Test func aBrokenConnectionIsContinuedAtOnceWhenTheNetworkWorks() {
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 1, soundWaits: false)
                == .reconnect(after: .zero))
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 1, soundWaits: true)
                == .reconnect(after: .zero))
    }

    @Test func laterReconnectsWaitAsMedia3Does() {
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 2, soundWaits: false)
                == .reconnect(after: .seconds(1)))
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 3, soundWaits: false)
                == .reconnect(after: .seconds(2)))
    }

    /// No network, and the sound still has audio to play: the player waits for the network and
    /// asks for nothing in the meantime.
    @Test func aBrokenConnectionWaitsForTheNetworkWhileTheSoundPlaysOn() {
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: false, tries: 1, soundWaits: false)
                == .waitForTheNetwork)
        #expect(Recovery.mend(pathOnline: false, outsideAnswered: false, tries: 9, soundWaits: false)
                == .waitForTheNetwork)
    }

    /// No network and nothing left to play: the stream ends, and the record stands still and waits
    /// for the network as any record that stopped short.
    @Test func aBrokenConnectionWithNoNetworkAndNothingLeftToPlayIsEnded() {
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: false, tries: 1, soundWaits: true)
                == .endTheStream)
    }

    /// Three reconnects that failed with a working network: the stream ends, and the record
    /// waits for rpm once what arrived has played.
    @Test func aBrokenConnectionThatUsedItsTriesIsEnded() {
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 4, soundWaits: false)
                == .endTheStream)
        #expect(Recovery.mend(pathOnline: true, outsideAnswered: true, tries: 4, soundWaits: true)
                == .endTheStream)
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
