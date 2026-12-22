import Foundation
import Testing
@testable import RPMMedia

// rm_tags reads the rpm id from the ID3 UFID frame the desktop app writes, which FFmpeg does not read. The
// files here are made from the fixtures with tag bytes written by hand, so a size can be wrong on purpose.

private let id = "0f8fad5b-d9cb-469f-a165-70867728950e"

private func syncsafe(_ n: Int) -> [UInt8] {
    [UInt8(n >> 21 & 0x7F), UInt8(n >> 14 & 0x7F), UInt8(n >> 7 & 0x7F), UInt8(n & 0x7F)]
}

private func bigEndian(_ n: Int) -> [UInt8] {
    [UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)]
}

private func littleEndian(_ n: Int) -> [UInt8] { bigEndian(n).reversed() }

/// An ID3v2.3 tag with one UFID frame. `size` is the frame size written in the frame header; nil writes the
/// true size.
private func id3(owner: String, size: Int? = nil) -> [UInt8] {
    let body = Array(owner.utf8) + [0] + Array(id.utf8)
    let frame = Array("UFID".utf8) + bigEndian(size ?? body.count) + [0, 0] + body
    return Array("ID3".utf8) + [3, 0, 0] + syncsafe(frame.count) + frame
}

private func file(_ bytes: [UInt8], _ ext: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
    try Data(bytes).write(to: url)
    return url
}

/// The tag in front of the audio of cbr.mp3.
private func mp3(_ tag: [UInt8]) throws -> URL {
    try file(tag + Array(try Data(contentsOf: fixture("cbr.mp3"))), "mp3")
}

/// s16.wav with an "id3 " chunk at the end. `size` is the chunk size written in the chunk header; nil writes
/// the true size.
private func wav(_ payload: [UInt8], size: Int? = nil) throws -> URL {
    var bytes = Array(try Data(contentsOf: fixture("s16.wav")))
    bytes += Array("id3 ".utf8) + littleEndian(size ?? payload.count) + payload + (payload.count % 2 == 1 ? [0] : [])
    bytes.replaceSubrange(4..<8, with: littleEndian(bytes.count - 8))
    return try file(bytes, "wav")
}

struct RpmIdTests {
    @Test func theIdInAUfidFrameIsRead() async throws {
        let tags = try await MediaModule.shared.tags(of: mp3(id3(owner: "com.rpm.id")))
        #expect(tags.first("RPM_ID") == id)
    }

    @Test func aUfidFrameOfAnotherOwnerIsNotTheId() async throws {
        let tags = try await MediaModule.shared.tags(of: mp3(id3(owner: "http://musicbrainz.org")))
        #expect(tags.first("RPM_ID") == nil)
    }

    // The frame says it is longer than the tag. Read as it says, it would take in bytes of the audio.
    @Test func aUfidFrameLongerThanItsTagIsLeftOut() async throws {
        let tags = try await MediaModule.shared.tags(of: mp3(id3(owner: "com.rpm.id", size: 200)))
        #expect(tags.first("RPM_ID") == nil)
    }

    @Test func theIdInTheId3ChunkOfAWavFileIsRead() async throws {
        let tags = try await MediaModule.shared.tags(of: wav(id3(owner: "com.rpm.id")))
        #expect(tags.first("RPM_ID") == id)
    }

    // The chunk says it holds 2 GB, and the file ends in the middle of the frame.
    @Test func anId3ChunkCutShortByTheEndOfTheFileIsLeftOut() async throws {
        let tags = try await MediaModule.shared.tags(of: wav(Array(id3(owner: "com.rpm.id").dropLast(10)),
                                                             size: 0x7FFF_FFF0))
        #expect(tags.first("RPM_ID") == nil)
        #expect(tags.channels > 0)
    }
}
