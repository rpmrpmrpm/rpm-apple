import Foundation

/// The upload's progress in the units the system's progress view takes: a whole number per track, and
/// the part of the current track that has been sent.
public enum ProgressUnits {
    public static let perTrack: Int64 = 1000

    /// A done, known or failed track counts as through.
    public static func of(_ snapshot: UploadSnapshot) -> (completed: Int64, total: Int64) {
        let through = Int64(snapshot.uploaded + snapshot.known + snapshot.failed.count) * perTrack
        let current = snapshot.current.map { Int64((min(1, max(0, $0.fraction)) * Double(perTrack)).rounded()) } ?? 0
        let total = Int64(snapshot.total) * perTrack
        return (min(total, through + current), total)
    }

    /// An upload is going on and has not settled, so it should have a continued task while rpm is not on
    /// the screen.
    public static func wantsTask(_ snapshot: UploadSnapshot) -> Bool {
        snapshot.total > 0 && !settled(snapshot.phase)
    }

    /// Whether a task that ends at this settled phase ends with success. The system shows a task that
    /// ends without success as failed, so only a full store, which the person has to act on, does. A
    /// pause or a stop by the person ends it with success.
    public static func endsWell(_ phase: UploadSnapshot.Phase) -> Bool {
        phase != .storageFull
    }

    /// Whether rpm ends a running continued task when the phone is being locked. On iOS 26 the system
    /// stops the app's code in the task while the phone is locked, the progress stands still, and the
    /// system then ends the task as failed, so rpm ends it first, with success. From iOS 27 the task goes
    /// on while the phone is locked, and ending it would stop the upload until rpm is opened.
    public static func endsTaskAtLock(systemMajor: Int) -> Bool {
        systemMajor < 27
    }

    /// Whether the app keeps the background time `beginBackgroundTask` gives: while a track is in
    /// progress, and while the work after a track's `complete` runs (``UploadSnapshot/finishing``),
    /// until the upload settles. A track between two others holds nothing: without the permit the
    /// next one does not start.
    public static func holdsBackgroundTime(_ snapshot: UploadSnapshot) -> Bool {
        !settled(snapshot.phase) && (snapshot.current != nil || snapshot.finishing)
    }

    /// The upload will not go on by itself in this run: a continued task ends here.
    public static func settled(_ phase: UploadSnapshot.Phase) -> Bool {
        switch phase {
        case .finished, .storageFull, .paused(.person), .idle: true
        case .checking, .uploading, .paused(.system), .waiting: false
        }
    }
}

/// The progress a continued task shows the system.
///
/// The system ends a continued task whose progress appears stalled. The units of an upload can stand
/// still longer than that while the work goes on: reading the account's listing, preparing a long track,
/// a slow call, a short wait for the network. So at each ``tick(_:)`` in which the units did not move,
/// one unit is added to both the completed and the total units. The share shown hardly changes, and the
/// progress the system watches moves.
public struct TaskProgress: Sendable {
    public struct Shown: Equatable, Sendable {
        public let completed: Int64
        public let total: Int64
    }

    private var added: Int64 = 0
    private var ticked: (completed: Int64, total: Int64)?

    public init() {}

    /// The progress to show for these units.
    public func shown(_ units: (completed: Int64, total: Int64)) -> Shown {
        Shown(completed: units.completed + added, total: units.total + added)
    }

    /// Called at a steady interval. Adds a unit when the units are the same as at the last tick.
    public mutating func tick(_ units: (completed: Int64, total: Int64)) -> Shown {
        if let ticked, ticked == units { added += 1 }
        ticked = units
        return shown(units)
    }
}
