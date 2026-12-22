import Foundation
import Testing
import RPMKit
import RPMLibrary
@testable import RPMUpload

// The line under an album on the wall while its tracks are being uploaded: "1 of 3 tracks".

private func track(_ id: UInt64, album: String = "Arrival", state: TrackState = .waiting) -> QueuedTrack {
    var queued = libraryTrack(id, title: "Song \(id)", album: album, track: Int(id))
    queued.state = state
    return queued
}

private func done(_ rpmId: String) -> TrackState {
    .done(DoneTrack(rpmId: rpmId, sha256: String(repeating: "a", count: 64), known: false,
                    copy: StoredCopy(rpmId: rpmId, release: "abba|arrival", track: 1, disc: 0), song: nil,
                    playsSent: false))
}

private func wall(_ rpmIds: [String], album: String = "Arrival") -> CloudAlbum {
    CloudAlbum(key: "abba|\(album.lowercased())", album: album, artist: "ABBA",
               tracks: rpmIds.map { stored($0, album: album) })
}

@Test func anAlbumShowsItsCountWhileTracksWait() {
    let albums = UploadAlbums(pick: [track(1, state: done("a")), track(2), track(3)])

    #expect(albums.progress(of: wall(["a"]))?.done == 1)
    #expect(albums.progress(of: wall(["a"]))?.total == 3)
}

@Test func aFinishedAlbumShowsNothing() {
    let albums = UploadAlbums(pick: [track(1, state: done("a")), track(2, state: done("b"))])

    #expect(albums.progress(of: wall(["a", "b"])) == nil)
}

@Test func anAlbumWithNoDoneTrackIsNotOnTheWall() {
    let albums = UploadAlbums(pick: [track(1, state: done("a")), track(2), track(9, album: "Voulez-Vous")])

    #expect(albums.progress(of: wall(["x"], album: "Voulez-Vous")) == nil)
}

@Test func aFailedTrackCountsInTheTotalButNotAsDone() {
    let albums = UploadAlbums(pick: [track(1, state: done("a")), track(2),
                                     track(3, state: .failed(reason: "Cloud_FailUnreadable", permanent: true))])

    #expect(albums.progress(of: wall(["a"]))?.done == 1)
    #expect(albums.progress(of: wall(["a"]))?.total == 3)
}

@Test func pickedFilesHaveNoAlbumLine() {
    var picked = QueuedTrack(origin: .file(FileBookmark(data: Data("f".utf8), child: nil)), name: "f.mp3", facts: nil)
    picked.state = done("f")
    let albums = UploadAlbums(pick: [picked, QueuedTrack(origin: .file(FileBookmark(data: Data("g".utf8), child: nil)),
                                                         name: "g.mp3", facts: nil)])

    #expect(albums.progress(of: wall(["f"])) == nil)
}

@Test func theEngineGivesTheNewestPicksAlbums() async throws {
    let rig = Rig()
    var first = track(1, state: done("a"))
    first.rpmId = "a"
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [track(5, album: "Voulez-Vous", state: done("v")), first, track(2)]
    queue.pickStart = 1
    rig.store.save(queue)

    let albums = await rig.engine().albums()

    #expect(albums.progress(of: wall(["a"]))?.total == 2)
    #expect(albums.progress(of: wall(["v"], album: "Voulez-Vous")) == nil)
}
