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

/// A call the media module could not complete. code is FFmpeg's negative error number; message is what
/// FFmpeg said.
public struct MediaError: Error, Sendable, Equatable {
    public let code: Int32
    public let message: String
}
