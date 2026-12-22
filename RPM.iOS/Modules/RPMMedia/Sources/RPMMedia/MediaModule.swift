import CryptoKit
import Foundation
internal import RPMMediaC

/// The only way to call rpm's media module (FFmpeg and Chromaprint behind a small C interface).
///
/// The C module keeps the words of its last error in one global buffer and sets FFmpeg's global log
/// callback, so two calls at the same time would mix their errors. Every call therefore runs on one serial
/// queue. This file is the only one that imports RPMMediaC, so no other code can reach the C functions.
public final class MediaModule: Sendable {
    public static let shared = MediaModule()

    private let queue = DispatchQueue(label: "rpm.media")

    private init() {}

    /// Writes the canonical copy of source to output and returns its hash. The extension of output chooses
    /// the container, as it does for the desktop's ffmpeg: give it the extension of the source file.
    public func canonical(of source: URL, to output: URL) async throws -> CanonicalCopy {
        try await run {
            try Self.canonicalCopy(of: source, to: output)
            return try Self.hashed(output)
        }
    }

    /// Writes the canonical copy of MP3 frames that have no LAME header of their own, as the desktop would
    /// make it from an original whose header held trims. output must end in .mp3. A work file next to
    /// output (output with ".work.mp3" added) is used and removed.
    ///
    /// Whether to use trims at all is the caller's choice: the desktop's ffmpeg reads them only from a
    /// header that names LAME or FFmpeg, and AVFoundation reports trims for other headers too.
    public func canonical(ofRawMP3 source: URL, to output: URL, trims: GaplessTrims) async throws -> CanonicalCopy {
        try await run {
            let work = URL(fileURLWithPath: output.path + ".work.mp3")
            let code = source.withUnsafeFileSystemRepresentation { input in
                work.withUnsafeFileSystemRepresentation { workPath in
                    output.withUnsafeFileSystemRepresentation { out in
                        rpm_canonical_trimmed(input, workPath, out, Int32(trims.start), Int32(trims.end))
                    }
                }
            }
            if code < 0 {
                let error = Self.lastError(code: code)
                try? FileManager.default.removeItem(at: output)
                throw error
            }
            return try Self.hashed(output)
        }
    }

    public func fingerprint(of file: URL) async throws -> Fingerprint {
        try await run {
            let made = file.withUnsafeFileSystemRepresentation { path in rm_fingerprint(path) }
            guard let made else { throw Self.lastError(code: -1) }
            defer { rm_fingerprint_close(made) }
            let raw = UnsafeBufferPointer(start: rm_fingerprint_raw(made), count: Int(rm_fingerprint_frames(made)))
            return Fingerprint(text: String(cString: rm_fingerprint_text(made)),
                               raw: Array(raw),
                               seconds: rm_fingerprint_seconds(made))
        }
    }

    /// Writes a rendition of file: AAC-LC at the given rate in a faststart MP4, 44.1 kHz stereo, as rpm
    /// cloud streams it. seconds of 0 means the whole track, otherwise its first seconds.
    public func rendition(of file: URL, to output: URL, kilobits: Int, seconds: Double) async throws {
        try await run {
            let decoder = try Self.open(file, sampleRate: 44100)
            defer { rm_close(decoder) }
            let code = output.withUnsafeFileSystemRepresentation { out in
                rm_encode(decoder, out, Int32(kilobits), seconds)
            }
            if code < 0 {
                let error = Self.lastError(code: code)
                try? FileManager.default.removeItem(at: output)
                throw error
            }
        }
    }

    /// How many stereo frames file decodes to at sampleRate, with the encoder's padding removed.
    public func decodedFrames(of file: URL, sampleRate: Int) async throws -> Int {
        try await run {
            let decoder = try Self.open(file, sampleRate: sampleRate)
            defer { rm_close(decoder) }
            let frames: Int32 = 4096
            var samples = [Float](repeating: 0, count: Int(frames) * 2)
            var total = 0
            while true {
                let got = samples.withUnsafeMutableBufferPointer { rm_read_pcm(decoder, $0.baseAddress, frames) }
                if got < 0 { throw Self.lastError(code: got) }
                if got == 0 { return total }
                total += Int(got)
            }
        }
    }

    /// The loudness of file, or nil when it holds nothing above the absolute gate (silence, or too short).
    public func loudness(of file: URL) async throws -> Loudness? {
        try await run {
            var measured = RmLoudness()
            let code = file.withUnsafeFileSystemRepresentation { path in rm_loudness(path, &measured) }
            if code < 0 { throw Self.lastError(code: code) }
            guard measured.has_signal != 0 else { return nil }
            return Loudness(lufs: measured.lufs, truePeak: measured.true_peak)
        }
    }

    /// The tags and the picture of file.
    public func tags(of file: URL) async throws -> FileTags {
        try await run {
            let read = file.withUnsafeFileSystemRepresentation { path in rm_tags(path) }
            guard let read else { throw Self.lastError(code: -1) }
            defer { rm_tags_close(read) }
            let entries = (0..<rm_tags_count(read)).map { index in
                Tag(key: String(cString: rm_tags_key(read, index)), value: String(cString: rm_tags_value(read, index)))
            }
            var picture: Picture?
            if let bytes = rm_tags_picture(read), let mime = rm_tags_picture_mime(read) {
                picture = Picture(data: Data(bytes: bytes, count: Int(rm_tags_picture_size(read))), mime: String(cString: mime))
            }
            return FileTags(entries: entries, duration: rm_tags_duration(read), picture: picture,
                            codec: String(cString: rm_tags_codec(read)), channels: Int(rm_tags_channels(read)),
                            sampleRate: Int(rm_tags_sample_rate(read)),
                            bitsPerSample: Int(rm_tags_bits_per_sample(read)), bitRate: rm_tags_bit_rate(read))
        }
    }

    /// Opens file for decoding. Runs on the queue; the caller closes the decoder.
    private static func open(_ file: URL, sampleRate: Int) throws -> OpaquePointer {
        let decoder = file.withUnsafeFileSystemRepresentation { path in rm_open_path(path, Int32(sampleRate)) }
        guard let decoder else { throw lastError(code: -1) }
        return decoder
    }

    // MARK: - The canonical copy

    private static let mp4Family: Set<String> = ["m4a", "mp4", "m4b"]

    /// Whether a refused canonical copy is tried again with the generic MP4 muxer, as the desktop's
    /// CanonicalAudio does: the muxer that .m4a chooses refuses some codecs (E-AC-3, for example).
    static func needsMp4Retry(extension: String, error: String) -> Bool {
        guard mp4Family.contains(`extension`.lowercased()) else { return false }
        let said = error.lowercased()
        return said.contains("could not find tag for codec") || said.contains("could not write header")
    }

    /// Runs on the queue.
    private static func canonicalCopy(of source: URL, to output: URL) throws {
        func once(forceMp4: Bool) -> Int32 {
            source.withUnsafeFileSystemRepresentation { input in
                output.withUnsafeFileSystemRepresentation { out in
                    rpm_canonical(input, out, forceMp4 ? 1 : 0)
                }
            }
        }
        var code = once(forceMp4: false)
        if code < 0, needsMp4Retry(extension: output.pathExtension, error: lastWords()) {
            code = once(forceMp4: true)
        }
        if code < 0 {
            let error = lastError(code: code)
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    /// The SHA-256 and size of a file, read in 1 MiB parts.
    private static func hashed(_ url: URL) throws -> CanonicalCopy {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var size: Int64 = 0
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty {
            hash.update(data: part)
            size += Int64(part.count)
        }
        let hex = hash.finalize().map { String(format: "%02x", $0) }.joined()
        return CanonicalCopy(url: url, sha256: hex, size: size)
    }

    // MARK: - Calls and errors

    /// Runs work on the queue. Call the C functions only inside work.
    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// What FFmpeg said during the last call. Runs on the queue.
    private static func lastWords() -> String {
        String(cString: rpm_last_error()).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func lastError(code: Int32) -> MediaError {
        let words = lastWords()
        return MediaError(code: code, message: words.isEmpty ? "FFmpeg error \(code)" : words)
    }
}
