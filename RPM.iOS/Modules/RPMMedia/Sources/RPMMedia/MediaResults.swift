import Foundation

/// A canonical copy: the audio of a file with every tag removed and nothing re-encoded, as the desktop
/// app makes it. Its SHA-256 is the key of the blob in rpm cloud.
public struct CanonicalCopy: Sendable, Equatable {
    public let url: URL
    /// Lower-case hex.
    public let sha256: String
    public let size: Int64
}

/// The encoder delay and padding of an MP3, in samples, as AVFoundation reports them for the frames it
/// gives (the first and last sample buffers' trim attachments).
public struct GaplessTrims: Sendable, Equatable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// The Chromaprint fingerprint of a whole file, as the desktop's fpcalc gives it.
public struct Fingerprint: Sendable, Equatable {
    /// The compressed form, in the base64 that AcoustID reads.
    public let text: String
    /// The sub-fingerprints, which the rpm database matches on.
    public let raw: [Int32]
    public let seconds: Double
}

/// How loud a whole track is, by ITU-R BS.1770, measured as the desktop and the browser measure it.
public struct Loudness: Sendable, Equatable {
    /// Integrated loudness.
    public let lufs: Double
    /// The highest sample or inter-sample value, as a linear amplitude (1.0 is full scale).
    public let truePeak: Double
}

/// One tag as FFmpeg reads it, with FFmpeg's name for the key ("title", "album_artist", "track").
public struct Tag: Sendable, Equatable {
    public let key: String
    public let value: String
}

/// A picture inside an audio file, with its bytes unchanged.
public struct Picture: Sendable, Equatable {
    public let data: Data
    /// "image/jpeg" or "image/png".
    public let mime: String
}

/// The tags of a file: the container's, then the audio stream's.
public struct FileTags: Sendable, Equatable {
    public let entries: [Tag]
    /// Seconds, or 0 when the file does not say.
    public let duration: Double
    /// nil when the file has no picture, or one in another format than JPEG or PNG.
    public let picture: Picture?

    /// The first value for key. Keys are compared without case, because each container writes them its
    /// own way ("TITLE" in a FLAC file, "title" in an MP4 file).
    public func first(_ key: String) -> String? {
        entries.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }
}

/// A call the media module could not complete. code is FFmpeg's negative error number; message is what
/// FFmpeg said.
public struct MediaError: Error, Sendable, Equatable {
    public let code: Int32
    public let message: String
}
