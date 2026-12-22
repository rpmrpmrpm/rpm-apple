import Foundation
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

// A pick is what one press of Upload adds. The screens count the newest pick, not every track the queue
// has held, and nothing is removed from the queue for it, so a playlist still finds its tracks.

/// A song with audio of its own, so no two songs are the same track.
private func song(_ rig: Rig, _ id: UInt64) -> QueuedTrack {
    let queued = libraryTrack(id, title: "Song \(id)", track: Int(id))
    rig.reader.set(queued.id) { $0.tags = onArrival(Int(id), title: "Song \(id)") }
    rig.media.copies.change { $0[queued.name] = (Data([UInt8(id)]), String(repeating: String(id % 10), count: 64)) }
    return queued
}

/// A file the media module cannot read: a permanent failure.
private func unreadable(_ rig: Rig, _ id: UInt64) -> QueuedTrack {
    let queued = song(rig, id)
    rig.reader.set(queued.id) {
        $0.failure = MediaError(code: -1_094_995_529, message: "Invalid data found when processing input")
    }
    return queued
}

private func file(_ name: String) -> QueuedTrack {
    QueuedTrack(origin: .file(FileBookmark(data: Data(name.utf8), child: nil)), name: name, facts: nil)
}

private func pick(_ engine: UploadEngine, _ tracks: [QueuedTrack], playlists: [QueuedPlaylist] = []) async {
    await engine.add(tracks, playlists: playlists)
    await engine.settled()
}

private func foreground(_ rig: Rig) async -> UploadEngine {
    let engine = rig.engine()
    await engine.setPermit(true)
    return engine
}

@Test func aNewPickCountsOnlyItsOwnTracks() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1), song(rig, 2), song(rig, 3)])
    #expect(await engine.snapshot().total == 3)

    await pick(engine, [song(rig, 4), song(rig, 5)])

    let now = await engine.snapshot()
    #expect(now.phase == .finished)
    #expect(now.total == 2)
    #expect(now.uploaded == 2)
    #expect(now.known == 0)
    #expect(rig.stored().tracks.count == 5)
}

@Test func tracksAddedWhileARunGoesJoinItsPick() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2), song(rig, 3)])
    let engine = rig.engine()
    // Without the permit the run waits before its first track, so these tracks are still waiting.
    await engine.start()

    await engine.add([song(rig, 4), song(rig, 5)], playlists: [])
    #expect(await engine.snapshot().total == 5)

    await engine.setPermit(true)
    await engine.settled()
    let now = await engine.snapshot()
    #expect(now.total == 5)
    #expect(now.uploaded == 5)
}

@Test func aTrackOfAnEarlierPickIsQueuedAgain() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1), song(rig, 2)])
    let rpmId = try #require(rig.stored().tracks.first { $0.id == "library:1" }?.rpmId)
    rig.cloud.on.change { handlers in
        handlers.ownTracks = { [stored(rpmId, sha256: String(repeating: "1", count: 64), title: "Song 1")] }
    }

    await pick(engine, [song(rig, 1)])

    let tracks = rig.stored().tracks
    #expect(tracks.map(\.id) == ["library:2", "library:1"])
    guard case .done(let again)? = tracks.last?.state else { Issue.record("not done"); return }
    #expect(again.rpmId == rpmId)
    #expect(again.known)
    let now = await engine.snapshot()
    #expect(now.total == 1)
    #expect(now.known == 1)
    #expect(rig.cloud.inits.value.count == 2)
}

@Test func aTrackOfThisPickIsNotAddedTwice() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    await engine.start()

    await engine.add([song(rig, 1), song(rig, 2)], playlists: [])

    #expect(rig.stored().tracks.map(\.id) == ["library:1", "library:2"])
    #expect(await engine.snapshot().total == 2)
    await engine.end()
}

@Test func endPickClearsTheCountsAndKeepsTheTracks() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    let (one, two) = (song(rig, 1), song(rig, 2))
    let mix = QueuedPlaylist(sourceId: "p", name: "Mix", folder: [], members: [one.id, two.id], playlistId: nil,
                             entries: [])
    await pick(engine, [one, two], playlists: [mix])
    let puts = rig.cloud.playlistsPut.value.count
    #expect(puts == 1)

    await engine.endPick()

    let now = await engine.snapshot()
    #expect(now.total == 0)
    #expect(now.uploaded == 0)
    #expect(now.phase == .finished)
    #expect(rig.stored().tracks.count == 2)
    #expect(rig.stored().playlists.first?.playlistId != nil)

    // The playlist still finds its tracks: a later pick does not write it again.
    await pick(engine, [song(rig, 3)])
    #expect(rig.cloud.playlistsPut.value.count == puts)
}

@Test func endPickDoesNothingWhileTracksWait() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    let engine = rig.engine()
    await engine.start()

    await engine.endPick()

    #expect(await engine.snapshot().total == 2)
    #expect(rig.stored().pickStart == 0)
    await engine.end()
}

@Test func aFinishedPickIsShownAgainAfterARelaunch() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1)])
    await engine.endPick()
    await pick(engine, [song(rig, 2), unreadable(rig, 3)])
    let before = await engine.snapshot()
    #expect(before.total == 2)
    #expect(before.failed.count == 1)

    let again = await rig.engine().snapshot()

    #expect(again.phase == .finished)
    #expect(again.total == before.total)
    #expect(again.uploaded == before.uploaded)
    #expect(again.failed == before.failed)
}

@Test func tryAgainTakesOnlyThisPicksFailures() async throws {
    let rig = Rig()
    var old = song(rig, 1)
    old.state = .failed(reason: "Cloud_FailUnknown", permanent: false)
    var new = song(rig, 2)
    new.state = .failed(reason: "Cloud_FailUnknown", permanent: false)
    var queue = UploadQueue(account: "acc-1")
    queue.tracks = [old, new]
    queue.pickStart = 1
    rig.store.save(queue)
    let engine = await rig.run()

    await engine.tryAgain()
    await engine.settled()

    #expect(rig.stored().tracks[0].state == .failed(reason: "Cloud_FailUnknown", permanent: false))
    if case .done = rig.stored().tracks[1].state {} else { Issue.record("the new failure was not tried again") }
}

@Test func chooseDropsWaitingTracksThatAreNotPicked() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2), song(rig, 3)])
    let engine = rig.engine()
    await engine.start()

    await engine.choose([song(rig, 2), song(rig, 4)], playlists: [])

    #expect(rig.stored().tracks.map(\.id) == ["library:2", "library:4"])
    #expect(await engine.snapshot().total == 2)
    await engine.end()
}

@Test func chooseClearsTheRoomItWaitedFor() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    rig.cloud.on.change { $0.quota = { .used(100, of: 100) } }
    let engine = await rig.run()
    #expect(rig.stored().neededBytes != nil)

    await engine.choose([song(rig, 2)], playlists: [])
    await engine.settled()

    // The room it waited for was the dropped track's, so the run started again, and met the full store again.
    #expect(await engine.snapshot().phase == .storageFull)
    #expect(rig.stored().tracks.map(\.id) == ["library:2"])
    #expect(rig.log.all.filter { $0 == "quota" }.count == 2)
}

@Test func theSnapshotNamesTheSource() async throws {
    for (tracks, source) in [([libraryTrack(1)], UploadSnapshot.Source.library),
                             ([file("a.mp3")], .files),
                             ([libraryTrack(1), file("a.mp3")], .both)] {
        let rig = Rig()
        rig.queue(tracks)
        #expect(await rig.engine().snapshot().source == source)
    }
    #expect(await Rig().engine().snapshot().source == UploadSnapshot.Source.none)
}

@Test func theSnapshotCarriesTheMobileDataSwitch() async throws {
    let rig = Rig()
    let engine = rig.engine()
    #expect(await engine.snapshot().overMobileData == false)

    await engine.setOverMobileData(true)

    #expect(await engine.snapshot().overMobileData)
}

@Test func doneRowsAreNewestFirst() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1)])
    await engine.endPick()
    await pick(engine, [song(rig, 2), song(rig, 3)])

    let rows = await engine.doneRows()

    #expect(rows.map(\.trackId) == ["library:3", "library:2"])
    #expect(rows.first == UploadSnapshot.Done(trackId: "library:3", title: "Song 3", artist: "ABBA", known: false))
}

/// "Choose what to upload" starts with the waiting tracks ticked, and keeps the picked files, which the
/// picker does not list.
@Test func theWaitingTracksAreListedInTheirOrder() async throws {
    let rig = Rig()
    let tracks = [song(rig, 1), song(rig, 2), file("a.mp3")]
    rig.queue(tracks)
    let engine = rig.engine()

    #expect(await engine.waitingTracks().map(\.id) == tracks.map(\.id))
}

@Test func aTrackThatIsDoneIsNotWaiting() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1)])

    #expect(await engine.waitingTracks().isEmpty)
}

/// The sheet lists what is still to upload, in the order it is sent, and keeps only the first rows of a
/// large pick.
@Test func theWaitingRowsAreThePicksWaitingTracksInOrder() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2), song(rig, 3)])
    let engine = rig.engine()

    let waiting = await engine.waitingRows(limit: 2)

    #expect(waiting.rows.map(\.trackId) == ["library:1", "library:2"])
    #expect(waiting.count == 3)
    #expect(waiting.rows.first == UploadWaiting.Row(trackId: "library:1", title: "Song 1", artist: "ABBA", bytes: 3))
}

@Test func aPickThatIsThroughHasNoWaitingRows() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1), song(rig, 2)])

    #expect(await engine.waitingRows(limit: 50) == UploadWaiting(rows: [], count: 0))
}

/// The track in progress has a row of its own, so the waiting rows leave it out.
@Test func theTrackInProgressIsNotAmongTheWaitingRows() {
    let a = UploadWaiting.Row(trackId: "a", title: "A", artist: nil, bytes: 1)
    let b = UploadWaiting.Row(trackId: "b", title: "B", artist: nil, bytes: 1)
    let waiting = UploadWaiting(rows: [a, b], count: 5)

    #expect(waiting.without("a") == UploadWaiting(rows: [b], count: 4))
    #expect(waiting.without(nil) == waiting)
}

/// A new run (after Pause and Resume, or at a new launch) counts its sent audio from 0. The sheet's sizes
/// count the audio of the whole pick, so they do not go back to 0 while the track count goes on.
@Test func theSentAudioOfThePickOutlastsTheRun() async throws {
    let rig = Rig()
    let engine = await foreground(rig)
    await pick(engine, [song(rig, 1), song(rig, 2)])

    let next = await rig.engine().snapshot()

    #expect(next.sentBytes == 0)
    #expect(next.pickSentBytes == 6)
}
