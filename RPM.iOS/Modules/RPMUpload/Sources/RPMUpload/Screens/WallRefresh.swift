import Foundation

/// When the wall is read again while an upload lands tracks, so a record appears once its first track
/// is in rpm cloud. The first track reads the wall at once. After that the wall is read at most once in
/// ``gap``, and at once when the upload is through. A read never starts while one runs: a track that
/// lands during a read is read after it.
///
/// **The gap is long because a read is the whole listing.** A large account's listing is many pages of
/// 2000 tracks; 24 pages are about 11 MB. On Wi-Fi the read shares the air with the upload, and an
/// upload that runs during a read goes at about half its speed.
///
/// The owner runs what each call returns: `.read` reads the wall and then calls ``readEnded(now:)``,
/// `.wait(d)` sleeps for `d` and then calls ``waited(now:)``.
public struct WallRefresh: Sendable {
    public static let gap: Duration = .seconds(60)

    public enum Next: Sendable, Equatable {
        case read
        case wait(Duration)
        case none
    }

    private var running = false
    private var waiting = false
    /// A track landed that no read has seen yet.
    private var owed = false
    /// The upload is through and no read has seen it yet. Such a read does not wait for the gap.
    private var owedEnd = false
    /// When the last read started.
    private var last: ContinuousClock.Instant?

    public init() {}

    /// Tracks landed. `finished` is true when the upload is through.
    public mutating func landed(finished: Bool, now: ContinuousClock.Instant) -> Next {
        owed = true
        if finished { owedEnd = true }
        return next(now)
    }

    public mutating func readEnded(now: ContinuousClock.Instant) -> Next {
        running = false
        return next(now)
    }

    public mutating func waited(now: ContinuousClock.Instant) -> Next {
        waiting = false
        return next(now)
    }

    private mutating func next(_ now: ContinuousClock.Instant) -> Next {
        guard owed, !running else { return .none }
        if !owedEnd {
            if waiting { return .none }
            if let last, now - last < Self.gap {
                waiting = true
                return .wait(Self.gap - (now - last))
            }
        }
        running = true
        owed = false
        owedEnd = false
        last = now
        return .read
    }
}
