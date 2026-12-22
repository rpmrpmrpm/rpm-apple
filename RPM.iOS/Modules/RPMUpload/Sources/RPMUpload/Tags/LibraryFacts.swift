import Foundation

/// What the phone's music library says about a song. The library's values are what the person sees in
/// the Music app, so they win over the file's own tags where the library has one.
public struct LibraryFacts: Codable, Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var genre: String?
    public var composer: String?
    /// 0 is "not known" for the numbers.
    public var trackNumber: Int
    public var trackCount: Int
    public var discNumber: Int
    public var discCount: Int
    public var year: Int
    /// The library can say "explicit" but not "clean", so false is "not known".
    public var explicit: Bool
    /// Seconds.
    public var duration: Double
    public var plays: Int
    /// Unix seconds, 0 when not known.
    public var lastPlayedAt: Int64
    /// Unix seconds, 0 when not known.
    public var addedAt: Int64
    /// With the dot (".m4a"), from the item's asset URL.
    public var fileExtension: String
    public var estimatedBytes: Int64

    public init(title: String?, artist: String?, albumArtist: String?, album: String?, genre: String?,
                composer: String?, trackNumber: Int, trackCount: Int, discNumber: Int, discCount: Int,
                year: Int, explicit: Bool, duration: Double, plays: Int, lastPlayedAt: Int64, addedAt: Int64,
                fileExtension: String, estimatedBytes: Int64) {
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.genre = genre
        self.composer = composer
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.year = year
        self.explicit = explicit
        self.duration = duration
        self.plays = plays
        self.lastPlayedAt = lastPlayedAt
        self.addedAt = addedAt
        self.fileExtension = fileExtension
        self.estimatedBytes = estimatedBytes
    }
}

extension TrackTags {
    /// The file's tags with the library's values over them. The library's title, artist, album, album
    /// artist, track and disc numbers and counts, year, genre and composer win where the library has a
    /// value; the file fills everything else. The length stays the file's, and is the library's only when
    /// the file gave none.
    public func overlaid(by facts: LibraryFacts) -> TrackTags {
        var tags = self

        let (title, marked) = ExplicitMark.split(facts.title)
        let texts: [(TagField, String?)] = [
            (.title, title), (.artist, facts.artist), (.albumArtist, facts.albumArtist), (.album, facts.album),
            (.genre, facts.genre), (.composers, facts.composer),
        ]
        for (field, value) in texts {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tags[field] = .text(value)
            }
        }

        let numbers: [(TagField, Int)] = [
            (.trackNumber, facts.trackNumber), (.trackCount, facts.trackCount), (.discNumber, facts.discNumber),
            (.discCount, facts.discCount), (.year, facts.year),
        ]
        for (field, value) in numbers where value > 0 {
            tags[field] = .whole(value)
        }

        if facts.explicit || marked { tags[.advisory] = .whole(ExplicitMark.advisoryExplicit) }
        if tags.real(.durationSeconds) <= 0 && facts.duration > 0 { tags[.durationSeconds] = .real(facts.duration) }
        return tags
    }

    /// For MP3 frames without their header (`PreparedAudio.rawMP3`). FFmpeg then works the length out
    /// from the first frame's bit rate, which is wrong for a VBR file: 30 seconds with a quiet start read
    /// as 124. The library's length is used instead, and the bit rate is the frames' size over it. With no
    /// length from the library, the tags are left as they are.
    public func withLengthOfRawFrames(seconds: Double, bytes: Int64) -> TrackTags {
        guard seconds > 0 else { return self }
        var tags = self
        tags[.durationSeconds] = .real(seconds)
        tags[.bitrateKbps] = .whole(Int((Double(bytes) * 8 / seconds / 1000).rounded()))
        return tags
    }
}
