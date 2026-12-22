import Foundation
import RPMKit

/// One copy of a recording that the account stores, with where it sits on its record. 0 is "not known".
public struct StoredCopy: Codable, Sendable, Equatable {
    public let rpmId: String
    /// The record, as `Release.of` gives it. Nil when the copy has no album name.
    public let release: String?
    public let track: Int
    public let disc: Int

    public init(rpmId: String, release: String?, track: Int, disc: Int) {
        self.rpmId = rpmId
        self.release = release
        self.track = track
        self.disc = disc
    }
}

/// Which record a track is on, to compare two copies of the same audio. These are the desktop's
/// CloudAdoption rules, as the web has them.
public enum Release {
    /// The desktop's own pattern: it strips "Album (Disc 2)" and the like, so a set groups as one record.
    private static let discSuffix = "[\\s\\-–—_:,]*[(\\[]?\\s*(cd|disc|disk)\\s*[-_ ]?\\d+\\s*[)\\]]?$"

    /// The album name without its disc decoration. A name that is nothing but a decoration keeps it: an
    /// album called "Disc 2" would otherwise become the empty string and join every untitled record.
    public static func normalizedAlbumName(_ album: String) -> String {
        let trimmed = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed
            .replacingOccurrences(of: discSuffix, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? trimmed : stripped
    }

    /// The record as a key: its album artist (the artist when there is none) and its album name without
    /// the disc decoration. The path is not used, because two machines may file one record differently.
    /// Nil when there is no album name, because then nothing shows that two files are on one record.
    public static func of(albumArtist: String?, artist: String?, album: String?) -> String? {
        guard let album, !isBlank(album) else { return nil }
        let owner = isBlank(albumArtist) ? artist : albumArtist
        return "tags:\(norm(owner))|\(norm(normalizedAlbumName(album)))"
    }

    /// A stored copy as its catalogue row describes it.
    public static func copy(of track: CloudTrack) -> StoredCopy {
        StoredCopy(rpmId: track.rpmId,
                   release: of(albumArtist: track.tags?.albumArtist, artist: track.artist, album: track.album),
                   track: max(0, track.tags?.trackNumber ?? 0),
                   disc: max(0, track.tags?.discNumber ?? 0))
    }

    /// Whether two copies of the same audio are one track: the same record, and the same track and disc
    /// number where both sides state one. A side with no record is never the same release. The ids are
    /// not compared.
    public static func same(_ a: StoredCopy, _ b: StoredCopy) -> Bool {
        guard let release = a.release, release == b.release else { return false }
        return agrees(a.track, b.track) && agrees(a.disc, b.disc)
    }

    /// The id a track about to be uploaded should take: a stored copy of the same audio on the same
    /// record, or nil when there is none. One master on an album and on a compilation is the same audio,
    /// and each is a track of its own. When the track's own id (`ownId`, any case) is one of the copies,
    /// that copy wins: it is this file's earlier upload.
    public static func sameReleaseCopy(_ copies: [StoredCopy], track: StoredCopy, ownId: String?) -> String? {
        if let own = ownId?.lowercased(), let mine = copies.first(where: { $0.rpmId.lowercased() == own }) {
            return mine.rpmId
        }
        return copies.first(where: { same($0, track) })?.rpmId
    }

    /// Two track or disc numbers agree when they are equal or either is unknown (0 or less).
    static func agrees(_ a: Int, _ b: Int) -> Bool { a <= 0 || b <= 0 || a == b }

    private static func isBlank(_ text: String?) -> Bool {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func norm(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
