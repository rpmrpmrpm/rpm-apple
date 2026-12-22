import Foundation
import Testing
@testable import RPMMedia

/// An iPhone's music library gives the frames of an MP3 without its LAME header, and reports the header's
/// delay and padding as trims. Written back in, the canonical copy equals the desktop's copy of the
/// original file.
struct RawMp3Tests {
    @Test(arguments: [("cbr.raw.mp3", "cbr.mp3"), ("vbr.raw.mp3", "vbr.mp3"), ("shortpad.raw.mp3", "shortpad.mp3")])
    func rawMp3WithTrimsEqualsDesktopCopyOfOriginal(_ raw: String, _ original: String) async throws {
        let e = Expected.file(raw)
        let trims = GaplessTrims(start: try #require(e.startTrim), end: try #require(e.endTrim))
        let output = temp(raw)
        let copy = try await MediaModule.shared.canonical(ofRawMP3: fixture(raw), to: output, trims: trims)
        #expect(copy.sha256 == Expected.file(original).canonicalSha256)
        #expect(!FileManager.default.fileExists(atPath: output.path + ".work.mp3"))
    }

    /// Without the trims the copy differs, so the trims are what make the match.
    @Test func rawMp3WithoutTrimsDiffers() async throws {
        let copy = try await MediaModule.shared.canonical(of: fixture("cbr.raw.mp3"), to: temp("cbr.raw.mp3"))
        #expect(copy.sha256 != Expected.file("cbr.mp3").canonicalSha256)
    }

    @Test func trimmedRefusesOtherOutputs() async throws {
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.canonical(ofRawMP3: fixture("cbr.raw.mp3"), to: temp("x.m4a"),
                                                   trims: GaplessTrims(start: 576, end: 936))
        }
        #expect(error.message.contains("MP3"))
    }

    @Test(arguments: Expected.refusedCases)
    func trimmedOfRefusedFileThrows(_ name: String) async throws {
        let output = temp("out.mp3")
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.canonical(ofRawMP3: fixture(name), to: output, trims: GaplessTrims(start: 576, end: 936))
        }
        #expect(!error.message.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(!FileManager.default.fileExists(atPath: output.path + ".work.mp3"))
    }
}
