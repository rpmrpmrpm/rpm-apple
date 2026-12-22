import Foundation
import RPMKit
import RPMMedia

/// The private half of a track: its tags, its art and its id. A desktop reads it to rebuild the file
/// (TagSidecar), so the names are the desktop's.
public enum Sidecar {
    /// The sidecar's JSON. A field with no value is left out, as the desktop does, and so is a
    /// MusicBrainz field that holds an rpm id.
    public static func json(tags: TrackTags, rpmId: String, path: String, extension: String,
                            art: Picture?) throws -> Data {
        var sidecar: [String: Any] = ["Version": 5, "RelativePath": path, "Extension": `extension`]
        for (field, value) in TrackIds.withoutRpmIds(tags).values where field != .rpmId && !value.isEmpty {
            sidecar[field.rawValue] = value.json
        }
        sidecar["RpmId"] = rpmId
        if let art {
            sidecar["Art"] = art.data.base64EncodedString()
            sidecar["ArtMime"] = art.mime
        }
        return try JSONSerialization.data(withJSONObject: sidecar, options: [.sortedKeys])
    }
}

extension CatalogueTags {
    /// The catalogue fields of a track, which complete writes to the account's row: the web's
    /// catalogueTags.
    public init(tags: TrackTags, extension: String) {
        self.init(durationSeconds: tags.real(.durationSeconds),
                  trackNumber: tags.whole(.trackNumber),
                  trackCount: tags.whole(.trackCount),
                  discNumber: tags.whole(.discNumber),
                  discCount: tags.whole(.discCount),
                  year: tags.whole(.year),
                  genre: tags.text(.genre),
                  albumArtist: tags.text(.albumArtist),
                  extension: `extension`,
                  channels: tags.whole(.channels),
                  sampleRate: tags.whole(.sampleRate),
                  bitsPerSample: tags.whole(.bitsPerSample),
                  bitrateKbps: tags.whole(.bitrateKbps),
                  codecDescription: tags.text(.codecDescription),
                  work: tags.text(.work),
                  movementName: tags.text(.movementName),
                  movementNumber: tags.whole(.movementNumber),
                  composer: tags.text(.composers),
                  // 0 is "not known", which the store reads as no answer and not as clean.
                  advisory: tags.whole(.advisory))
    }
}
