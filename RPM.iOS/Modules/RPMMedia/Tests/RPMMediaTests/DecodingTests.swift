import AVFoundation
import Foundation
import Testing
@testable import RPMMedia

struct DecodingTests {
    /// Each fixture was made with an exact length. The decoder removes the encoder's padding, so it returns
    /// exactly that many frames: tracks of an album join without a gap.
    @Test(arguments: Expected.shared.files.filter { $0.value.frames44100 != nil }.keys.sorted())
    func decodesExactlyTheTracksSamples(_ name: String) async throws {
        let frames = try await MediaModule.shared.decodedFrames(of: fixture(name), sampleRate: 44100)
        #expect(frames == Expected.file(name).frames44100)
    }

    @Test(arguments: Expected.refusedCases)
    func decodingARefusedFileThrows(_ name: String) async throws {
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.decodedFrames(of: fixture(name), sampleRate: 44100)
        }
        #expect(!error.message.isEmpty)
    }

    /// The head clip rpm cloud plays first: AAC at 128 kbps, the first 3 seconds.
    @Test func renditionIsPlayableAac() async throws {
        let output = temp("head.m4a")
        try await MediaModule.shared.rendition(of: fixture("aac.m4a"), to: output, kilobits: 128, seconds: 3)
        let file = try AVAudioFile(forReading: output)
        #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 3.0) <= 0.05)
        #expect(file.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC)
    }

    @Test func wholeTrackRendition() async throws {
        let output = temp("whole.m4a")
        try await MediaModule.shared.rendition(of: fixture("plain.flac"), to: output, kilobits: 128, seconds: 0)
        let file = try AVAudioFile(forReading: output)
        #expect(abs(Double(file.length) / file.processingFormat.sampleRate - 6.0) <= 0.05)
    }
}

struct LoudnessTests {
    /// By ITU-R BS.1770 a 1 kHz sine whose peak is at -23 dBFS on both channels measures -23 LUFS, and its
    /// true peak is that amplitude.
    @Test(arguments: ["sine-23.flac", "sine-33.flac"])
    func loudnessOfASine(_ name: String) async throws {
        let want = try #require(Expected.shared.loudness[name])
        let measured = try #require(try await MediaModule.shared.loudness(of: fixture(name)))
        #expect(abs(measured.lufs - want.lufs) <= 0.1)
        #expect(abs(measured.truePeak - want.truePeak) <= 0.001)
    }

    @Test(arguments: Expected.refusedCases)
    func loudnessOfARefusedFileThrows(_ name: String) async throws {
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.loudness(of: fixture(name))
        }
        #expect(!error.message.isEmpty)
    }
}
