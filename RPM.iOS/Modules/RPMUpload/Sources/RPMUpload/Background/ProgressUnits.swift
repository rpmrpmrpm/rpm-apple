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

    /// The upload will not go on by itself in this run: a continued task ends here.
    public static func settled(_ phase: UploadSnapshot.Phase) -> Bool {
        switch phase {
        case .finished, .storageFull, .paused(.person), .idle: true
        case .checking, .uploading, .paused(.system), .waiting: false
        }
    }
}
