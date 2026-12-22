import AVFoundation
import CoreMedia
import Foundation
import RPMMedia

/// A failure while taking the audio out of the music library, in AVFoundation's words.
public struct LibraryExportError: Error, CustomStringConvertible {
    public let description: String
}

/// Takes a song's audio out of the phone's music library in a form whose canonical copy equals the
/// desktop's copy of the same file:
///
/// - AAC and ALAC: the samples are read as they are stored and written to a new `.m4a` with the file's
///   tags, without the cover (`embeddedPicture` gives it). The encoder delay and padding arrive as trims on the sample buffers, and the writer keeps them
///   as the file's edit list. A passthrough export loses an edit list that an encoder other than Apple's
///   wrote.
/// - WAV: a passthrough export into `.wav`.
/// - AIFF: AVFoundation writes every AIFF as AIFC, which FFmpeg copies as AIFC, so big-endian integer
///   samples are written into a plain AIFF here. Other AIFF and AIFC files go through a passthrough
///   export into `.aifc`. The media module has no CAF demuxer, so CAF is not used.
/// - MP3: no export type keeps the frames, so they are read without a header. The encoder delay is the
///   start trim of the first buffer. The padding is the end trim of a buffer when one carries it, and
///   otherwise what the frames hold beyond the track's duration. The media module writes both back.
public enum LibraryExport {
    /// `fileExtension` is the extension of the library item's own file, with the dot (".m4a").
    public static func export(_ asset: URL, fileExtension: String, into folder: URL) async throws -> PreparedAudio {
        switch fileExtension.lowercased() {
        case ".m4a", ".m4b", ".mp4":
            let output = folder.appendingPathComponent("export.m4a")
            try await rewrite(asset, to: output)
            return .file(output, extension: fileExtension)
        case ".wav":
            return .file(try await passthrough(asset, to: folder.appendingPathComponent("export.wav"), as: .wav),
                         extension: fileExtension)
        case ".aif", ".aiff":
            if let file = try await plainAIFF(of: asset, to: folder.appendingPathComponent("export.aiff")) {
                return .file(file, extension: fileExtension)
            }
            return .file(try await passthrough(asset, to: folder.appendingPathComponent("export.aifc"), as: .aifc),
                         extension: fileExtension)
        case ".aifc":
            return .file(try await passthrough(asset, to: folder.appendingPathComponent("export.aifc"), as: .aifc),
                         extension: fileExtension)
        case ".mp3":
            return try await rawFrames(of: asset, to: folder.appendingPathComponent("raw.mp3"))
        default:
            throw LibraryExportError(description: "No way to take \(fileExtension) audio out of the music library.")
        }
    }

    private static func passthrough(_ asset: URL, to output: URL, as type: AVFileType) async throws -> URL {
        try? FileManager.default.removeItem(at: output)
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: asset), presetName: AVAssetExportPresetPassthrough)
        else { throw LibraryExportError(description: "The music library cannot export this song.") }
        if #available(iOS 18, macOS 15, *) {
            do {
                try await session.export(to: output, as: type)
            } catch {
                throw LibraryExportError(description: error.localizedDescription)
            }
        } else {
            session.outputURL = output
            session.outputFileType = type
            await session.export()
            guard session.status == .completed else {
                throw LibraryExportError(description: session.error?.localizedDescription ?? "The export did not finish.")
            }
        }
        return output
    }

    /// The stored samples, unchanged, in a new `.m4a`.
    private static func rewrite(_ asset: URL, to output: URL) async throws {
        try? FileManager.default.removeItem(at: output)
        let source = try await Source(asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
        // The file's own tags, which the canonical copy leaves out. Not the cover: the writer puts it before
        // its iTunSMPB, FFmpeg gives the encoder delay to the last stream it has made, and the cover is a
        // stream to FFmpeg. The audio would lose its delay and the canonical copy would differ.
        writer.metadata = source.metadata.filter { $0.commonKey != .commonKeyArtwork }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: source.format)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw LibraryExportError(description: "The song's audio cannot be written.") }
        writer.add(input)
        try source.start()
        guard writer.startWriting() else { throw words(writer.error, or: "The work file cannot be written.") }
        writer.startSession(atSourceTime: .zero)
        while let buffer = source.frames.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            try await waitForRoom(in: input, of: writer)
            guard input.append(buffer) else {
                writer.cancelWriting()
                throw words(writer.error, or: "The song's audio cannot be written.")
            }
        }
        guard source.reader.status == .completed else {
            writer.cancelWriting()
            throw words(source.reader.error, or: "The song's audio could not be read to the end.")
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw words(writer.error, or: "The work file cannot be written.") }
    }

    /// Returns when the input takes the next buffer. Throws when the writer has stopped (a full disk, for
    /// example): its input then never has room again.
    static func waitForRoom(in input: AVAssetWriterInput, of writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw words(writer.error, or: "The work file cannot be written.") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// The MP3 frames as they are stored, and the trims in frames.
    private static func rawFrames(of asset: URL, to output: URL) async throws -> PreparedAudio {
        let source = try await Source(asset)
        guard let rate = source.format.flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate }),
              rate > 0 else { throw LibraryExportError(description: "The song's sample rate is not known.") }
        try source.start()

        guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
            throw LibraryExportError(description: "The work file cannot be written.")
        }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        var start: Int?
        var marked: Int?
        var held = CMTime.zero
        while let buffer = source.frames.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            if start == nil { start = trim(kCMSampleBufferAttachmentKey_TrimDurationAtStart, of: buffer, rate: rate) ?? 0 }
            marked = trim(kCMSampleBufferAttachmentKey_TrimDurationAtEnd, of: buffer, rate: rate) ?? marked
            held = CMTimeAdd(held, CMSampleBufferGetDuration(buffer))
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var bytes = Data(count: CMBlockBufferGetDataLength(block))
            let status = bytes.withUnsafeMutableBytes { pointer in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: pointer.count, destination: pointer.baseAddress!)
            }
            guard status == noErr else { throw LibraryExportError(description: "The song's audio cannot be read (\(status)).") }
            try handle.write(contentsOf: bytes)
        }
        guard source.reader.status == .completed else {
            throw words(source.reader.error, or: "The song's audio could not be read to the end.")
        }
        let first = start ?? 0
        // A VBR file reports no end trim; its padding is what the frames hold beyond the duration.
        let beyond = frames(held, rate: rate) - first - frames(source.duration, rate: rate)
        return .rawMP3(output, trims: GaplessTrims(start: first, end: marked ?? max(0, beyond)))
    }

    /// The cover in the file's own tags, with its bytes as they are stored, or nil when there is none or
    /// it is not PNG, JPEG or WebP.
    public static func embeddedPicture(of asset: URL) async -> Picture? {
        guard let items = try? await AVURLAsset(url: asset).load(.metadata) else { return nil }
        for item in items where item.commonKey == .commonKeyArtwork {
            guard let data = try? await item.load(.dataValue), let mime = imageType(of: data) else { continue }
            return Picture(data: data, mime: mime)
        }
        return nil
    }

    /// The MIME type from the first bytes of an image.
    static func imageType(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.count == 12, head[0..<4] == [0x52, 0x49, 0x46, 0x46], head[8..<12] == [0x57, 0x45, 0x42, 0x50] {
            return "image/webp"
        }
        return nil
    }

    /// The stored samples in a plain AIFF (FORM, COMM, SSND), or nil when they are not big-endian integers.
    private static func plainAIFF(of asset: URL, to output: URL) async throws -> URL? {
        let source = try await Source(asset)
        guard let format = source.format.flatMap({ CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0,
              format.mFormatFlags & kAudioFormatFlagIsFloat == 0,
              format.mBitsPerChannel == 8 || format.mFormatFlags & kAudioFormatFlagIsBigEndian != 0,
              format.mChannelsPerFrame > 0, format.mBitsPerChannel > 0, format.mSampleRate > 0
        else { return nil }
        try source.start()

        try? FileManager.default.removeItem(at: output)
        guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
            throw LibraryExportError(description: "The work file cannot be written.")
        }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        // The sizes are written once the samples are counted.
        try handle.write(contentsOf: aiffHeader(format: format, frames: 0, bytes: 0))
        var bytes = 0
        while let buffer = source.frames.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var data = Data(count: CMBlockBufferGetDataLength(block))
            let status = data.withUnsafeMutableBytes { pointer in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: pointer.count, destination: pointer.baseAddress!)
            }
            guard status == noErr else { throw LibraryExportError(description: "The song's audio cannot be read (\(status)).") }
            try handle.write(contentsOf: data)
            bytes += data.count
        }
        guard source.reader.status == .completed else {
            throw words(source.reader.error, or: "The song's audio could not be read to the end.")
        }
        // A chunk of odd length is followed by one pad byte.
        if bytes % 2 == 1 { try handle.write(contentsOf: Data([0])) }
        let frameBytes = Int(format.mChannelsPerFrame) * ((Int(format.mBitsPerChannel) + 7) / 8)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: aiffHeader(format: format, frames: bytes / frameBytes, bytes: bytes))
        return output
    }

    static func aiffHeader(format: AudioStreamBasicDescription, frames: Int, bytes: Int) -> Data {
        var header = Data()
        func text(_ value: String) { header.append(contentsOf: Array(value.utf8)) }
        func u32(_ value: Int) { withUnsafeBytes(of: UInt32(value).bigEndian) { header.append(contentsOf: $0) } }
        func u16(_ value: Int) { withUnsafeBytes(of: UInt16(value).bigEndian) { header.append(contentsOf: $0) } }
        text("FORM")
        u32(4 + (8 + 18) + (8 + 8 + bytes + bytes % 2))
        text("AIFF")
        text("COMM")
        u32(18)
        u16(Int(format.mChannelsPerFrame))
        u32(frames)
        u16(Int(format.mBitsPerChannel))
        header.append(extended(format.mSampleRate))
        text("SSND")
        u32(8 + bytes)
        u32(0)
        u32(0)
        return header
    }

    /// An 80-bit IEEE 754 extended number, as AIFF stores the sample rate.
    static func extended(_ value: Double) -> Data {
        var data = Data(count: 10)
        guard value > 0, value.isFinite else { return data }
        let exponent = Int(floor(log2(value)))
        let mantissa = UInt64(value / pow(2, Double(exponent - 63)))
        let biased = UInt16(exponent + 16383)
        data[0] = UInt8(biased >> 8)
        data[1] = UInt8(biased & 0xff)
        for index in 0..<8 { data[2 + index] = UInt8((mantissa >> (56 - 8 * UInt64(index))) & 0xff) }
        return data
    }

    /// The audio track of an asset, opened for its stored samples.
    private struct Source {
        let reader: AVAssetReader
        let frames: AVAssetReaderTrackOutput
        let format: CMFormatDescription?
        let duration: CMTime
        let metadata: [AVMetadataItem]

        init(_ url: URL) async throws {
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                throw LibraryExportError(description: "The song has no audio track.")
            }
            format = try await track.load(.formatDescriptions).first
            duration = try await track.load(.timeRange).duration
            metadata = try await asset.load(.metadata)
            reader = try AVAssetReader(asset: asset)
            frames = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            frames.alwaysCopiesSampleData = false
            guard reader.canAdd(frames) else { throw LibraryExportError(description: "The song's audio cannot be read.") }
            reader.add(frames)
        }

        func start() throws {
            guard reader.startReading() else { throw LibraryExport.words(reader.error, or: "The song's audio cannot be read.") }
        }
    }

    private static func trim(_ key: CFString, of buffer: CMSampleBuffer, rate: Double) -> Int? {
        // The cast cannot fail after the type check; without the check, an attachment of another type
        // would stop the app.
        guard let value = CMGetAttachment(buffer, key: key, attachmentModeOut: nil),
              CFGetTypeID(value) == CFDictionaryGetTypeID() else { return nil }
        let time = CMTimeMakeFromDictionary((value as! CFDictionary))
        return time.isNumeric ? frames(time, rate: rate) : nil
    }

    private static func frames(_ time: CMTime, rate: Double) -> Int {
        time.isNumeric ? Int((time.seconds * rate).rounded()) : 0
    }

    static func words(_ error: (any Error)?, or fallback: String) -> LibraryExportError {
        LibraryExportError(description: error?.localizedDescription ?? fallback)
    }
}
