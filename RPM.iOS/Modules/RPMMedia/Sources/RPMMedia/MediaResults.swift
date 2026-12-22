import Foundation

/// A canonical copy: the audio of a file with every tag removed and nothing re-encoded, as the desktop
/// app makes it. Its SHA-256 is the key of the blob in rpm cloud.
public struct CanonicalCopy: Sendable, Equatable {
    public let url: URL
    /// Lower-case hex.
    public let sha256: String
    public let size: Int64

    public init(url: URL, sha256: String, size: Int64) {
        self.url = url
        self.sha256 = sha256
        self.size = size
    }
}

/// The encoder delay and padding of an MP3, in samples. The start is the first sample buffer's trim
/// attachment. The end is the last end trim that AVFoundation attaches to any buffer; when it attaches
/// none, as for a VBR file, the end is the samples the frames hold beyond the file's duration.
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

    public init(text: String, raw: [Int32], seconds: Double) {
        self.text = text
        self.raw = raw
        self.seconds = seconds
    }
}

/// How loud a whole track is, by ITU-R BS.1770, measured as the desktop and the browser measure it.
public struct Loudness: Sendable, Equatable {
    /// Integrated loudness.
    public let lufs: Double
    /// The highest sample or inter-sample value, as a linear amplitude (1.0 is full scale).
    public let truePeak: Double

    public init(lufs: Double, truePeak: Double) {
        self.lufs = lufs
        self.truePeak = truePeak
    }
}

/// One tag as FFmpeg reads it, with FFmpeg's name for the key ("title", "album_artist", "track").
public struct Tag: Sendable, Equatable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// A picture inside an audio file, with its bytes unchanged.
public struct Picture: Sendable, Equatable {
    public let data: Data
    /// "image/jpeg", "image/png", "image/webp", "image/gif", "image/bmp" or "image/tiff".
    public let mime: String

    public init(data: Data, mime: String) {
        self.data = data
        self.mime = mime
    }
}

/// The tags of a file: the container's, then the audio stream's.
public struct FileTags: Sendable, Equatable {
    public let entries: [Tag]
    /// Seconds, or 0 when the file does not say.
    public let duration: Double
    /// nil when the file has no picture, or one in a format that has no MIME type above.
    public let picture: Picture?
    /// FFmpeg's long name of the audio codec ("AAC (Advanced Audio Coding)"), "" when it is not known.
    public let codec: String
    public let channels: Int
    public let sampleRate: Int
    /// The decoded sample size of a lossless or PCM codec; 0 for a lossy one.
    public let bitsPerSample: Int
    /// Bits per second: the audio stream's, or the whole file's when the stream does not say.
    public let bitRate: Int64

    public init(entries: [Tag], duration: Double, picture: Picture?, codec: String, channels: Int,
                sampleRate: Int, bitsPerSample: Int, bitRate: Int64) {
        self.entries = entries
        self.duration = duration
        self.picture = picture
        self.codec = codec
        self.channels = channels
        self.sampleRate = sampleRate
        self.bitsPerSample = bitsPerSample
        self.bitRate = bitRate
    }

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

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }
}
