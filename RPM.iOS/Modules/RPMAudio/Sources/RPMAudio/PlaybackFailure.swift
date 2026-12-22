import Foundation
import RPMKit

/// What went wrong, described for a user who wanted to play a song.
///
/// A message must be either **actionable** or **true and short**. One sentence for every failure
/// would say "the track is broken" when a train entered a tunnel, and would say nothing about the
/// one failure the listener can fix.
///
/// Port of `RPM.Core/Playback/PlaybackFailure.cs`. The sentences use the same string keys as the
/// Uno head, so translation is a lookup and not new work.
public enum PlaybackFailure: Sendable, Equatable {
    /// Nothing to say: the attempt was abandoned on purpose. For example a track skipped before
    /// it opened, a screen that was left, or a record tapped while another was still signing.
    /// **Never shown.**
    case none

    /// The phone is not on a network, or the host name could not be resolved. This is the one
    /// failure the listener can fix.
    case offline

    /// The network is available but the answer never came. This is different from being offline:
    /// waiting, or moving, helps.
    case timeout

    /// The session is no longer valid. Signing in again fixes it.
    case signedIn

    /// The store answered and refused the request.
    case store

    /// rpm's servers answered with a server error (5xx) or asked the phone to slow down (429).
    /// This is rpm failing right now and not an answer about the track, so waiting can fix it.
    case serverFault

    /// The player tried the track for a while and stopped trying. Play tries again.
    case stoppedTrying

    /// The request was accepted but no data ever arrived.
    case unreachable

    /// It was playing and stopped part way through. The data was arriving and then stopped. This
    /// is usually a tunnel or a similar loss of signal, not a fault.
    case dropped

    /// The decoder rejected the file. This is not a network problem, and waiting will not fix it.
    case notPlayable

    /// A linked file that is no longer at its provider, or whose linked storage was unlinked.
    case linkedGone(provider: String?)

    /// The provider of a linked file refused rpm's sign-in. Signing in to the provider again, in
    /// rpm on a computer or on the web, fixes it.
    case linkedNeedsSignin(provider: String?)

    /// A linked file in a format this device does not decode. A linked file has no copy made by
    /// the cloud, so nothing on this device plays it.
    case linkedNotHere

    case unknown

    /// Reads an error as one of the above.
    ///
    /// **Cancellation is `.none` and a timeout is not.** This is the most important difference: a
    /// start abandoned because a second record was tapped must not show a red message, but a start
    /// that timed out must.
    public static func read(_ error: (any Error)?) -> PlaybackFailure {
        guard let error else { return .none }

        if error is CancellationError { return .none }

        // The provider is not known here; the player names it (``linked(_:provider:)``).
        if let refusal = error as? LinkedRefusal { return linked(refusal, provider: nil) }

        if let rpm = error as? RPMError {
            switch rpm {
            case .offline: return .offline
            case .unauthorized: return .signedIn
            case .status(401), .status(403): return .signedIn
            case .status(let status), .refused(let status, _):
                return isAServerFault(status) ? .serverFault : .store
            case .quotaExceeded, .notServed: return .store

            // A track start never raises these, but every case is named so that a new case must be
            // placed here deliberately and cannot fall through to a default.
            case .badAddress, .signInIncomplete, .signInTimedOut: return .store

            // The store sent a response that could not be read. It is not a network problem, and
            // the listener cannot fix it.
            case .decoding: return .store

            case .transport(let inner): return read(inner)
            }
        }

        if let url = error as? URLError {
            switch url.code {
            case .cancelled: return .none
            case .timedOut: return .timeout

            // These all look the same to a user on a train.
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .internationalRoamingOff,
                 .dataNotAllowed, .secureConnectionFailed:
                return .offline

            default: return .unknown
            }
        }

        return .unknown
    }

    /// Whether an HTTP status is rpm failing right now (``serverFault``): a server error, or "too
    /// many requests".
    public static func isAServerFault(_ status: Int) -> Bool {
        (500...599).contains(status) || status == 429
    }

    /// The failure for a linked track the cloud would not give an address for.
    public static func linked(_ refusal: LinkedRefusal, provider: String?) -> PlaybackFailure {
        switch refusal {
        case .missing, .unlinked: return .linkedGone(provider: provider)
        case .needsSignin: return .linkedNeedsSignin(provider: provider)
        }
    }

    /// The failure for a linked track this device does not ask for (``PlaysHere/refusal(of:found:)``).
    public static func notPlayableHere(_ reason: NotPlayableHere) -> PlaybackFailure {
        switch reason {
        case .needsSignin(let provider): return .linkedNeedsSignin(provider: provider)
        case .format: return .linkedNotHere
        }
    }

    /// Whether the queue steps over the track when it reaches it by itself. These are answers about
    /// one linked file or its account: the next track is not affected, and asking again gives the
    /// same answer. A track the listener chose stops with its sentence instead.
    public var passesOver: Bool {
        switch self {
        case .linkedGone, .linkedNeedsSignin, .linkedNotHere: return true
        case .none, .offline, .timeout, .signedIn, .store, .serverFault, .stoppedTrying,
             .unreachable, .dropped, .notPlayable, .unknown: return false
        }
    }

    /// How much of a record counts as having started.
    ///
    /// The length of the head clip plus a little more, in seconds. Audio up to this point can come
    /// from a file that was already on the phone before any of the record arrived, so it does not
    /// show whether the record itself was reachable.
    public static let started: Double = 4

    /// Reads a record that **stopped** rather than finished, by how far it got.
    ///
    /// A record that stopped after a couple of seconds never really started. The cause is the
    /// store or the account, and a retry is worthwhile. A record that stopped two minutes in
    /// had been arriving normally until then.
    public static func ended(heard seconds: Double) -> PlaybackFailure {
        seconds > started ? .dropped : .unreachable
    }

    /// Whether this says the phone's network is at fault: waiting for the network can undo it.
    public var blamesTheNetwork: Bool {
        switch self {
        case .offline, .timeout, .unreachable, .dropped: return true
        case .none, .signedIn, .store, .serverFault, .stoppedTrying, .notPlayable, .linkedGone,
             .linkedNeedsSignin, .linkedNotHere, .unknown: return false
        }
    }

    /// Whether waiting can undo this: the network coming back, or rpm's servers working again.
    /// The player keeps the record and waits for these (see `Recovery`).
    ///
    /// This is a switch that names every case, not a list of five, so that a new failure cannot
    /// silently default to "waiting will fix it". That answer would make the player retry a file
    /// that the decoder will reject again.
    public var waitingCanFix: Bool {
        switch self {
        case .offline, .timeout, .unreachable, .dropped, .serverFault: return true
        case .none, .signedIn, .store, .stoppedTrying, .notPlayable, .linkedGone,
             .linkedNeedsSignin, .linkedNotHere, .unknown: return false
        }
    }

    /// The sentence, or nil for the failures that are not worth saying.
    ///
    /// The English text of `Rpm_Playback_*` in `scripts/strings.json`, word for word. Change both
    /// together.
    public var said: String? {
        switch self {
        case .none: return nil
        case .offline: return Loc.get("Rpm_Playback_Offline")
        case .timeout: return Loc.get("Rpm_Playback_Slow")
        case .signedIn: return Loc.get("Rpm_Playback_SignedOut")
        case .unreachable, .serverFault: return Loc.get("Rpm_Playback_Unreachable")
        case .dropped: return Loc.get("Rpm_Playback_Dropped")
        case .notPlayable: return Loc.get("Rpm_Playback_NotPlayable")
        case .linkedGone(let provider): return Loc.get("Linked_PlayMissing", LinkedProvider.name(provider))
        case .linkedNeedsSignin(let provider):
            return Loc.get("Linked_PlayNeedsSigninElsewhere", LinkedProvider.name(provider))
        case .linkedNotHere: return Loc.get("Linked_PlayNotHere")
        case .store, .unknown: return Loc.get("Rpm_Playback_Failed")
        case .stoppedTrying: return Loc.get("Rpm_Playback_TryLater")
        }
    }
}
