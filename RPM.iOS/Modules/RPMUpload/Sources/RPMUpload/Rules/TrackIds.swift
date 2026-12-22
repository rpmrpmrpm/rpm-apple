import Foundation

/// The ids a track is stored under, and the ids that must not be sent as MusicBrainz ids.
public enum TrackIds {
    /// The id to upload a track under. A GUID in the file's own tags is kept, lower-cased, so a file
    /// that came from a desktop stays the same track. Anything else gets a new id from `mint`.
    public static func idFor(fileId: String?, mint: () -> String) -> String {
        guard let fileId,
              fileId.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
                           options: [.regularExpression, .caseInsensitive]) != nil
        else { return mint() }
        return fileId.lowercased()
    }

    /// Only the cover types the server will sign for; everything else is sent as JPEG.
    public static func normalizeMime(_ mime: String) -> String {
        mime == "image/png" || mime == "image/webp" ? mime : "image/jpeg"
    }

    /// Whether an id is one of rpm's own ("rpm-...", any case). Such an id names an entry in rpm's
    /// database and not in MusicBrainz.
    public static func isRpm(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("rpm-")
    }

    private static let musicBrainzFields: [TagField] = [
        .musicBrainzRecordingId, .musicBrainzArtistId, .musicBrainzReleaseId,
        .musicBrainzReleaseGroupId, .musicBrainzReleaseArtistId,
    ]

    /// The tags with every MusicBrainz field that holds an rpm id left out. A computer that restores the
    /// track writes those fields into the file's MusicBrainz tags, so an rpm id must never be in one.
    public static func withoutRpmIds(_ tags: TrackTags) -> TrackTags {
        var kept = tags
        for field in musicBrainzFields where isRpm(tags.text(field)) {
            kept[field] = nil
        }
        return kept
    }
}
