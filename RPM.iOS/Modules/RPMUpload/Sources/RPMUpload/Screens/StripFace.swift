import Foundation
import RPMKit

/// What the upload strip shows for a snapshot: the sleeve, the two lines, the key and the band. The
/// ring key that stands in for the strip while music plays shows the same band colour and fraction.
public struct StripFace: Equatable, Sendable {
    public enum Sleeve: Equatable, Sendable {
        case upload
        /// The cover of the track in progress.
        case cover(trackId: String)
        case pause
        case wifi
        case warning
        case check
    }

    public enum Key: Equatable, Sendable {
        case pause
        case play
        /// Opens the upload sheet.
        case open
        /// Closes the pick (`UploadEngine.endPick`).
        case dismiss
    }

    public enum Band: Equatable, Sendable {
        case none
        /// Cyan, with its glow.
        case cyan
        /// White at 0.40, no glow.
        case paused
        /// Cyan at 0.45, no glow: the upload waits for something outside it.
        case waitingWifi
        case red
        /// Cyan, the whole width.
        case full
    }

    public let sleeve: Sleeve
    public let line1: String
    public let line2: String
    public let key: Key
    public let band: Band
    /// How far the pick is, from 0 to 1. Failed tracks count as through, as in the system's progress.
    public let fraction: Double

    public init(sleeve: Sleeve, line1: String, line2: String, key: Key, band: Band, fraction: Double) {
        self.sleeve = sleeve
        self.line1 = line1
        self.line2 = line2
        self.key = key
        self.band = band
        self.fraction = fraction
    }

    /// How long a strip that finished without problems stays before it leaves by itself.
    public static let leaveAfter: Duration = .seconds(4)

    /// How long a cover stays on the sleeve at least. Tracks the account holds already pass in a
    /// moment, and their covers would flash past.
    public static let coverHold: Duration = .seconds(1)

    /// How long the sleeve waits before it shows the next cover, given when it showed the last one.
    public static func coverWait(shownAt: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Duration {
        guard let shownAt else { return .zero }
        return max(.zero, coverHold - (now - shownAt))
    }

    /// The strip of a snapshot, or nil when the pick has no track and no strip shows. `last` is the
    /// last track in progress (``StripTrack``), shown while the snapshot has none between two tracks.
    public static func of(_ s: UploadSnapshot, last: UploadSnapshot.Current?) -> StripFace? {
        guard s.total > 0 else { return nil }
        let counted = count(s)
        let units = ProgressUnits.of(s)
        let fraction = units.total > 0 ? Double(units.completed) / Double(units.total) : 0
        let shown = s.current ?? last
        let cover: Sleeve = shown.map { .cover(trackId: $0.trackId) } ?? .upload
        let playing = shown.map(nowLine) ?? source(s)

        switch s.phase {
        case .idle, .checking:
            return StripFace(sleeve: .upload, line1: Loc.get("CloudChip_SummaryPreparingUpload"), line2: source(s),
                             key: .pause, band: .none, fraction: fraction)
        case .uploading:
            return StripFace(sleeve: cover, line1: counted, line2: s.continuing ? Loc.get("Upload_Continuing") : playing,
                             key: .pause, band: .cyan, fraction: fraction)
        case .paused(.system), .waiting(.foreground):
            // The run goes on by itself when the app is on the screen.
            return StripFace(sleeve: cover, line1: counted, line2: Loc.get("Upload_Continuing"), key: .pause,
                             band: .cyan, fraction: fraction)
        case .paused(.person):
            return StripFace(sleeve: .pause, line1: Loc.get("CloudChip_CountPaused", counted),
                             line2: Loc.get("Upload_TapToContinue"), key: .play, band: .paused, fraction: fraction)
        case .waiting(.wifi):
            return StripFace(sleeve: .wifi, line1: counted, line2: Loc.get("Upload_WaitingWifi"), key: .pause,
                             band: .waitingWifi, fraction: fraction)
        case .waiting(.network):
            return StripFace(sleeve: .wifi, line1: counted, line2: Loc.get("Upload_WaitingNetwork"), key: .pause,
                             band: .waitingWifi, fraction: fraction)
        case .waiting(.listing), .waiting(.service):
            return StripFace(sleeve: .upload, line1: counted, line2: Loc.get("Upload_WaitingService"), key: .pause,
                             band: .waitingWifi, fraction: fraction)
        case .storageFull:
            return StripFace(sleeve: .warning, line1: Loc.get("Upload_StorageFullShort"), line2: counted, key: .open,
                             band: .red, fraction: fraction)
        case .finished:
            let failed = s.failed.count
            let line2 = failed == 0 ? Loc.get("CloudChip_StageDone")
                : failed == 1 ? Loc.get("Upload_FailedTapOne") : Loc.get("Upload_FailedTap", failed.formatted())
            return StripFace(sleeve: .check, line1: counted, line2: line2, key: .dismiss, band: .full, fraction: 1)
        }
    }

    /// A strip that finished without problems leaves by itself after ``leaveAfter``. With problems it
    /// stays until the person opens or dismisses it.
    public static func leavesBySelf(_ s: UploadSnapshot) -> Bool {
        s.total > 0 && s.phase == .finished && s.failed.isEmpty
    }

    /// "412 of 1,284 tracks uploaded".
    static func count(_ s: UploadSnapshot) -> String {
        let through = (s.uploaded + s.known).formatted()
        return s.total == 1 ? Loc.get("CloudChip_CountUploadOne", through, s.total.formatted())
            : Loc.get("CloudChip_CountUpload", through, s.total.formatted())
    }

    /// "Music on this phone, 1,284 tracks". A pick from both sources is named by the music library.
    private static func source(_ s: UploadSnapshot) -> String {
        let name = Loc.get(s.source == .files ? "Upload_FilesTile" : "Upload_LibraryTile")
        return s.total == 1 ? Loc.get("Upload_NameCountOne", name) : Loc.get("Upload_NameCount", name, s.total.formatted())
    }

    /// "Dancing Queen, ABBA", or what of it is known.
    fileprivate static func nowLine(_ current: UploadSnapshot.Current) -> String {
        [current.title, current.artist].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
    }
}

/// The last track in progress that the strip shows. Between two tracks the snapshot has no track in
/// progress for a moment, and the strip keeps this one, so its cover does not change to the upload
/// glyph and back. It is forgotten when the upload settles, so the next pick does not start with a
/// track of the last one.
public struct StripTrack: Sendable, Equatable {
    public private(set) var last: UploadSnapshot.Current?

    public init() {}

    public mutating func saw(_ s: UploadSnapshot) {
        if let current = s.current {
            last = current
        } else if s.total == 0 || ProgressUnits.settled(s.phase) {
            last = nil
        }
    }
}

/// The welcome's last step while the person's first song is being uploaded.
public enum WelcomeWait {
    /// The ring shows the track in progress, whichever it is: the first track may have failed, and the
    /// song is picked when any track lands. Nil while no track is in progress.
    public static func fraction(_ s: UploadSnapshot) -> Double? {
        s.current?.fraction
    }

    /// A song of the person's is on its way, so the last step waits for it: a pick has tracks, and has
    /// not ended with none of them in rpm cloud. A pick that ended with tracks in brings its song when
    /// the wall is read again at its end.
    public static func songComing(_ s: UploadSnapshot) -> Bool {
        s.total > 0 && !(s.phase == .finished && s.uploaded + s.known == 0)
    }

    /// "Dancing Queen, ABBA" under the ring: the track in progress. Nil while none is.
    public static func trackLine(_ s: UploadSnapshot) -> String? {
        s.current.map(StripFace.nowLine)
    }
}
