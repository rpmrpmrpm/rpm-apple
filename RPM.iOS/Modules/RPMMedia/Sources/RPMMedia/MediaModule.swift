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
