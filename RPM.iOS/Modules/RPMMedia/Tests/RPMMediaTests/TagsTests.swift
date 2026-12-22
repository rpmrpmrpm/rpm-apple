import Foundation
import Testing
@testable import RPMMedia

struct TagsTests {
    @Test(arguments: Expected.shared.files.filter { !($0.value.tags ?? [:]).isEmpty }.keys.sorted())
    func tagsMatchTheFile(_ name: String) async throws {
        let tags = try await MediaModule.shared.tags(of: fixture(name))
        for (key, value) in Expected.file(name).tags ?? [:] {
            #expect(tags.first(key) == value, "\(key) in \(name)")
        }
    }

    @Test func keysCompareWithoutCase() async throws {
        let tags = try await MediaModule.shared.tags(of: fixture("plain.flac"))
        #expect(tags.first("TITLE") == "Parity")
        #expect(tags.first("Title") == "Parity")
    }

    @Test(arguments: Expected.shared.files.filter { $0.value.pictureMime != nil }.keys.sorted())
    func pictureIsTheCover(_ name: String) async throws {
        let tags = try await MediaModule.shared.tags(of: fixture(name))
        let picture = try #require(tags.picture)
        #expect(picture.mime == Expected.file(name).pictureMime)
        let cover = picture.mime == "image/webp" ? "cover.webp" : "cover.png"
        #expect(picture.data == (try Data(contentsOf: fixture(cover))))
    }

    @Test(arguments: Expected.shared.files.filter { $0.value.stream != nil }.keys.sorted())
    func streamFactsAreFFmpegs(_ name: String) async throws {
        let tags = try await MediaModule.shared.tags(of: fixture(name))
        let stream = try #require(Expected.file(name).stream)
        #expect(tags.codec == stream.codec, "\(name)")
        #expect(tags.channels == stream.channels, "\(name)")
        #expect(tags.sampleRate == stream.sampleRate, "\(name)")
        #expect(tags.bitsPerSample == stream.bitsPerSample, "\(name)")
        #expect(tags.bitRate == stream.bitRate, "\(name)")
    }

    @Test func noPictureIsNil() async throws {
        let tags = try await MediaModule.shared.tags(of: fixture("plain.flac"))
        #expect(tags.picture == nil)
    }

    @Test func durationIsTheTracks() async throws {
        let tags = try await MediaModule.shared.tags(of: fixture("plain.flac"))
        #expect(abs(tags.duration - 6.0) <= 0.01)
    }

    @Test(arguments: Expected.refusedCases)
    func tagsOfARefusedFileThrow(_ name: String) async throws {
        let error = try await #require(throws: MediaError.self) {
            try await MediaModule.shared.tags(of: fixture(name))
        }
        #expect(!error.message.isEmpty)
    }
}
