import Foundation
import Testing
@testable import RPMMedia

/// The phone's media module must give the same bytes and fingerprints as the desktop app: the hash of the
/// canonical copy is the key of the blob in rpm cloud, and the rpm database matches on the fingerprints.
struct CanonicalCopyTests {
    @Test(arguments: Expected.canonicalCases)
    func canonicalEqualsDesktop(_ name: String) async throws {
        let copy = try await MediaModule.shared.canonical(of: fixture(name), to: temp(name))
        #expect(copy.sha256 == Expected.file(name).canonicalSha256)
        #expect(copy.size == Expected.file(name).canonicalSize)
    }

    @Test func canonicalOfNonAsciiPath() async throws {
        let named = temp("Björk – Jóga 日本.mp3")
        try FileManager.default.copyItem(at: fixture("cbr.mp3"), to: named)
        let copy = try await MediaModule.shared.canonical(of: named, to: temp("Björk – Jóga 日本 copy.mp3"))
        #expect(copy.sha256 == Expected.file("cbr.mp3").canonicalSha256)
    }

    /// The MP4 muxer that .m4a chooses refuses E-AC-3; the desktop then writes the generic MP4 muxer.
    @Test func canonicalRetriesWithGenericMp4() async throws {
        let copy = try await MediaModule.shared.canonical(of: fixture("eac3.m4a"), to: temp("eac3.m4a"))
        #expect(copy.sha256 == Expected.file("eac3.m4a").canonicalSha256)
    }

    @Test(arguments: Expected.refusedCases)
    func canonicalOfRefusedFileThrows(_ name: String) async throws {
        let output = temp(name)
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.canonical(of: fixture(name), to: output)
        }
        #expect(!error.message.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func retryRule() {
        #expect(MediaModule.needsMp4Retry(extension: "m4a", error: "Could not find tag for codec eac3 in stream #0"))
        #expect(MediaModule.needsMp4Retry(extension: "M4B", error: "could not write header"))
        #expect(!MediaModule.needsMp4Retry(extension: "mp3", error: "Could not write header"))
        #expect(!MediaModule.needsMp4Retry(extension: "m4a", error: "Invalid data found when processing input"))
    }

    /// The module keeps its last error in one global buffer, so two calls at once must not mix their answers.
    @Test func twoCallsAtOnceKeepTheirOwnAnswers() async throws {
        for _ in 0..<4 {
            async let good = MediaModule.shared.canonical(of: fixture("cbr.mp3"), to: temp("cbr.mp3"))
            async let bad = MediaModule.shared.canonical(of: fixture("notaudio.mp3"), to: temp("notaudio.mp3"))
            #expect(try await good.sha256 == Expected.file("cbr.mp3").canonicalSha256)
            do {
                _ = try await bad
                Issue.record("notaudio.mp3 gave a canonical copy")
            } catch let error as MediaError {
                #expect(!error.message.isEmpty)
            }
        }
    }
}

struct FingerprintTests {
    @Test(arguments: Expected.fingerprintCases)
    func fingerprintEqualsFpcalc(_ name: String) async throws {
        let want = try #require(Expected.file(name).fingerprint)
        let print = try await MediaModule.shared.fingerprint(of: fixture(name))
        #expect(print.raw == want.raw)
        #expect(print.text == want.text)
        #expect(abs(print.seconds - want.seconds) <= 0.005)
    }

    @Test(arguments: Expected.refusedCases)
    func fingerprintOfRefusedFileThrows(_ name: String) async throws {
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.fingerprint(of: fixture(name))
        }
        #expect(!error.message.isEmpty)
    }
}
