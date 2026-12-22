import Foundation

/// A field of a track's tags. The raw value is the field's name in the sidecar, which a desktop reads to
/// rebuild the file (TagSidecar), so the names are the desktop's and the web's, and must not change.
public enum TagField: String, CaseIterable, Codable, Sendable {
    case title = "Title"
    case artist = "Artist"
    case albumArtist = "AlbumArtist"
    case album = "Album"
    case genre = "Genre"
    case trackNumber = "TrackNumber"
    case trackCount = "TrackCount"
    case discNumber = "DiscNumber"
    case discCount = "DiscCount"
    case discSubtitle = "DiscSubtitle"
    case year = "Year"
    case composers = "Composers"
    case conductor = "Conductor"
    case comment = "Comment"
    case lyrics = "Lyrics"
    case grouping = "Grouping"
    case bpm = "Bpm"
    case copyright = "Copyright"
    case publisher = "Publisher"
    case isrc = "Isrc"
    case musicalKey = "MusicalKey"
    case releaseCountry = "ReleaseCountry"
    case titleSort = "TitleSort"
    case artistSort = "ArtistSort"
    case albumArtistSort = "AlbumArtistSort"
    case composerSort = "ComposerSort"
    case work = "Work"
    case movementName = "MovementName"
    case movementNumber = "MovementNumber"
    case movementCount = "MovementCount"
    case lyricist = "Lyricist"
    case arranger = "Arranger"
    case barcode = "Barcode"
    case catalogNumber = "CatalogNumber"
    case media = "Media"
    case releaseType = "ReleaseType"
    case originalYear = "OriginalYear"
    case musicBrainzRecordingId = "MusicBrainzRecordingId"
    case musicBrainzReleaseId = "MusicBrainzReleaseId"
    case musicBrainzReleaseGroupId = "MusicBrainzReleaseGroupId"
    case musicBrainzArtistId = "MusicBrainzArtistId"
    case musicBrainzReleaseArtistId = "MusicBrainzReleaseArtistId"
    case durationSeconds = "DurationSeconds"
    case channels = "Channels"
    case sampleRate = "SampleRate"
    case bitsPerSample = "BitsPerSample"
    case bitrateKbps = "BitrateKbps"
    case codecDescription = "CodecDescription"
    case rpmId = "RpmId"
    /// 1 explicit, 2 clean, 0 or absent not known.
    case advisory = "Advisory"

    /// What kind of value the field holds. A stored queue is read back by it, so a length of 200.0
    /// stays a real number and is not read as a whole one.
    enum Kind { case text, whole, real }

    var kind: Kind {
        switch self {
        case .durationSeconds, .bpm:
            .real
        case .trackNumber, .trackCount, .discNumber, .discCount, .year, .movementNumber, .movementCount,
             .originalYear, .channels, .sampleRate, .bitsPerSample, .bitrateKbps, .advisory:
            .whole
        default:
            .text
        }
    }
}

public enum TagValue: Codable, Sendable, Equatable {
    case text(String)
    case whole(Int)
    case real(Double)

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let whole = try? value.decode(Int.self) {
            self = .whole(whole)
        } else if let real = try? value.decode(Double.self) {
            self = .real(real)
        } else {
            self = .text(try value.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .text(let text): try value.encode(text)
        case .whole(let whole): try value.encode(whole)
        case .real(let real): try value.encode(real)
        }
    }

    /// The value as the sidecar's JSON holds it.
    var json: Any {
        switch self {
        case .text(let text): text
        case .whole(let whole): whole
        case .real(let real): real
        }
    }

    /// Whether the sidecar leaves the field out: the empty string and zero mean "not known", as on the
    /// web and the desktop. A real number that is not finite is not known either, and JSON cannot
    /// hold it.
    var isEmpty: Bool {
        switch self {
        case .text(let text): text.isEmpty
        case .whole(let whole): whole == 0
        case .real(let real): real == 0 || !real.isFinite
        }
    }
}

/// The tags of one track, by the sidecar's field names. A field that is not set is not known.
public struct TrackTags: Codable, Sendable, Equatable {
    private(set) var values: [TagField: TagValue]

    public init(_ values: [TagField: TagValue] = [:]) {
        self.values = values
    }

    public subscript(field: TagField) -> TagValue? {
        get { values[field] }
        set { values[field] = newValue }
    }

    /// The text of a field, or nil when it is not set. The empty string is given as it is.
    public func text(_ field: TagField) -> String? {
        switch values[field] {
        case .text(let text): text
        case .whole(let whole): String(whole)
        case .real(let real): String(real)
        case nil: nil
        }
    }

    /// A whole number, or 0 when the field is not set.
    public func whole(_ field: TagField) -> Int {
        switch values[field] {
        case .whole(let whole): whole
        case .real(let real): real.isFinite ? Int(real) : 0
        case .text, nil: 0
        }
    }

    /// A real number, or 0 when the field is not set or not finite. A whole number reads as a real one.
    public func real(_ field: TagField) -> Double {
        switch values[field] {
        case .real(let real): real.isFinite ? real : 0
        case .whole(let whole): Double(whole)
        case .text, nil: 0
        }
    }

    private struct Name: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let stored = try decoder.container(keyedBy: Name.self)
        var values: [TagField: TagValue] = [:]
        for name in stored.allKeys {
            // A field this version does not know is left out, so an older app can read a newer queue.
            guard let field = TagField(rawValue: name.stringValue) else { continue }
            values[field] = switch field.kind {
            case .text: .text(try stored.decode(String.self, forKey: name))
            case .whole: .whole(try stored.decode(Int.self, forKey: name))
            case .real: .real(try stored.decode(Double.self, forKey: name))
            }
        }
        self.values = values
    }

    public func encode(to encoder: any Encoder) throws {
        var stored = encoder.container(keyedBy: Name.self)
        for (field, value) in values {
            try stored.encode(value, forKey: Name(stringValue: field.rawValue))
        }
    }
}
