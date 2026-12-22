import Foundation
import Testing
import RPMMedia
@testable import RPMUpload

// Files and folders picked in Files, queued as bookmarks and read in place.

private let fixtures = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

/// a.mp3, sub/b.flac, cover.png, .hidden.mp3 and c.ape in a new folder.
private func pickedFolder() throws -> URL {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString)")
    try files.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try files.copyItem(at: fixtures.appendingPathComponent("cbr.mp3"), to: root.appendingPathComponent("a.mp3"))
    try files.copyItem(at: fixtures.appendingPathComponent("plain.flac"), to: root.appendingPathComponent("sub/b.flac"))
    try files.copyItem(at: fixtures.appendingPathComponent("cover.png"), to: root.appendingPathComponent("cover.png"))
    try files.copyItem(at: fixtures.appendingPathComponent("cbr.mp3"), to: root.appendingPathComponent(".hidden.mp3"))
    try Data([1, 2, 3]).write(to: root.appendingPathComponent("c.ape"))
    return root
}

private func size(_ url: URL) throws -> Int64 {
    Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1)
}

private func bookmark(_ track: QueuedTrack) -> FileBookmark? {
    if case .file(let bookmark) = track.origin { return bookmark }
    return nil
}

private func workFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func walksAFolderAndKeepsOnlyAudio() throws {
    let root = try pickedFolder()

    let result = try FilePick.tracks(from: [root])

    #expect(result.tracks.map(\.name) == ["a.mp3", "b.flac"])
    #expect(result.tracks.map { bookmark($0)?.child } == ["a.mp3", "sub/b.flac"])
    #expect(Set(result.tracks.compactMap { bookmark($0)?.data }).count == 1)
    #expect(result.tracks.allSatisfy { $0.facts == nil && $0.state == .waiting })
    #expect(result.refused == 1)
}

@Test func countsTheBytes() throws {
    let root = try pickedFolder()

    let result = try FilePick.tracks(from: [root])

    #expect(result.bytes == (try size(root.appendingPathComponent("a.mp3")) + size(root.appendingPathComponent("sub/b.flac"))))
}

@Test func theSameFilePickedTwiceIsOneTrack() throws {
    let root = try pickedFolder()
    let file = root.appendingPathComponent("a.mp3")

    let first = try FilePick.tracks(from: [file])
    let again = try FilePick.tracks(from: [file])

    #expect(first.tracks.map(\.id) == again.tracks.map(\.id))
    #expect(try FilePick.tracks(from: [root]).tracks.map(\.id) == FilePick.tracks(from: [root]).tracks.map(\.id))
}

@Test func aBookmarkFindsTheFileAgain() async throws {
    let root = try pickedFolder()
    let picked = try FilePick.tracks(from: [root.appendingPathComponent("a.mp3"), root])

    let single = try await FileReader().prepare(picked.tracks[0], in: try workFolder(), media: MediaModule.shared)
    let inFolder = try await FileReader().prepare(picked.tracks[2], in: try workFolder(), media: MediaModule.shared)
    defer {
        single.close()
        inFolder.close()
    }

    #expect(single.tags.text(.title) == "Parity")
    #expect(single.tags.whole(.trackNumber) == 3)
    #expect(single.originalSize == (try size(root.appendingPathComponent("a.mp3"))))
    #expect(single.cover?.mime == "image/png")
    guard case .file(let file, let ext) = single.audio, case .file(let child, let childExt) = inFolder.audio else {
        Issue.record("not files"); return
    }
    #expect(file.lastPathComponent == "a.mp3" && ext == ".mp3")
    #expect(child.path.hasSuffix("sub/b.flac") && childExt == ".flac")
}

@Test func aFileThatIsGoneIsAnError() async throws {
    let root = try pickedFolder()
    let picked = try FilePick.tracks(from: [root])
    try FileManager.default.removeItem(at: root.appendingPathComponent("a.mp3"))

    await #expect(throws: (any Error).self) {
        try await FileReader().prepare(picked.tracks[0], in: try workFolder(), media: MediaModule.shared)
    }
}

@Test func anyReaderAsksTheReaderForTheTracksOrigin() async throws {
    let (library, files) = (FakeReader(), FakeReader())
    let reader = AnyReader(library: library, files: files)
    let song = libraryTrack(1)
    let file = QueuedTrack(origin: .file(FileBookmark(data: Data([1]), child: nil)), name: "x.mp3", facts: nil)

    _ = try await reader.prepare(song, in: try workFolder(), media: FakeMedia())
    _ = try await reader.prepare(file, in: try workFolder(), media: FakeMedia())

    #expect(library.prepares.value == [song.id])
    #expect(files.prepares.value == [file.id])
}

@Test func aSecondPickAddsItsFiles() throws {
    let root = try pickedFolder()
    let first = try FilePick.tracks(from: [root.appendingPathComponent("a.mp3")])
    let second = try FilePick.tracks(from: [root.appendingPathComponent("sub/b.flac"), root.appendingPathComponent("c.ape")])

    let both = first.adding(second)

    #expect(both.tracks.map(\.name) == ["a.mp3", "b.flac"])
    #expect(both.refused == 1)
    #expect(both.bytes == first.bytes + second.bytes)
}

@Test func aFilePickedAgainIsCountedOnce() throws {
    let root = try pickedFolder()
    let first = try FilePick.tracks(from: [root.appendingPathComponent("a.mp3")])
    let again = try FilePick.tracks(from: [root.appendingPathComponent("a.mp3")])

    let both = first.adding(again)

    #expect(both.tracks.map(\.id) == first.tracks.map(\.id))
    #expect(both.bytes == first.bytes)
}
