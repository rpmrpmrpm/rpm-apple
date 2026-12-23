import Foundation
import Testing
import RPMKit
@testable import RPMUpload

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("uploads-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func song(_ title: String, album: String? = nil, plays: Int = 0, seconds: Double = 200,
                  disc: Int = 0, track: Int = 0, id: UInt64) -> QueuedTrack {
    let facts = LibraryFacts(title: title, artist: "Björk", albumArtist: nil, album: album, genre: nil, composer: nil,
                             trackNumber: track, trackCount: 0, discNumber: disc, discCount: 0, year: 0,
                             explicit: false, duration: seconds, plays: plays, lastPlayedAt: 0, fileExtension: ".m4a", estimatedBytes: 1000)
    return QueuedTrack(origin: .library(persistentID: id), name: "\(title).m4a", facts: facts)
}

private func picked(_ name: String) -> QueuedTrack {
    QueuedTrack(origin: .file(FileBookmark(data: Data(name.utf8), child: nil)), name: name, facts: nil)
}

@Test func keepsTheQueueAcrossLaunches() throws {
    let where_ = try folder()
    var queue = UploadQueue(account: "acc-1")
    var first = song("Jóga", album: "Homogenic", plays: 3, id: UInt64.max - 5)
    first.rpmId = "0f8fad5b-d9cb-469f-a165-70867728950e"
    first.state = .done(DoneTrack(rpmId: "0f8fad5b-d9cb-469f-a165-70867728950e", sha256: "abc", known: false,
                                  copy: StoredCopy(rpmId: "0f8fad5b-d9cb-469f-a165-70867728950e",
                                                   release: "tags:björk|homogenic", track: 3, disc: 1),
                                  song: SongKey(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 305),
                                  playsSent: false))
    queue.tracks = [first, picked("a.flac"), song("Hunter", id: 7)]
    queue.tracks[2].state = .failed(reason: "Cloud_FailUnreadable", permanent: true)
    queue.playlists = [QueuedPlaylist(sourceId: "p1", name: "Mix", folder: ["Old"], members: [first.id, first.id],
                                      playlistId: nil, entries: [])]
    queue.overMobileData = true
    queue.neededBytes = 12_000_000

    UploadStore(folder: where_, account: "acc-1").save(queue)
    #expect(UploadStore(folder: where_, account: "acc-1").load() == queue)
    #expect(FileManager.default.fileExists(atPath: where_.appendingPathComponent("uploads/acc-1.json").path))
}

@Test func anEmptyQueueBeforeAnyUploadIsNotWritten() throws {
    let where_ = try folder()
    UploadStore(folder: where_, account: "acc-1").save(UploadQueue(account: "acc-1"))
    #expect(!UploadStore.exists(account: "acc-1", in: where_))
}

@Test func movesAnUnreadableFileAside() throws {
    let where_ = try folder()
    let uploads = where_.appendingPathComponent("uploads")
    try FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: uploads.appendingPathComponent("acc-1.json"))

    let store = UploadStore(folder: where_, account: "acc-1")
    #expect(store.load() == UploadQueue(account: "acc-1"))
    #expect(FileManager.default.fileExists(atPath: uploads.appendingPathComponent("acc-1.json.unreadable").path))
}

@Test func refusesAQueueOfAnotherAccount() throws {
    let where_ = try folder()
    var other = UploadQueue(account: "acc-2")
    other.tracks = [song("Jóga", id: 1)]
    UploadStore(folder: where_, account: "acc-2").save(other)
    let uploads = where_.appendingPathComponent("uploads")
    try FileManager.default.copyItem(at: uploads.appendingPathComponent("acc-2.json"),
                                     to: uploads.appendingPathComponent("acc-1.json"))

    #expect(UploadStore(folder: where_, account: "acc-1").load() == UploadQueue(account: "acc-1"))
    #expect(FileManager.default.fileExists(atPath: uploads.appendingPathComponent("acc-1.json.unreadable").path))
}

@Test func aFileThatCannotBeReadIsNotWrittenOver() throws {
    let where_ = try folder()
    let uploads = where_.appendingPathComponent("uploads")
    // A folder where the file should be: it is there, and it cannot be read as a file.
    try FileManager.default.createDirectory(at: uploads.appendingPathComponent("acc-1.json"), withIntermediateDirectories: true)
    let store = UploadStore(folder: where_, account: "acc-1")
    _ = store.load()
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1)]
    store.save(queue)
    var isFolder: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: uploads.appendingPathComponent("acc-1.json").path, isDirectory: &isFolder))
    #expect(isFolder.boolValue)
}

@Test func aQueueANewerAppWroteIsLeftAlone() throws {
    let where_ = try folder()
    let uploads = where_.appendingPathComponent("uploads")
    try FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
    let file = uploads.appendingPathComponent("acc-1.json")
    let newer = Data(#"{"version":2,"account":"acc-1","shelves":[]}"#.utf8)
    try newer.write(to: file)

    let store = UploadStore(folder: where_, account: "acc-1")
    #expect(store.load() == UploadQueue(account: "acc-1"))
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1)]
    store.save(queue)

    #expect(try Data(contentsOf: file) == newer)
    #expect(!FileManager.default.fileExists(atPath: file.appendingPathExtension("unreadable").path))
}

@Test func aQueueWithoutTheLaterFieldsIsRead() throws {
    let where_ = try folder()
    let uploads = where_.appendingPathComponent("uploads")
    try FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
    try Data(#"{"account":"acc-1","tracks":[]}"#.utf8).write(to: uploads.appendingPathComponent("acc-1.json"))

    let queue = UploadStore(folder: where_, account: "acc-1").load()

    #expect(queue == UploadQueue(account: "acc-1"))
    #expect(!FileManager.default.fileExists(atPath: uploads.appendingPathComponent("acc-1.json.unreadable").path))
}

/// A queue saved by a build that kept the library's date added for each song is still read. The
/// field is no longer in `LibraryFacts`, and the decoder skips it.
@Test func aQueueWithTheLibraryDateAddedIsRead() throws {
    let where_ = try folder()
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1)]
    UploadStore(folder: where_, account: "acc-1").save(queue)

    let file = where_.appendingPathComponent("uploads/acc-1.json")
    var written = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    var tracks = try #require(written["tracks"] as? [[String: Any]])
    var facts = try #require(tracks[0]["facts"] as? [String: Any])
    facts["addedAt"] = 1_262_304_000
    tracks[0]["facts"] = facts
    written["tracks"] = tracks
    try JSONSerialization.data(withJSONObject: written).write(to: file)

    #expect(UploadStore(folder: where_, account: "acc-1").load() == queue)
}

@Test func theQueueIsWrittenWithItsVersion() throws {
    let where_ = try folder()
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1)]
    UploadStore(folder: where_, account: "acc-1").save(queue)

    let file = where_.appendingPathComponent("uploads/acc-1.json")
    let written = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    #expect(written["version"] as? Int == UploadQueue.version)
}

private func twoSongs() -> UploadQueue {
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1), song("Hunter", id: 2)]
    return queue
}

private func doneTrack(_ rpmId: String) -> TrackState {
    .done(DoneTrack(rpmId: rpmId, sha256: String(repeating: "a", count: 64), known: false,
                    copy: StoredCopy(rpmId: rpmId, release: nil, track: 0, disc: 0), song: nil, playsSent: false))
}

@Test func aTrackChangeIsKeptWithoutWritingTheWholeQueue() throws {
    let where_ = try folder()
    let store = UploadStore(folder: where_, account: "acc-1")
    var queue = twoSongs()
    store.save(queue)
    let file = where_.appendingPathComponent("uploads/acc-1.json")
    let written = try Data(contentsOf: file)

    queue.tracks[0].rpmId = "r1"
    store.save(queue, changed: queue.tracks[0])
    queue.tracks[0].state = doneTrack("r1")
    store.save(queue, changed: queue.tracks[0])

    #expect(try Data(contentsOf: file) == written)
    #expect(UploadStore(folder: where_, account: "acc-1").load() == queue)
}

@Test func aChangeCutShortIsLeftOutAndTheNextOneIsKept() throws {
    let where_ = try folder()
    let store = UploadStore(folder: where_, account: "acc-1")
    var queue = twoSongs()
    store.save(queue)
    queue.tracks[0].rpmId = "r1"
    store.save(queue, changed: queue.tracks[0])
    // The app ended while the next change was being written.
    let changes = where_.appendingPathComponent("uploads/acc-1.changes")
    let handle = try FileHandle(forWritingTo: changes)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(("\n" + #"{"id":"library:2","ori"#).utf8))
    try handle.close()

    var next = UploadStore(folder: where_, account: "acc-1").load()
    #expect(next == queue)

    let again = UploadStore(folder: where_, account: "acc-1")
    next = again.load()
    next.tracks[1].rpmId = "r2"
    again.save(next, changed: next.tracks[1])
    #expect(UploadStore(folder: where_, account: "acc-1").load() == next)
}

@Test func changesOfAnEarlierQueueFileAreNotApplied() throws {
    let where_ = try folder()
    let store = UploadStore(folder: where_, account: "acc-1")
    var queue = twoSongs()
    store.save(queue)
    queue.tracks[0].state = doneTrack("r1")
    store.save(queue, changed: queue.tracks[0])
    let changes = where_.appendingPathComponent("uploads/acc-1.changes")
    let earlier = try Data(contentsOf: changes)

    // Try again: the whole queue is written. The app ends before the change file is removed.
    queue.tracks[0].state = .waiting
    store.save(queue)
    try earlier.write(to: changes)

    #expect(UploadStore(folder: where_, account: "acc-1").load() == queue)
}

@Test func theWholeQueueIsWrittenAgainAfterTheChangeLimit() throws {
    let where_ = try folder()
    let store = UploadStore(folder: where_, account: "acc-1", changeLimit: 2)
    var queue = twoSongs()
    store.save(queue)
    for (index, id) in ["r1", "r2", "r3"].enumerated() {
        queue.tracks[index % 2].rpmId = id
        store.save(queue, changed: queue.tracks[index % 2])
    }

    let changes = where_.appendingPathComponent("uploads/acc-1.changes")
    #expect(!FileManager.default.fileExists(atPath: changes.path))
    #expect(UploadStore(folder: where_, account: "acc-1").load() == queue)
}

@Test func existsOnlyWhenAQueueWasMade() throws {
    let where_ = try folder()
    #expect(!UploadStore.exists(account: "acc-1", in: where_))
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [song("Jóga", id: 1)]
    let store = UploadStore(folder: where_, account: "acc-1")
    store.save(queue)
    #expect(UploadStore.exists(account: "acc-1", in: where_))
    #expect(!UploadStore.exists(account: "acc-2", in: where_))

    // Cleared, the queue stays as a file, and the account still has an upload from this phone.
    queue.tracks = []
    store.save(queue)
    #expect(UploadStore.exists(account: "acc-1", in: where_))
}

@Test func idsNameWhereATrackComesFrom() {
    #expect(song("Jóga", id: 42).id == "library:42")
    let file = picked("a.flac")
    #expect(file.id.hasPrefix("file:"))
    #expect(file.id == picked("a.flac").id)
    #expect(file.id != picked("b.flac").id)
    let child = QueuedTrack(origin: .file(FileBookmark(data: Data("a.flac".utf8), child: "x/y.mp3")), name: "y.mp3", facts: nil)
    #expect(child.id != file.id)
}

@Test func putsTheMostPlayedSongFirstThenAlbumsByPlays() {
    let tracks = [
        song("A1", album: "A", plays: 1, track: 1, id: 1),
        song("B1", album: "B", plays: 5, track: 1, id: 2),
        song("A2", album: "A", plays: 9, track: 2, id: 3),
        song("B2", album: "B", plays: 4, track: 2, id: 4),
        song("C1", album: "C", plays: 12, track: 1, id: 5),
        song("Loose", plays: 2, id: 6),
    ]
    // C1 has the most plays. Then B (9) and A (10 with A2's 9): A first, then B, then the loose song.
    #expect(UploadOrder.arrange(tracks).map { $0.facts!.title! } == ["C1", "A1", "A2", "B1", "B2", "Loose"])
}

@Test func tiedPlaysKeepTheEarlierTrack() {
    let tracks = [song("X", album: "X", plays: 3, id: 1), song("Y", album: "Y", plays: 3, id: 2)]
    #expect(UploadOrder.arrange(tracks).map { $0.facts!.title! } == ["X", "Y"])
}

@Test func skipsAShortSongForTheFirstPlace() {
    let tracks = [song("Short", album: "S", plays: 100, seconds: 89, id: 1),
                  song("Long", album: "L", plays: 50, seconds: 200, id: 2)]
    #expect(UploadOrder.arrange(tracks).first?.facts?.title == "Long")
    let blank = [song("  ", album: "S", plays: 100, id: 1), song("Long", album: "L", plays: 50, id: 2)]
    #expect(UploadOrder.arrange(blank).first?.facts?.title == "Long")
}

@Test func ordersAnAlbumByDiscAndTrack() {
    let tracks = [
        song("Two-1", album: "A", disc: 2, track: 1, id: 1),
        song("NoNumber", album: "A", id: 2),
        song("One-2", album: "A", disc: 1, track: 2, id: 3),
        song("One-1", album: "A", disc: 1, track: 1, id: 4),
        song("One-0", album: "A", disc: 1, track: 0, id: 5),
    ]
    #expect(UploadOrder.arrange(tracks).map { $0.facts!.title! } == ["One-1", "One-2", "One-0", "Two-1", "NoNumber"])
}

@Test func keepsPickedFilesInTheirOrder() {
    let tracks = [picked("c.flac"), picked("a.flac"), picked("b.flac")]
    #expect(UploadOrder.arrange(tracks).map(\.name) == ["c.flac", "a.flac", "b.flac"])
}

@Test func aLibraryTracksIdGivesItsSongBack() {
    let id = QueuedTrack.id(for: .library(persistentID: 1_234_567_890_123))
    #expect(QueuedTrack.libraryPersistentID(of: id) == 1_234_567_890_123)
}

@Test func aFilesIdGivesNoSong() {
    let id = QueuedTrack.id(for: .file(FileBookmark(data: Data([1]), child: nil)))
    #expect(QueuedTrack.libraryPersistentID(of: id) == nil)
    #expect(QueuedTrack.libraryPersistentID(of: "library:x") == nil)
}
