import Foundation
import ImageIO
import RPMMedia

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

    /// A cover as the server will sign for it. JPEG, PNG and WebP are sent as they are. Any other picture
    /// (GIF, BMP, TIFF) is sent as a JPEG made from it, so the bytes match the type they are sent as.
    /// Nil when such a picture cannot be read.
    public static func signableCover(_ cover: Picture) -> Picture? {
        if ["image/jpeg", "image/png", "image/webp"].contains(cover.mime) { return cover }
        guard let source = CGImageSourceCreateWithData(cover.data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Picture(data: jpeg as Data, mime: "image/jpeg")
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
