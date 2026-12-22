import Foundation

/// What the player does after a record stopped short. A pure decision from facts, so each rule
/// can be tested on its own and the player holds no flag about it.
///
/// The rules follow Media3's `DefaultLoadErrorHandlingPolicy`:
/// - a failure that another go cannot fix (a file the decoder refused, an address the store does
///   not know) is not tried again;
/// - a failure that can be fixed is tried again after `min((tries - 1) s, 5 s)`;
/// - a track gets ``Retries/most`` tries, and bytes that arrived after a try give it a fresh
///   count (``Retries/progressed(_:)``).
///
/// Two rules are added.
/// - When the phone has no working network, the player waits for the network and the wait does
///   not use the track's tries. "No working network" is two facts: the phone's path is down, or no
///   host outside rpm answered (see `OutsideProbe`). The second is needed because the path stays
///   up on weak mobile reception, where nothing gets through.
/// - When the network works and the tries are used up, rpm is the fault. The record is kept and
///   tried again after waits that double each time, with jitter (``trialWait(after:share:)``), as
///   a circuit breaker does: one trial request at a time tells whether rpm is back.
public enum Recovery {

    public enum Step: Equatable, Sendable {
        /// The network is the fault. Measure it again until it works, then try again.
        case waitForTheNetwork
        /// The network works. Open the record again after this wait.
        case tryAgain(after: Duration)
        /// The network works and the tries are used up: rpm is the fault. Keep the record and try
        /// it again when the next trial is due (``trialWait(after:share:)``).
        case waitForRpm
        /// Another go would fail the same way.
        case giveUp
    }

    /// - Parameters:
    ///   - networkCanFix: whether another go can fix this ending (``Ending/worthAnotherGo``).
    ///   - pathOnline: whether the phone reports a network path.
    ///   - outsideAnswered: whether a host outside rpm answered the last measurement.
    ///   - tries: the track's tries counting this one, so 1 after the first failure.
    public static func step(networkCanFix: Bool, pathOnline: Bool, outsideAnswered: Bool,
                            tries: Int) -> Step {
        guard networkCanFix else { return .giveUp }
        guard pathOnline, outsideAnswered else { return .waitForTheNetwork }
        guard tries <= Retries.most else { return .waitForRpm }
        return .tryAgain(after: wait(after: tries))
    }

    /// The first wait before a trial while rpm is the fault, and the longest.
    static let firstTrial: Double = 10
    static let longestTrial: Double = 120

    /// The wait before trial number `trials` (counted from 0) while rpm is the fault: 10 seconds,
    /// doubled for each trial up to 120, of which a random part of the second half is left out.
    /// This is "equal jitter" from Marc Brooker's "Exponential Backoff And Jitter" (AWS): it
    /// spreads the trials of many phones that failed at the same moment, so rpm coming back is not
    /// met by all of them at once.
    ///
    /// - Parameter share: a random number from 0 to 1. Passed in, so the rule can be tested.
    public static func trialWait(after trials: Int, share: Double) -> Duration {
        let doubled = firstTrial * pow(2, Double(min(max(trials, 0), 16)))
        let ceiling = min(longestTrial, doubled)
        return .seconds(ceiling / 2 + min(max(share, 0), 1) * ceiling / 2)
    }

    /// What to do about a stored stream whose connection broke while the record plays
    /// (`TrackFeed.broken`).
    public enum Mend: Equatable, Sendable {
        /// Ask for the rest of the file after this wait.
        case reconnect(after: Duration)
        /// No working network, and the sound still has audio to play: measure again and ask
        /// for nothing until the network works.
        case waitForTheNetwork
        /// End the stream. The record then stops short once what arrived has played, and
        /// ``step(networkCanFix:pathOnline:outsideAnswered:tries:)`` decides.
        case endTheStream
    }

    /// The same facts and the same tries as ``step(networkCanFix:pathOnline:outsideAnswered:tries:)``,
    /// applied while the record still plays, as Media3's loader retries while its buffer plays.
    ///
    /// - Parameter soundWaits: whether the sound has run out of audio and waits for bytes. With no
    ///   network there is then nothing to play on, and the record stands still and waits as any
    ///   record that stopped short.
    public static func mend(pathOnline: Bool, outsideAnswered: Bool, tries: Int,
                            soundWaits: Bool) -> Mend {
        guard pathOnline, outsideAnswered else {
            return soundWaits ? .endTheStream : .waitForTheNetwork
        }
        guard tries <= Retries.most else { return .endTheStream }
        return .reconnect(after: wait(after: tries))
    }

    /// The wait before try number `tries`: none for the first, then one second more for each,
    /// up to five.
    public static func wait(after tries: Int) -> Duration {
        .seconds(min(max(tries - 1, 0), 5))
    }

    /// How long to wait before each measurement while waiting for the network: soon at first,
    /// because most gaps in mobile reception are short, and then every five seconds.
    private static let probeWaits: [Duration] = [1, 2, 3, 4, 5].map { .seconds($0) }

    /// The wait before measurement number `round`, counted from 0. The last wait repeats.
    public static func probeWait(round: Int) -> Duration {
        probeWaits[min(max(round, 0), probeWaits.count - 1)]
    }
}
