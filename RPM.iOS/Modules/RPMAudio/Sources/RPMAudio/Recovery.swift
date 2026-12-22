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
/// - When the network works and the tries are used up, rpm's own health route is asked
///   (``StreamSource/serviceAnswers()``), because a failed request cannot tell rpm failing from one
///   track failing. When rpm answers, the record itself fails and the queue moves on. When it does
///   not, rpm is the fault: the record is kept and tried ``rpmTrials`` more times, ``trialWait``
///   apart, and then stops with a sentence. It is not skipped, because the next record would fail
///   the same way. See ``afterTheTries(rpmAnswered:trialsMade:)``.
public enum Recovery {

    public enum Step: Equatable, Sendable {
        /// The network is the fault. Measure it again until it works, then try again.
        case waitForTheNetwork
        /// The network works. Open the record again after this wait.
        case tryAgain(after: Duration)
        /// The network works and the tries are used up. Keep the record and ask rpm whether it
        /// works (``afterTheTries(rpmAnswered:trialsMade:)``).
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

    /// How many times a record is tried while rpm is the fault, after the tries, and how long
    /// before each. With the tries at 0, 1 and 2 seconds, the record stops after about thirty
    /// seconds: long enough for a short fault at rpm, short enough that nobody sits in silence.
    public static let rpmTrials = 2
    public static let trialWait: Duration = .seconds(10)

    /// What happens to a record whose tries are used up while the network works, from rpm's own
    /// answer.
    public enum AfterTheTries: Equatable, Sendable {
        /// rpm answered, so the record itself fails. Nothing more is tried, and the queue moves on.
        case passOver
        /// rpm did not answer. Try the record again when the next trial is due.
        case trial
        /// rpm did not answer, and the trials are used up. Stop with a sentence.
        case stop
    }

    /// - Parameters:
    ///   - rpmAnswered: whether rpm's health route answered since the record last failed.
    ///   - trialsMade: the trials made while rpm was the fault, from 0.
    public static func afterTheTries(rpmAnswered: Bool, trialsMade: Int) -> AfterTheTries {
        guard !rpmAnswered else { return .passOver }
        return trialsMade < rpmTrials ? .trial : .stop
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
