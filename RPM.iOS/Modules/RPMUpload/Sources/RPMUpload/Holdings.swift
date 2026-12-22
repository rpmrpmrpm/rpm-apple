import Foundation
import RPMKit
import RPMMedia

/// A song by its name and length, to find a track the account holds under another hash.
public struct SongKey: Codable, Sendable, Equatable {
    public let title: String
    public let artist: String
    public let album: String
    /// Seconds.
    public let duration: Double

    public init(title: String, artist: String, album: String, duration: Double) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }
}

/// What the account holds: every stored copy by the hash of its audio, and every stored track by its
/// name. A run builds it once from the listing and adds each track it completes, so the same audio twice
/// in one queue is found the second time.
public struct Holdings: Sendable {
    private var copiesByHash: [String: [StoredCopy]] = [:]
    /// Title, artist and album, trimmed and lower-cased, to the tracks with that name.
    private var songs: [String: [(rpmId: String, duration: Double, track: Int, disc: Int)]] = [:]

    public init(tracks: [CloudTrack]) {
        for track in tracks {
            let copy = Release.copy(of: track)
            copiesByHash[track.sha256, default: []].append(copy)
            // A linked track is never "already there" by name: cloud/verify answers for stored blobs only.
            guard track.source == .blob else { continue }
            addSong(rpmId: track.rpmId, title: track.title, artist: track.artist, album: track.album,
                    duration: track.tags?.durationSeconds ?? 0, track: copy.track, disc: copy.disc)
        }
    }

    public mutating func add(rpmId: String, sha256: String, copy: StoredCopy, song: SongKey?) {
        copiesByHash[sha256, default: []].append(copy)
        if let song {
            addSong(rpmId: rpmId, title: song.title, artist: song.artist, album: song.album, duration: song.duration,
                    track: copy.track, disc: copy.disc)
        }
    }

    public func holds(_ sha256: String) -> Bool {
        !(copiesByHash[sha256] ?? []).isEmpty
    }

    /// Every copy the account stores of this audio, with the record each is on. Empty when it holds none.
    public func copies(of sha256: String) -> [StoredCopy] {
        copiesByHash[sha256] ?? []
    }

    /// A stored track with the same title, artist and album (trimmed, any case, none of them blank), a
    /// length within 1 second, and the same track and disc number where both state one; or nil. It keeps
    /// a song from showing twice when the phone's copy of the audio is not byte for byte the copy a
    /// desktop stored. The numbers keep apart two tracks of one record with the same name, such as two
    /// interludes of the same length.
    public func sameSong(title: String?, artist: String?, album: String?, duration: Double,
                         track: Int, disc: Int) -> String? {
        guard duration > 0, let key = Self.key(title, artist, album) else { return nil }
        return songs[key]?.first {
            abs($0.duration - duration) <= 1 && Release.agrees($0.track, track) && Release.agrees($0.disc, disc)
        }?.rpmId
    }

    private mutating func addSong(rpmId: String, title: String?, artist: String?, album: String?, duration: Double,
                                  track: Int, disc: Int) {
        guard duration > 0, let key = Self.key(title, artist, album) else { return }
        songs[key, default: []].append((rpmId, duration, track, disc))
    }

    private static func key(_ title: String?, _ artist: String?, _ album: String?) -> String? {
        let parts = [title, artist, album].map { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return parts.contains(where: \.isEmpty) ? nil : parts.joined(separator: "\u{0}")
    }
}

/// Which canonical copy of an MP3 to send. The phone's frames come from AVFoundation, which can report
/// encoder trims that the desktop's FFmpeg does not use, so the engine makes a copy without the trims
/// and one with them, and sends the one whose hash the account already holds.
public enum CopyChoice {
    /// LAME's encoder delay in samples. Every start trim of 576 seen comes from a LAME header, which the
    /// desktop's FFmpeg reads.
    public static let lameDelay = 576

    /// The copy the account holds (the plain copy first). When it holds neither: the trimmed copy for a
    /// LAME delay, and the plain copy otherwise.
    public static func pick(plain: CanonicalCopy, trimmed: CanonicalCopy?, startTrim: Int,
                            holdings: Holdings) -> CanonicalCopy {
        if holdings.holds(plain.sha256) { return plain }
        guard let trimmed else { return plain }
        if holdings.holds(trimmed.sha256) { return trimmed }
        return startTrim == lameDelay ? trimmed : plain
    }
}
