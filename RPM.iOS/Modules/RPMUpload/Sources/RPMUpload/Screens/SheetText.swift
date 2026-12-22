import Foundation
import RPMKit

/// The texts of the upload sheet.
public enum SheetText {
    /// "412 of 1,284 tracks uploaded".
    public static func progress(_ s: UploadSnapshot) -> String {
        StripFace.count(s)
    }

    /// "2.1 GB of 6.2 GB, about 35 minutes left", or "2.1 GB of 6.2 GB" while there is no rate.
    public static func sizes(_ s: UploadSnapshot, secondsLeft: Double?) -> String {
        let done = SizeText.of(s.pickSentBytes)
        let total = SizeText.of(s.pickSentBytes + s.bytesLeft)
        guard let secondsLeft else { return Loc.get("Upload_SizeOf", done, total) }
        return Loc.get("Upload_SizeLeft", done, total, time(secondsLeft))
    }

    /// Why nothing is sent while the upload runs, or nil while it sends or the keys say it already
    /// (paused by the person). Shown at once, so a Resume shows that it was taken.
    public static func status(_ s: UploadSnapshot) -> String? {
        switch s.phase {
        case .checking: Loc.get("CloudChip_SummaryPreparingUpload")
        case .waiting(.wifi): Loc.get("Upload_WaitingWifi")
        case .waiting(.network): Loc.get("Upload_WaitingNetwork")
        case .waiting(.listing), .waiting(.service): Loc.get("Upload_WaitingService")
        case .idle, .uploading, .paused, .waiting(.foreground), .storageFull, .finished: nil
        }
    }

    /// The storage that a full store shows: the upload's quota, else the account's. The upload's is
    /// never older than the account's, because the app passes every quota it reads to the upload, and
    /// the upload also reads the quota itself when the store is full.
    public static func storeQuota(_ s: UploadSnapshot, account: CloudQuota?) -> CloudQuota? {
        s.quota ?? account
    }

    /// A time left in whole minutes, rounded up, at least one: "35 minutes", "3 hours, 10 minutes".
    public static func time(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute]
        formatter.maximumUnitCount = 2
        return formatter.string(from: TimeInterval(minutes * 60)) ?? ""
    }

    /// The failed tracks of one reason.
    public struct FailGroup: Equatable, Sendable {
        /// The strings key of the reason.
        public let reason: String
        /// "Audio could not be read (7)".
        public let title: String
        /// What the group means for the person, when there is more to say than the reason.
        public let line: String?
        /// The first tracks' titles.
        public let titles: [String]
        /// "and 5 more", when there are more tracks than titles.
        public let more: String?
        /// The same files may pass another time.
        public let tryAgain: Bool
    }

    /// The titles shown in a group, as on the canvas.
    static let titlesShown = 2

    /// The failures by reason: those the same file would meet again first, then those that can be tried
    /// again, each in the order the tracks failed.
    public static func groups(_ failed: [UploadSnapshot.Failed]) -> [FailGroup] {
        var order: [String] = []
        var byReason: [String: [UploadSnapshot.Failed]] = [:]
        for failure in failed {
            let key = "\(failure.permanent)\u{0}\(failure.reason)"
            if byReason[key] == nil { order.append(key) }
            byReason[key, default: []].append(failure)
        }
        let groups = order.compactMap { key -> FailGroup? in
            guard let tracks = byReason[key], let first = tracks.first else { return nil }
            let titles = tracks.compactMap { $0.title?.isEmpty == false ? $0.title : nil }
            let shown = Array(titles.prefix(titlesShown))
            let line: String? = !first.permanent ? Loc.get("Upload_TryAgainLine")
                : first.reason == "Cloud_FailChannels" ? Loc.get("Upload_ChannelsLine") : nil
            return FailGroup(reason: first.reason,
                             title: Loc.get("Upload_ReasonCount", Loc.get(first.reason), tracks.count.formatted()),
                             line: line, titles: shown,
                             more: tracks.count > shown.count ? Loc.get("Upload_AndMore", (tracks.count - shown.count).formatted()) : nil,
                             tryAgain: !first.permanent)
        }
        return groups.filter { !$0.tryAgain } + groups.filter(\.tryAgain)
    }
}
