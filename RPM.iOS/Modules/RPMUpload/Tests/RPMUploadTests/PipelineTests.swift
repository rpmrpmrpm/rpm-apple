import Foundation
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

// The lanes of a run: the next track is read and copied while the current one sends, and what follows
// a track's `complete` (cover, renditions, loudness, report) runs while the next track sends.

private func state(_ rig: Rig, _ id: String) -> TrackState? {
    rig.stored().tracks.first { $0.id == id }?.state
}

private func done(_ state: TrackState?) -> DoneTrack? {
    if case .done(let track) = state { return track }
    return nil
}

/// A song with audio of its own on ABBA's Arrival, so no two songs are the same track.
private func piece(_ rig: Rig, _ id: UInt64) -> QueuedTrack {
    let queued = libraryTrack(id, title: "Song \(id)", track: Int(id))
    rig.reader.set(queued.id) { $0.tags = onArrival(Int(id), title: "Song \(id)") }
    rig.media.copies.change { $0[queued.name] = (Data([UInt8(id)]), String(repeating: String(id % 10), count: 64)) }
    return queued
}

private func isBlob(_ address: URL) -> Bool { address.lastPathComponent == "blob" }

/// Holds every 128 kbit/s rendition until `open` is true.
private func holdRenditions(_ rig: Rig, until open: Locked<Bool>) {
    rig.media.onRendition.value = { kilobits in
        guard kilobits == 128 else { return }
        while !open.value { try? await Task.sleep(for: .milliseconds(2)) }
    }
}

private func workFiles(_ rig: Rig) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: rig.work.path)) ?? []
}

// ── what follows complete ──

@Test func theNextTrackIsSentWhileTheLastTracksRenditionIsMade() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1), piece(rig, 2)])
    let open = Locked(false)
    holdRenditions(rig, until: open)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    _ = try await value { rig.cloud.completes.value.count == 2 ? true : nil }
    #expect(!rig.log.all.contains("renditionStored 128"))
    #expect(await engine.snapshot().phase != .finished)

    open.value = true
    await engine.settled()
    #expect(rig.log.all.filter { $0 == "renditionStored 128" }.count == 2)
    #expect(rig.log.all.filter { $0 == "sendLoudness" }.count == 2)
    #expect(await engine.snapshot().phase == .finished)
    #expect(workFiles(rig).isEmpty)
}

@Test func atMostTwoTailsWaitSoFewWorkFilesAreKept() async throws {
    let rig = Rig()
    rig.queue((1...5).map { piece(rig, $0) })
    let open = Locked(false)
    holdRenditions(rig, until: open)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    // The first tail is held at its rendition, the second waits behind it, and the third track's
    // tail waits for room: the fourth track does not start.
    _ = try await value { rig.cloud.completes.value.count == 3 ? true : nil }
    try await Task.sleep(for: .milliseconds(50))
    #expect(rig.cloud.inits.value.count == 3)

    open.value = true
    await engine.settled()
    #expect(rig.stored().tracks.allSatisfy { done($0.state) != nil })
    #expect(rig.log.all.filter { $0 == "renditionStored 128" }.count == 5)
}

@Test func theFingerprintReportDoesNotHoldUpTheTracks() async throws {
    let rig = Rig()
    rig.queue((1...10).map { piece(rig, $0) })
    rig.media.print.value = Fingerprint(text: "x", raw: Array(repeating: 1, count: 420), seconds: 200)
    let open = Locked(false)
    rig.cloud.on.change { $0.reportFingerprints = {
        while !open.value { try await Task.sleep(for: .milliseconds(2)) }
    } }
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    _ = try await value { rig.cloud.completes.value.count == 10 ? true : nil }
    #expect(rig.cloud.reports.value.isEmpty)

    open.value = true
    await engine.settled()
    #expect(rig.cloud.reports.value.map(\.count) == [8, 2])
}

/// The background time is held while a track is in progress, and while the work that follows the
/// `complete` of a track runs.
@Test func theSnapshotSaysFinishingWhileATailRuns() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1)])
    let open = Locked(false)
    holdRenditions(rig, until: open)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    let held = try await until(engine) { $0.finishing && $0.current == nil }
    #expect(ProgressUnits.holdsBackgroundTime(held))

    open.value = true
    await engine.settled()
    let after = await engine.snapshot()
    #expect(!after.finishing)
    #expect(!ProgressUnits.holdsBackgroundTime(after))
}

@Test func theRunShowsTheNetworkWaitOfItsLastTail() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1)])
    let open = Locked(false)
    holdRenditions(rig, until: open)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    // With no plays and no playlists, nothing after the track waits at a checkpoint but the run's
    // wait for its tails.
    _ = try await until(engine) { $0.finishing && $0.current == nil }
    rig.network.set(.away)
    open.value = true
    _ = try await until(engine) { $0.phase == .waiting(.network) && $0.finishing }
    #expect(!rig.log.all.contains("renditionStored 128"))

    rig.network.set(.freely)
    await engine.settled()
    #expect(rig.log.all.contains("renditionStored 128"))
    #expect(await engine.snapshot().phase == .finished)
    #expect(workFiles(rig).isEmpty)
}

@Test func aTrackThatWaitsForRoomShowsTheNetworkWaitOfTheTails() async throws {
    let rig = Rig()
    rig.queue((1...4).map { piece(rig, $0) })
    let open = Locked(false)
    holdRenditions(rig, until: open)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    // The third track's tail waits for room behind two tails.
    _ = try await value { rig.cloud.completes.value.count == 3 ? true : nil }
    rig.network.set(.away)
    open.value = true
    _ = try await until(engine) { $0.phase == .waiting(.network) }
    #expect(rig.cloud.inits.value.count == 3)

    rig.network.set(.freely)
    await engine.settled()
    #expect(rig.cloud.completes.value.count == 4)
    #expect(rig.log.all.filter { $0 == "renditionStored 128" }.count == 4)
    #expect(await engine.snapshot().phase == .finished)
}

@Test func aPauseCancelsTheTailsPutAndTheTracksPutAndSpendsNoTry() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1), piece(rig, 2)])
    let engine = rig.engine()
    let renditionSending = Locked(false)
    let blobSending = Locked(false)
    let paused = Locked(false)
    rig.transfers.handler.value = { address in
        guard !paused.value else { return }
        if address.absoluteString.hasSuffix("/rendition/128") {
            renditionSending.value = true
            try await Task.sleep(for: .seconds(30))
        } else if isBlob(address), rig.cloud.completes.value.count == 1 {
            blobSending.value = true
            try await Task.sleep(for: .seconds(30))
        }
    }
    await engine.setPermit(true)
    await engine.start()

    _ = try await value { renditionSending.value && blobSending.value ? true : nil }
    paused.value = true
    await engine.pause()
    await engine.settled()

    #expect(await engine.snapshot().phase == .paused(.person))
    #expect(done(state(rig, "library:1")) != nil)
    #expect(state(rig, "library:2") == .waiting)
    #expect(!rig.sleeps.value.contains(UploadEngine.pausesBeforeTry[0]))
    #expect(workFiles(rig).isEmpty)

    await engine.resume()
    await engine.settled()
    #expect(done(state(rig, "library:2")) != nil)
}

// ── the next track, read and copied ahead ──

@Test func theNextTrackIsPreparedWhileTheCurrentOneSends() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1), piece(rig, 2)])
    let open = Locked(false)
    let firstBlob = Locked(true)
    rig.transfers.handler.value = { address in
        guard isBlob(address), firstBlob.change({ let first = $0; $0 = false; return first }) else { return }
        while !open.value { try await Task.sleep(for: .milliseconds(2)) }
    }
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    _ = try await value { rig.reader.prepares.value.contains("library:2") ? true : nil }
    #expect(rig.cloud.completes.value.isEmpty)

    open.value = true
    await engine.settled()
    #expect(rig.stored().tracks.allSatisfy { done($0.state) != nil })
    #expect(rig.reader.prepares.value == ["library:1", "library:2"])
}

@Test func noTrackIsPreparedAheadWithoutThePermit() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1), piece(rig, 2)])
    let engine = rig.engine()
    // The app leaves the screen while the first track is read: it finishes, and nothing new starts.
    rig.reader.onPrepare.value = { id in
        if id == "library:1" { await engine.setPermit(false) }
    }
    await engine.setPermit(true)
    await engine.start()

    try await until(engine) { $0.phase == .waiting(.foreground) }
    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.reader.prepares.value == ["library:1"])

    await engine.setPermit(true)
    await engine.settled()
    #expect(done(state(rig, "library:2")) != nil)
}

@Test func aStopThrowsAwayTheTrackPreparedAheadAndItsWorkFiles() async throws {
    let rig = Rig()
    rig.queue([piece(rig, 1), piece(rig, 2)])
    let engine = rig.engine()
    rig.transfers.handler.value = { address in
        guard isBlob(address), rig.cloud.completes.value.isEmpty else { return }
        _ = try await value { rig.reader.prepares.value.contains("library:2") ? true : nil }
        await engine.stop()
        try Task.checkCancellation()
    }

    await rig.run(engine)

    #expect(rig.stored().tracks.isEmpty)
    #expect(workFiles(rig).isEmpty)
}

@Test func aTrackPreparedAheadThatFailsFailsWithItsOwnReason() async throws {
    let rig = Rig()
    let (one, two) = (piece(rig, 1), piece(rig, 2))
    rig.reader.set(two.id) { $0.failure = MediaError(code: -1, message: "Invalid data found when processing input") }
    rig.queue([one, two])

    await rig.run()

    #expect(done(state(rig, one.id)) != nil)
    guard case .failed(_, let permanent) = state(rig, two.id) else {
        Issue.record("The second track did not fail")
        return
    }
    #expect(permanent)
    #expect(workFiles(rig).isEmpty)
}
