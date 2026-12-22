import Foundation
import RPMMedia

/// A file's tags, from FFmpeg's metadata, as the web's tag reader (music-metadata) gives them.
///
/// FFmpeg renames the common ID3, MP4 and Vorbis fields to its own keys ("title", "album_artist",
/// "track"). Other ID3 frames keep their frame id ("TSRC"), an ID3 TXXX frame and an MP4 freeform atom are
/// named by their description ("MusicBrainz Album Id"), and a Vorbis comment keeps the name it was written
/// with ("CATALOGNUMBER"). Each field below lists the keys it can arrive under; keys are compared without
/// case, and the first key that is found wins.
public enum FileTagReader {
    private static let text: [(TagField, [String])] = [
        (.artist, ["artist"]),
        (.albumArtist, ["album_artist"]),
        (.album, ["album"]),
        (.genre, ["genre"]),
        (.discSubtitle, ["TSST", "DISCSUBTITLE"]),
        (.conductor, ["CONDUCTOR"]),
        (.comment, ["comment"]),
        (.grouping, ["grouping", "GRP1"]),
        (.copyright, ["copyright"]),
        (.publisher, ["publisher", "LABEL", "ORGANIZATION"]),
        (.isrc, ["TSRC", "ISRC"]),
        (.musicalKey, ["TKEY", "KEY"]),
        (.releaseCountry, ["RELEASECOUNTRY", "MusicBrainz Album Release Country"]),
        (.titleSort, ["title-sort", "TITLESORT", "sort_name"]),
        (.artistSort, ["artist-sort", "ARTISTSORT", "sort_artist"]),
        (.albumArtistSort, ["TSO2", "ALBUMARTISTSORT", "sort_album_artist"]),
        (.composerSort, ["TSOC", "COMPOSERSORT", "sort_composer"]),
        (.work, ["WORK"]),
        (.movementName, ["MVNM", "Movement Name"]),
        (.lyricist, ["TEXT", "LYRICIST"]),
        (.arranger, ["ARRANGER"]),
        (.barcode, ["BARCODE"]),
        (.catalogNumber, ["CATALOGNUMBER"]),
        (.media, ["TMED", "MEDIA"]),
        (.releaseType, ["RELEASETYPE", "MusicBrainz Album Type"]),
    ]

    /// The MusicBrainz ids. FFmpeg joins a Vorbis comment that is given twice with ";", and the web takes
    /// the first value, so only the part before a ";" is kept. An id never holds one.
    private static let ids: [(TagField, [String])] = [
        (.musicBrainzRecordingId, ["MUSICBRAINZ_TRACKID", "MusicBrainz Track Id"]),
        (.musicBrainzReleaseId, ["MUSICBRAINZ_ALBUMID", "MusicBrainz Album Id"]),
        (.musicBrainzReleaseGroupId, ["MUSICBRAINZ_RELEASEGROUPID", "MusicBrainz Release Group Id"]),
        (.musicBrainzArtistId, ["MUSICBRAINZ_ARTISTID", "MusicBrainz Artist Id"]),
        (.musicBrainzReleaseArtistId, ["MUSICBRAINZ_ALBUMARTISTID", "MusicBrainz Album Artist Id"]),
    ]

    public static func tags(_ file: FileTags) -> TrackTags {
        var tags = TrackTags()
        let find = { (keys: [String]) in keys.lazy.compactMap { file.first($0) }.first { !$0.isEmpty } }

        let (title, marked) = ExplicitMark.split(file.first("title"))
        tags[.title] = title.map(TagValue.text)
        if marked { tags[.advisory] = .whole(ExplicitMark.advisoryExplicit) }

        for (field, keys) in text {
            tags[field] = find(keys).map(TagValue.text)
        }
        // FFmpeg names the ID3 frame TPE3 "performer", in lower case, and music-metadata reads that frame
        // as the conductor. A Vorbis comment keeps the case it was written in, and its PERFORMER names a
        // performer, so this key is compared with its case.
        if tags[.conductor] == nil,
           let tpe3 = file.entries.first(where: { $0.key == "performer" && !$0.value.isEmpty }) {
            tags[.conductor] = .text(tpe3.value)
        }
        for (field, keys) in ids {
            tags[field] = find(keys).map { TagValue.text(String($0.prefix { $0 != ";" })) }
        }

        let composers = file.entries.filter { $0.key.caseInsensitiveCompare("composer") == .orderedSame }
            .map(\.value).filter { !$0.isEmpty }
        if !composers.isEmpty { tags[.composers] = .text(composers.joined(separator: "; ")) }

        // An ID3 lyrics frame is named "lyrics-" and its language ("lyrics-eng").
        let lyrics = file.entries.first {
            let key = $0.key.lowercased()
            return key == "lyrics" || key == "unsyncedlyrics" || key.hasPrefix("lyrics-")
        }
        tags[.lyrics] = lyrics.map { .text($0.value) }

        // "3/12" is a number and a count. A separate total takes the place of the count after the "/".
        let track = pair(file.first("track"))
        tags[.trackNumber] = .whole(track.number)
        tags[.trackCount] = .whole(find(["TRACKTOTAL", "TOTALTRACKS"]).flatMap(parseInt) ?? track.count)
        let disc = pair(file.first("disc"))
        tags[.discNumber] = .whole(disc.number)
        tags[.discCount] = .whole(find(["DISCTOTAL", "TOTALDISCS"]).flatMap(parseInt) ?? disc.count)
        let movement = pair(find(["MVIN", "Movement"]))
        tags[.movementNumber] = .whole(movement.number)
        tags[.movementCount] = .whole(find(["Movement Total"]).flatMap(parseInt) ?? movement.count)

        // The year is the first four characters of the date, as music-metadata reads it.
        let year = file.first("date").flatMap { parseInt(String($0.prefix(4))) }
            ?? file.first("year").flatMap(parseInt)
        tags[.year] = .whole(year ?? 0)
        tags[.originalYear] = .whole(find(["TORY", "ORIGINALYEAR"]).flatMap(parseInt) ?? 0)
        // music-metadata reads the tempo as a whole number.
        tags[.bpm] = .real(Double(find(["TBPM", "BPM"]).flatMap(parseInt) ?? 0))

        tags[.rpmId] = file.entries.first { entry in
            let key = entry.key.uppercased()
            return (key == "RPM_ID" || key.hasSuffix(":RPM_ID")) && !entry.value.isEmpty
        }.map { .text($0.value) }

        // The stream facts are FFmpeg's. The codec name is FFmpeg's long name, which is not the name
        // music-metadata gives.
        tags[.durationSeconds] = .real(file.duration)
        tags[.channels] = .whole(file.channels)
        tags[.sampleRate] = .whole(file.sampleRate)
        tags[.bitsPerSample] = .whole(file.bitsPerSample)
        tags[.bitrateKbps] = .whole(Int((Double(file.bitRate) / 1000).rounded()))
        tags[.codecDescription] = file.codec.isEmpty ? nil : .text(file.codec)
        return tags
    }

    /// A number and a count, "3/12", each read as JavaScript's parseInt reads it; 0 when there is none.
    private static func pair(_ value: String?) -> (number: Int, count: Int) {
        guard let value else { return (0, 0) }
        let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        return (parseInt(String(parts[0])) ?? 0, parts.count > 1 ? parseInt(String(parts[1])) ?? 0 : 0)
    }

    /// JavaScript's parseInt in base 10: white space, then a sign, then the leading digits. Nil when
    /// there are no digits.
    static func parseInt(_ text: String) -> Int? {
        var scalars = Substring(text).unicodeScalars.drop(while: JSText.isSpace)
        var negative = false
        if let sign = scalars.first, sign == "-" || sign == "+" {
            negative = sign == "-"
            scalars = scalars.dropFirst()
        }
        let digits = scalars.prefix { $0.value >= 0x30 && $0.value <= 0x39 }
        guard !digits.isEmpty, let value = Int(String(String.UnicodeScalarView(digits.prefix(18)))) else {
            return nil
        }
        return negative ? -value : value
    }
}
