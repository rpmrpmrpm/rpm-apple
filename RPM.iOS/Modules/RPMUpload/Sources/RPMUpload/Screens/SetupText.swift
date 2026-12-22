import Foundation
import RPMKit

/// Whether rpm may read the music library. `MPMediaLibrary.authorizationStatus()` on the phone:
/// `.notDetermined` is `notAsked`, `.denied` and `.restricted` are `refused`.
public enum MusicAccess: Sendable, Equatable {
    case notAsked
    case refused
    case granted
}

/// What the access key does. iOS asks the person only once, so after a refusal the key opens the app's
/// page in Settings.
public enum LibraryAccessKey: Sendable, Equatable {
    case ask
    case openSettings
}

/// The texts of the welcome's music step and the Add music sheet.
public enum SetupText {
    public static func accessKey(_ access: MusicAccess) -> LibraryAccessKey? {
        switch access {
        case .notAsked: .ask
        case .refused: .openSettings
        case .granted: nil
        }
    }

    /// The lines of the "Music on this phone" tile. `count` is nil while the library is read, and when it
    /// could not be read: nothing is said about counts then. `bytes` is nil until the first size is known.
    public static func libraryLines(count: LibraryCount?, bytes: Int64?, access: MusicAccess) -> [String] {
        guard access == .granted else { return [Loc.get("Upload_LibraryAccess")] }
        guard let count else { return [] }
        var lines: [String] = []
        let readable = count.readable
        if let bytes {
            let size = SizeText.of(bytes)
            lines.append(readable == 1 ? Loc.get("Upload_TracksSizeOne", size)
                         : Loc.get("Upload_TracksSize", readable.formatted(), size))
        } else {
            lines.append(readable == 1 ? Loc.get("Upload_CanBeUploadedOne")
                         : Loc.get("Upload_CanBeUploaded", readable.formatted()))
        }
        if count.protected > 0 {
            lines.append(count.protected == 1 ? Loc.get("Upload_ProtectedCountOne")
                         : Loc.get("Upload_ProtectedCount", count.protected.formatted()))
        }
        if count.notDownloaded > 0 {
            lines.append(count.notDownloaded == 1 ? Loc.get("Upload_NotDownloadedCountOne")
                         : Loc.get("Upload_NotDownloadedCount", count.notDownloaded.formatted()))
        }
        return lines
    }

    /// The "Open Music" key shows with the line about songs that are not downloaded.
    public static func showsOpenMusic(_ count: LibraryCount?) -> Bool {
        (count?.notDownloaded ?? 0) > 0
    }

    /// The "Other music on this phone" tile's line once files are picked.
    public static func filesLine(_ picked: FilePickResult?) -> String? {
        guard let picked, !picked.tracks.isEmpty else { return nil }
        let size = SizeText.of(picked.bytes)
        return picked.tracks.count == 1 ? Loc.get("Upload_TracksSizeOne", size)
            : Loc.get("Upload_TracksSize", picked.tracks.count.formatted(), size)
    }

    /// "6.2 GB of 25 GB used after this upload". Nil while the quota is not known, and for unlimited
    /// storage, where the line says nothing useful.
    public static func usedAfter(quota: CloudQuota?, adding: Int64) -> String? {
        guard let quota, !quota.unlimited else { return nil }
        return Loc.get("Upload_UsedAfter", SizeText.of(quota.usedBytes + max(0, adding)), SizeText.of(quota.quotaBytes))
    }

    /// "Upload 1,284 tracks", dimmed when there is nothing to upload.
    public static func uploadKey(tracks: Int) -> (label: String, enabled: Bool) {
        (tracks == 1 ? Loc.get("Upload_UploadCountOne") : Loc.get("Upload_UploadCount", tracks.formatted()), tracks > 0)
    }
}
