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
/// One rule is added. When the phone has no working network, the player waits for the network
/// and the wait does not use the track's tries. "No working network" is two facts: the phone's
/// path is down, or no host outside rpm answered (see `OutsideProbe`). The second is needed
/// because the path stays up on weak mobile reception, where nothing gets through.
public enum Recovery {

    public enum Step: Equatable, Sendable {
        /// The network is the fault. Measure it again until it works, then try again.
        case waitForTheNetwork
        /// The network works. Open the record again after this wait.
        case tryAgain(after: Duration)
        /// Another go would fail the same way, or the tries are used up.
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
        guard tries <= Retries.most else { return .giveUp }
        return .tryAgain(after: wait(after: tries))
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
