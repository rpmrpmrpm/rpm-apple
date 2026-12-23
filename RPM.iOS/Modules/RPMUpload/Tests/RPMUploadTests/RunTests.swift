import Foundation
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

// The run around the tracks: the listing, storage full, pause and stop, the network and the permit,
// sign-out, play counts, fingerprint reports, playlists and the snapshots the screens read.

private func state(_ rig: Rig, _ id: String) -> TrackState? {
    rig.stored().tracks.first { $0.id == id }?.state
}

private func done(_ state: TrackState?) -> DoneTrack? {
    if case .done(let track) = state { return track }
    return nil
}

/// A song with audio of its own, on the record named, so no two songs are the same track.
private func song(_ rig: Rig, _ id: UInt64, album: String = "Arrival", track: Int? = nil, plays: Int = 0,
                  lastPlayedAt: Int64 = 0) -> QueuedTrack {
    let number = track ?? Int(id)
    var queued = libraryTrack(id, title: "Song \(id)", album: album, track: number, plays: plays)
    queued.facts?.lastPlayedAt = lastPlayedAt
    rig.reader.set(queued.id) { $0.tags = onArrival(number, album: album, title: "Song \(id)") }
    rig.media.copies.change { $0[queued.name] = (Data([UInt8(id)]), String(repeating: String(id % 10), count: 64)) }
    return queued
}

/// A song this queue finished earlier under the given rpm id.
private func finished(_ rig: Rig, _ id: UInt64, rpmId: String) -> QueuedTrack {
    var queued = song(rig, id)
    queued.rpmId = rpmId
    queued.state = .done(DoneTrack(rpmId: rpmId, sha256: String(repeating: "f", count: 64), known: false,
                                   copy: StoredCopy(rpmId: rpmId, release: "abba|arrival", track: Int(id), disc: 0),
                                   song: nil, playsSent: true))
    return queued
}

private func isBlob(_ address: URL) -> Bool { address.lastPathComponent == "blob" }

// ── the listing and the quota ──

@Test func waitsAndAsksAgainWhenTheListingCannotBeRead() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let asks = Locked(0)
    let phases = Locked<[UploadSnapshot.Phase]>([])
    rig.cloud.on.change {
        $0.ownTracks = {
            let ask = asks.change { $0 += 1; return $0 }
            if ask > 1 {
                let phase = await engine.snapshot().phase
                phases.change { $0.append(phase) }
            }
            if ask <= 2 { throw RPMError.status(503) }
            return []
        }
    }

    await rig.run(engine)

    #expect(Array(rig.log.all.prefix(3)) == ["ownTracks", "ownTracks", "ownTracks"])
    #expect(phases.value == [.waiting(.listing), .waiting(.listing)])
    #expect(rig.sleeps.value == [.seconds(5), .seconds(10)])
    #expect(done(state(rig, "library:1")) != nil)
}

@Test func stopsTheRunWhenStorageIsFullAndLeavesTheRestWaiting() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    rig.cloud.on.change { $0.quota = { .used(100, of: 100) } }

    let engine = await rig.run()

    #expect(await engine.snapshot().phase == .storageFull)
    #expect(rig.stored().tracks.allSatisfy { $0.state == .waiting })
    #expect(rig.stored().neededBytes == 1)
    #expect(rig.cloud.inits.value.isEmpty)
}

@Test func continuesByItselfWhenAQuotaAnswerHasRoom() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    rig.cloud.on.change { $0.quota = { .used(100, of: 100) } }
    let engine = await rig.run()

    await engine.quotaChanged(.used(100, of: 100))
    await engine.settled()
    #expect(await engine.snapshot().phase == .storageFull)

    rig.cloud.on.change { $0.quota = { .room } }
    await engine.quotaChanged(.room)
    await engine.settled()

    #expect(rig.stored().tracks.allSatisfy { done($0.state) != nil })
    #expect(rig.stored().neededBytes == nil)
    #expect(await engine.snapshot().phase == .finished)
}

@Test func aRunSoonAfterTheLastDoesNotReadTheListingAgain() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = await rig.run()
    rig.clock.advance(10 * 60)

    await engine.add([song(rig, 2)], playlists: [])
    await engine.settled()

    #expect(rig.log.all.filter { $0 == "ownTracks" }.count == 1)
    #expect(done(state(rig, "library:2")) != nil)
}

@Test func aRunLongAfterTheLastReadsTheListingAgain() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = await rig.run()
    rig.clock.advance(31 * 60)

    await engine.add([song(rig, 2)], playlists: [])
    await engine.settled()

    #expect(rig.log.all.filter { $0 == "ownTracks" }.count == 2)
}

@Test func aQuotaReadThatFailsKeepsTheQuotaTheUploadKnew() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    await engine.quotaChanged(.used(5, of: 100))
    rig.cloud.on.change { $0.quota = { throw RPMError.status(503) } }
    // The run reads the quota before its first track. The track starts after that read.
    let shownDuringTrack = Locked<CloudQuota?>(nil)
    rig.cloud.on.change { $0.beginUpload = { _ in
        shownDuringTrack.value = await engine.snapshot().quota
        return .upload()
    } }

    await rig.run(engine)

    #expect(shownDuringTrack.value == .used(5, of: 100))
}

// ── pause, stop and sign-out ──

@Test func pauseCancelsTheBlobPutAndKeepsTheTrackWaiting() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let paused = Locked(false)
    rig.transfers.handler.value = { address in
        guard isBlob(address), !paused.value else { return }
        paused.value = true
        await engine.pause()
        try Task.checkCancellation()
    }

    await rig.run(engine)

    #expect(await engine.snapshot().phase == .paused(.person))
    #expect(state(rig, "library:1") == .waiting)
    #expect(rig.cloud.completes.value.isEmpty)
    #expect(rig.stored().pausedByPerson)

    await engine.resume()
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.cloud.inits.value.count == 2)
    #expect(rig.log.all.filter { $0 == "PUT https://s/blob sum" }.count == 1)
    #expect(!rig.stored().pausedByPerson)
}

@Test func aPauseShowsAtOnceWhileTheStepInProgressFinishes() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let release = Locked(false)
    rig.cloud.on.change { $0.beginUpload = { _ in
        while !release.value { try await Task.sleep(for: .milliseconds(2)) }
        return .upload()
    } }
    await engine.setPermit(true)
    await engine.start()
    _ = try await value { rig.cloud.inits.value.isEmpty ? nil : true }

    await engine.pause()
    #expect(await engine.snapshot().phase == .paused(.person))

    release.value = true
    await engine.settled()
    #expect(await engine.snapshot().phase == .paused(.person))
    #expect(state(rig, "library:1") == .waiting)
}

@Test func aCompleteThatAnsweredIsKeptWhenPauseArrivesDuringIt() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    let engine = rig.engine()
    rig.cloud.on.change {
        $0.completeUpload = { _ in
            await engine.pause()
            return .room
        }
    }

    await rig.run(engine)

    #expect(done(state(rig, "library:1")) != nil)
    #expect(state(rig, "library:2") == .waiting)
    #expect(rig.cloud.inits.value.count == 1)
    #expect(await engine.snapshot().phase == .paused(.person))
}

@Test func aResumeWhileThePausedRunEndsStartsItAgain() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1, plays: 4), song(rig, 2)])
    let engine = rig.engine()
    let paused = Locked(false)
    rig.transfers.handler.value = { address in
        guard isBlob(address), rig.cloud.completes.value.count == 1, !paused.value else { return }
        paused.value = true
        await engine.pause()
        try Task.checkCancellation()
    }
    // The paused run sends the play counts on its way out; the person resumes during that call.
    rig.cloud.on.change { $0.sendPlays = { await engine.resume() } }

    await rig.run(engine)

    #expect(rig.stored().tracks.allSatisfy { done($0.state) != nil })
    #expect(await engine.snapshot().phase == .finished)
}

@Test func aSystemPauseResumesByItselfInTheForeground() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let paused = Locked(false)
    rig.transfers.handler.value = { address in
        guard isBlob(address), !paused.value else { return }
        paused.value = true
        await engine.systemPause()
        try Task.checkCancellation()
    }

    await rig.run(engine)
    #expect(await engine.snapshot().phase == .paused(.system))
    #expect(!rig.stored().pausedByPerson)

    await engine.setPermit(false)
    await engine.setPermit(true)
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
}

@Test func stopDropsWhatHasNotStartedAndKeepsWhatIsInTheCloud() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2), song(rig, 3)])
    let engine = rig.engine()
    let blobs = Locked(0)
    rig.transfers.handler.value = { address in
        guard isBlob(address), blobs.change({ $0 += 1; return $0 }) == 2 else { return }
        await engine.stop()
        try Task.checkCancellation()
    }

    await rig.run(engine)

    #expect(rig.stored().tracks.map(\.id) == ["library:1"])
    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.cloud.completes.value.count == 1)
    #expect(rig.log.all.filter { $0 == "PUT https://s/blob sum" }.count == 1)
    #expect(await engine.snapshot().phase == .finished)
}

@Test func endWaitsForTheRunAndNothingIsSentAfterIt() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    let engine = rig.engine()
    let ending = Locked<Task<Void, Never>?>(nil)
    rig.transfers.handler.value = { address in
        guard isBlob(address), ending.value == nil else { return }
        ending.value = Task { await engine.end() }
        try await Task.sleep(for: .seconds(30))
    }
    await engine.setPermit(true)
    await engine.start()

    await (try await value { ending.value }).value
    let sent = rig.log.all.count
    await engine.start()
    await engine.resume()
    await engine.tryAgain()
    await engine.add([song(rig, 3)], playlists: [])
    try await Task.sleep(for: .milliseconds(50))

    #expect(rig.log.all.count == sent)
    #expect(!rig.log.all.contains("PUT https://s/blob sum"))
    #expect(rig.cloud.completes.value.isEmpty)
    #expect(rig.stored().tracks.map(\.id) == ["library:1", "library:2"])
    #expect(rig.stored().tracks.allSatisfy { $0.state == .waiting })
}

@Test func endDoesNotWaitForACallInFlight() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let ending = Locked<Task<Void, Never>?>(nil)
    rig.cloud.on.change { handlers in
        handlers.completeUpload = { _ in
            if ending.value == nil { ending.value = Task { await engine.end() } }
            try await Task.sleep(for: .seconds(30))
            return .room
        }
    }
    await engine.setPermit(true)
    await engine.start()

    let end = try await value { ending.value }
    let clock = ContinuousClock()
    let started = clock.now
    await end.value

    #expect(clock.now - started < .seconds(5))
    #expect(state(rig, "library:1") == .waiting)
    #expect(rig.stored().tracks.first?.rpmId != nil)
}

@Test func aTrackStoppedBetweenInitAndCompleteKeepsItsIdOnTheNextRun() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let first = rig.engine()
    let ending = Locked<Task<Void, Never>?>(nil)
    rig.cloud.on.change {
        $0.completeUpload = { _ in
            ending.value = Task { await first.end() }
            while !(await first.hasEnded) { await Task.yield() }
            throw URLError(.networkConnectionLost)
        }
    }
    await first.setPermit(true)
    await first.start()
    await (try await value { ending.value }).value

    let firstId = try #require(rig.cloud.inits.value.first?.rpmId)
    #expect(rig.stored().tracks[0].rpmId == firstId)
    #expect(state(rig, "library:1") == .waiting)

    rig.cloud.on.change {
        $0.completeUpload = { _ in .room }
        $0.beginUpload = { _ in .challenge(nonce: Data([1]), ranges: [ByteRange(offset: 0, length: 1)]) }
    }
    await rig.run()

    #expect(rig.cloud.inits.value.count == 2)
    #expect(rig.cloud.inits.value[1].rpmId == firstId)
    #expect(done(state(rig, "library:1"))?.rpmId == firstId)
}

// ── the network and the permit ──

private let mobileData = Reach(isOnline: true, costsData: true, isConstrained: false)

@Test func waitsForWiFiWhenMobileDataIsOff() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    rig.network.set(mobileData)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()

    try await until(engine) { $0.phase == .waiting(.wifi) }
    #expect(rig.cloud.inits.value.isEmpty)

    rig.network.set(.freely)
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.transfers.mobile.value.allSatisfy { !$0 })
}

/// iOS can leave out a network report while rpm is in the background, and a request that found the line
/// dead closes the gate for a while with no report when it opens again. A wait for the network looks
/// again every `UploadEngine.networkRecheck`, so it does not depend on a report.
@Test func aWaitForWiFiLooksAgainWithoutAReport() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    rig.network.set(mobileData)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()
    try await until(engine) { $0.phase == .waiting(.wifi) }

    rig.network.quietly(.freely)

    try await until(engine) { $0.phase == .finished }
    #expect(done(state(rig, "library:1")) != nil)
}

@Test func aWaitForAConnectionLooksAgainWithoutAReport() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    rig.network.set(.away)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()
    try await until(engine) { $0.phase == .waiting(.network) }

    rig.network.quietly(.freely)

    try await until(engine) { $0.phase == .finished }
    #expect(done(state(rig, "library:1")) != nil)
}

@Test func goesOnMobileDataWhenTheSwitchIsOn() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    rig.network.set(mobileData)
    let engine = rig.engine()
    await engine.setPermit(true)
    await engine.start()
    try await until(engine) { $0.phase == .waiting(.wifi) }

    await engine.setOverMobileData(true)
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(!rig.transfers.mobile.value.isEmpty)
    #expect(rig.transfers.mobile.value.allSatisfy { $0 })
    #expect(rig.stored().overMobileData)
}

private struct LastSendsFailure: Error {}

/// One track that is uploaded with plays to send, and one that fails. The first send of plays fails, so
/// they are sent again at the end of the run, where `atTheEnd` runs inside that last send.
private func runEndingWith(_ rig: Rig, atTheEnd: @escaping @Sendable (UploadEngine) async -> Void) async -> UploadEngine {
    var one = libraryTrack(1, title: "One", track: 1, plays: 3)
    one.facts?.lastPlayedAt = 0
    let two = libraryTrack(2, title: "Two", track: 2)
    rig.queue([one, two])
    rig.reader.set(one.id) { $0.tags = onArrival(1, title: "One") }
    rig.reader.set(two.id) { $0.tags = onArrival(2, title: "Two"); $0.failure = LastSendsFailure() }
    let engine = rig.engine()
    let sends = Locked(0)
    rig.cloud.on.change { handlers in
        handlers.sendPlays = {
            let n = sends.change { $0 += 1; return $0 }
            if n == 1 { throw LastSendsFailure() }
            if n == 2 { await atTheEnd(engine) }
        }
    }
    await rig.run(engine)
    #expect(sends.value == 2)
    return engine
}

@Test func aStopDuringTheRunsLastSendsDoesNotLeaveTheQueueStuck() async throws {
    let rig = Rig()
    let engine = await runEndingWith(rig) { await $0.stop() }
    #expect(await engine.snapshot().phase != .uploading)

    rig.reader.set(libraryTrack(2, title: "Two", track: 2).id) { $0.failure = nil }
    await engine.tryAgain()
    await engine.settled()

    #expect(done(state(rig, "library:2")) != nil)
}

@Test func aPauseDuringTheRunsLastSendsShowsPaused() async throws {
    let rig = Rig()
    let engine = await runEndingWith(rig) { await $0.pause() }
    #expect(await engine.snapshot().phase == .paused(.person))
}

@Test func theSnapshotShowsTheRunAsSoonAsItStarts() async throws {
    // A continued processing task that begins right after Upload follows the snapshots and ends at a
    // settled one. The snapshot after add must not still show the last run's end.
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = await rig.run()
    #expect(await engine.snapshot().phase == .finished)

    let gate = Locked(true)
    rig.transfers.handler.value = { _ in
        while gate.value { try await Task.sleep(for: .milliseconds(2)) }
    }
    await engine.add([song(rig, 2)], playlists: [])
    #expect(!ProgressUnits.settled(await engine.snapshot().phase))

    gate.value = false
    await engine.settled()
    #expect(await engine.snapshot().phase == .finished)
}

@Test func turningMobileDataOffStopsTheFileSendingOverIt() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    rig.network.set(mobileData)
    let engine = rig.engine()
    await engine.setOverMobileData(true)
    let switchedOff = Locked(false)
    rig.transfers.handler.value = { address in
        guard isBlob(address), !switchedOff.value else { return }
        switchedOff.value = true
        await engine.setOverMobileData(false)
        try Task.checkCancellation()
    }
    await engine.setPermit(true)
    await engine.start()

    try await until(engine) { $0.phase == .waiting(.wifi) }
    // The PUT that was sending over mobile data did not finish.
    let blobPuts = { rig.log.all.filter { $0.hasPrefix("PUT https://s/blob") }.count }
    #expect(blobPuts() == 0)
    #expect(state(rig, "library:1") == .waiting)
    #expect(rig.cloud.completes.value.isEmpty)

    rig.network.set(.freely)
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(blobPuts() == 1)
}

@Test func aLostLineCancelsTheFileThatIsSending() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let first = Locked(true)
    let cancelled = Locked(false)
    rig.transfers.handler.value = { address in
        guard isBlob(address), first.value else { return }
        first.value = false
        rig.network.set(.away)
        // A background session keeps the request waiting for the line instead of failing it.
        do {
            try await Task.sleep(for: .seconds(10))
        } catch {
            cancelled.value = true
            throw error
        }
    }
    await engine.setPermit(true)
    await engine.start()

    try await until(engine) { $0.phase == .waiting(.network) }
    #expect(cancelled.value)
    #expect(state(rig, "library:1") == .waiting)

    rig.network.set(.freely)
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
}

@Test func waitsBeforeEachNewTry() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let refusals = Locked(0)
    rig.cloud.on.change { $0.beginUpload = { _ in
        let refused = refusals.change { $0 += 1; return $0 <= 2 }
        if refused { throw RPMError.refused(status: 400, reason: nil) }
        return .upload()
    } }

    await rig.run()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.sleeps.value == [.seconds(5), .seconds(15)])
}

@Test func waitsForTheServiceWhenItDoesNotAnswerInsteadOfFailingTheTrack() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let inits = Locked(0)
    rig.cloud.on.change { $0.beginUpload = { _ in
        let down = inits.change { $0 += 1; return $0 <= 3 }
        if down { throw RPMError.status(503) }
        return .upload()
    } }
    // The first ask is the run's own, before the tracks. The next two find the service still down.
    let asks = Locked(0)
    let phases = Locked<[UploadSnapshot.Phase]>([])
    rig.cloud.on.change { $0.quota = {
        let ask = asks.change { $0 += 1; return $0 }
        if ask == 2 || ask == 3 { throw RPMError.status(503) }
        return .room
    } }
    let shown = Task {
        for await snapshot in engine.snapshots where snapshot.phase == .waiting(.service) {
            phases.change { $0.append(snapshot.phase) }
            return
        }
    }

    await rig.run(engine)
    shown.cancel()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.sleeps.value == [.seconds(5), .seconds(15), .seconds(5), .seconds(10)])
    #expect(phases.value.contains(.waiting(.service)))
}

@Test func failsATrackTheServiceRefusesWhileItAnswersOtherCalls() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    rig.cloud.on.change { $0.beginUpload = { request in
        if request.title == "Song 1" { throw RPMError.status(500) }
        return .upload()
    } }

    await rig.run()

    #expect(state(rig, "library:1") == .failed(reason: "Cloud_FailUnknown", permanent: false))
    #expect(done(state(rig, "library:2")) != nil)
    #expect(rig.sleeps.value == [.seconds(5), .seconds(15)])
}

@Test func theseFailuresAreTheServicesNotTheTracks() {
    #expect(UploadEngine.isService(RPMError.status(503)))
    #expect(UploadEngine.isService(RPMError.unauthorized))
    #expect(UploadEngine.isService(RPMError.refused(status: 429, reason: nil)))
    #expect(UploadEngine.isService(TransferError.refused(status: 503)))
    #expect(UploadEngine.isService(TransferError.interrupted("The request timed out.")))
    #expect(UploadEngine.isService(URLError(.timedOut)))
    #expect(UploadEngine.isService(CancellationError()))
    #expect(!UploadEngine.isService(RPMError.refused(status: 400, reason: nil)))
    #expect(!UploadEngine.isService(TransferError.refused(status: 403)))
    #expect(!UploadEngine.isService(IncompleteAnswer(description: "x")))
}

@Test func aCancellationTheEngineDidNotAskForSpendsATry() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let sends = Locked(0)
    // The system ends the upload task: the transfer ends as cancelled, although nobody paused.
    rig.transfers.handler.value = { address in
        guard isBlob(address) else { return }
        sends.change { $0 += 1 }
        throw CancellationError()
    }
    await engine.setPermit(true)
    await engine.start()

    let failing = try? await until(engine) { !$0.failed.isEmpty }
    await engine.end()

    #expect(failing?.failed.first?.reason == "Cloud_FailUnknown")
    #expect(sends.value == UploadEngine.tries)
}

@Test func doesNotSpendATryWhileOffline() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1)])
    let engine = rig.engine()
    let drops = Locked(0)
    rig.transfers.handler.value = { address in
        guard isBlob(address), drops.value < 3 else { return }
        drops.change { $0 += 1 }
        rig.network.set(.away)
        throw TransferError.interrupted("The network connection was lost.")
    }
    await engine.setPermit(true)
    await engine.start()

    for drop in 1...3 {
        try await until(engine) { $0.phase == .waiting(.network) && drops.value == drop }
        rig.network.set(.freely)
    }
    await engine.settled()

    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.reader.prepares.value.count == 4)
}

@Test func finishesTheCurrentTrackWithoutAPermitButStartsNoOther() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    let engine = rig.engine()
    rig.cloud.on.change {
        $0.beginUpload = { _ in
            await engine.setPermit(false)
            return .upload()
        }
    }
    await engine.setPermit(true)
    await engine.start()

    // The current track finishes with what follows its `complete`.
    try await until(engine) { $0.phase == .waiting(.foreground) && !$0.finishing }
    #expect(done(state(rig, "library:1")) != nil)
    #expect(rig.log.all.contains("renditionStored 128"))
    #expect(state(rig, "library:2") == .waiting)
    #expect(rig.cloud.inits.value.count == 1)

    await engine.setPermit(true)
    await engine.settled()
    #expect(done(state(rig, "library:2")) != nil)
}

// ── what goes along with the tracks ──

@Test func sendsPlaysAsTotalsUnderTheMusicAppDeviceAfterEachAlbum() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1, plays: 5), song(rig, 2, plays: 2), song(rig, 3, album: "Voulez-Vous", track: 1, plays: 7)])

    await rig.run()

    let sent = rig.cloud.plays.value
    #expect(sent.map(\.deviceId) == ["import:music-app:library", "import:music-app:library"])
    #expect(sent.first?.rows == [TrackPlaysEntry(rpmId: "new-id-1", plays: 5, lastPlayedAt: 0),
                                 TrackPlaysEntry(rpmId: "new-id-2", plays: 2, lastPlayedAt: 0)])
    #expect(sent.last?.rows == [TrackPlaysEntry(rpmId: "new-id-3", plays: 7, lastPlayedAt: 0)])
    let log = rig.log.all
    let thirdInit = log.indices.filter { log[$0] == "beginUpload" }[2]
    #expect(try #require(log.firstIndex(of: "sendPlays 2")) < thirdInit)
    #expect(rig.stored().tracks.allSatisfy { done($0.state)?.playsSent == true })
}

@Test func leavesOutALastPlayedDateInTheFuture() async throws {
    let rig = Rig()
    let now = Int64(rig.clock.date.value.timeIntervalSince1970)
    rig.queue([song(rig, 1, plays: 3, lastPlayedAt: now + 3600), song(rig, 2, lastPlayedAt: now - 60)])

    await rig.run()

    #expect(rig.cloud.plays.value.flatMap(\.rows) == [TrackPlaysEntry(rpmId: "new-id-1", plays: 3, lastPlayedAt: 0),
                                                      TrackPlaysEntry(rpmId: "new-id-2", plays: 0, lastPlayedAt: now - 60)])
}

@Test func sendsTheReportsEightToARequestAndTheRestWhenTheRunEnds() async throws {
    let rig = Rig()
    rig.queue((1...10).map { song(rig, UInt64($0)) })
    rig.media.print.value = Fingerprint(text: "x", raw: Array(repeating: 1, count: 420), seconds: 200)

    await rig.run()

    #expect(rig.cloud.reports.value.map(\.count) == [8, 2])
}

@Test func createsEachPlaylistAfterItsTracksWithTheTracksThatMadeIt() async throws {
    let rig = Rig()
    let (one, two, three) = (song(rig, 1), song(rig, 2), song(rig, 3))
    rig.reader.set(two.id) { $0.failure = MediaError(code: -1, message: "Invalid data found when processing input") }
    rig.queue([one, two, three], playlists: [
        QueuedPlaylist(sourceId: "p1", name: "Road", folder: [], members: [one.id, two.id, one.id], playlistId: nil,
                       entries: []),
        QueuedPlaylist(sourceId: "p2", name: "Kitchen", folder: ["Home"], members: [three.id], playlistId: nil,
                       entries: []),
        QueuedPlaylist(sourceId: "p3", name: "Party", folder: [], members: [three.id, one.id], playlistId: nil,
                       entries: []),
    ])
    rig.cloud.on.change {
        $0.ownPlaylists = { [
            CloudPlaylist(playlistId: "twin", name: "kitchen (this phone)", trackIds: ["new-id-2"], folder: ["Home"],
                          updatedAt: 3),
            CloudPlaylist(playlistId: "mine", name: "Party", trackIds: ["x"], folder: [], updatedAt: 4),
        ] }
    }

    await rig.run()

    let puts = rig.cloud.playlistsPut.value
    #expect(puts.map(\.playlist.name) == ["Road", "Party (this phone)"])
    #expect(puts.map(\.playlist.trackIds) == [["new-id-1", "new-id-1"], ["new-id-2", "new-id-1"]])
    #expect(puts.map(\.ifUnchangedSince) == [0, 0])
    let playlists = rig.stored().playlists
    #expect(playlists.map(\.playlistId) == [puts[0].playlist.playlistId, "twin", puts[1].playlist.playlistId])
    #expect(playlists.map(\.entries) == [["new-id-1", "new-id-1"], ["new-id-2"], ["new-id-2", "new-id-1"]])
    let log = rig.log.all
    #expect(try #require(log.lastIndex(of: "completeUpload")) < (try #require(log.firstIndex(of: "putPlaylist Road"))))
}

@Test func makesAPlaylistOnlyOnceOneOfItsTracksIsInTheCloud() async throws {
    struct Odd: Error {}
    let rig = Rig()
    let one = song(rig, 1)
    rig.reader.set(one.id) { $0.failure = Odd() }
    rig.queue([one], playlists: [
        QueuedPlaylist(sourceId: "p1", name: "Road", folder: [], members: [one.id], playlistId: nil, entries: []),
        QueuedPlaylist(sourceId: "p2", name: "Empty", folder: [], members: [], playlistId: nil, entries: []),
    ])
    let engine = await rig.run()

    #expect(rig.cloud.playlistsPut.value.map(\.playlist.name) == ["Empty"])
    #expect(rig.stored().playlists.first?.playlistId == nil)

    rig.reader.set(one.id) { $0.failure = nil }
    await engine.tryAgain()
    await engine.settled()

    #expect(rig.cloud.playlistsPut.value.map(\.playlist.name) == ["Empty", "Road"])
    let uploaded = try #require(done(state(rig, one.id))?.rpmId)
    #expect(rig.cloud.playlistsPut.value.last?.playlist.trackIds == [uploaded])
}

@Test func fillsInAPlaylistItMadeWhileNobodyChangedIt() async throws {
    let rig = Rig()
    let (first, second) = (finished(rig, 1, rpmId: "r1"), song(rig, 2))
    rig.queue([first, second], playlists: [
        QueuedPlaylist(sourceId: "p1", name: "Road", folder: [], members: [second.id, first.id], playlistId: "pl-1",
                       entries: ["r1"]),
    ])
    rig.cloud.on.change {
        $0.ownPlaylists = { [CloudPlaylist(playlistId: "pl-1", name: "Road trip", trackIds: ["r1"], folder: ["Cars"],
                                           updatedAt: 5)] }
    }

    await rig.run()

    let puts = rig.cloud.playlistsPut.value
    #expect(puts.count == 1)
    #expect(puts.first?.playlist.trackIds == ["new-id-1", "r1"])
    #expect(puts.first?.playlist.name == "Road trip")
    #expect(puts.first?.playlist.folderChain == ["Cars"])
    #expect(puts.first?.ifUnchangedSince == 5)
    #expect(rig.stored().playlists.first?.entries == ["new-id-1", "r1"])
}

@Test func appendsToAPlaylistThePersonChanged() async throws {
    let rig = Rig()
    let (first, second) = (finished(rig, 1, rpmId: "r1"), song(rig, 2))
    rig.queue([first, second], playlists: [
        QueuedPlaylist(sourceId: "p1", name: "Road", folder: [], members: [second.id, first.id], playlistId: "pl-1",
                       entries: ["r1"]),
    ])
    rig.cloud.on.change {
        $0.ownPlaylists = { [CloudPlaylist(playlistId: "pl-1", name: "Road", trackIds: ["r1", "x"], updatedAt: 5)] }
    }

    await rig.run()

    #expect(rig.cloud.playlistsPut.value.map(\.playlist.trackIds) == [["r1", "x", "new-id-1"]])
    #expect(rig.stored().playlists.first?.entries == ["r1", "new-id-1"])
}

@Test func writesAPlaylistAgainOverAChangeMadeMeanwhile() async throws {
    let rig = Rig()
    let (first, second) = (finished(rig, 1, rpmId: "r1"), song(rig, 2))
    rig.queue([first, second], playlists: [
        QueuedPlaylist(sourceId: "p1", name: "Road", folder: [], members: [second.id, first.id], playlistId: "pl-1",
                       entries: ["r1"]),
    ])
    let writes = Locked(0)
    rig.cloud.on.change {
        $0.ownPlaylists = { [CloudPlaylist(playlistId: "pl-1", name: "Road", trackIds: ["r1"], updatedAt: 5)] }
        $0.putPlaylist = { _, _ in
            guard writes.change({ $0 += 1; return $0 }) > 1 else {
                throw PlaylistConflict(stored: CloudPlaylist(playlistId: "pl-1", name: "Road", trackIds: ["r1", "y"],
                                                             updatedAt: 9), name: "Road")
            }
            return 10
        }
    }

    await rig.run()

    let puts = rig.cloud.playlistsPut.value
    #expect(puts.map(\.playlist.trackIds) == [["new-id-1", "r1"], ["r1", "y", "new-id-1"]])
    #expect(puts.map(\.ifUnchangedSince) == [5, 9])
    #expect(rig.stored().playlists.first?.entries == ["r1", "new-id-1"])
}

// ── the person's controls and the snapshots ──

@Test func tryAgainRequeuesOnlyFailuresThatMayPass() async throws {
    let rig = Rig()
    var mayPass = song(rig, 1)
    mayPass.state = .failed(reason: "Cloud_FailUnknown", permanent: false)
    var never = song(rig, 2)
    never.state = .failed(reason: "Cloud_FailUnreadable", permanent: true)
    rig.queue([mayPass, never])

    let engine = await rig.run()
    #expect(rig.cloud.inits.value.isEmpty)
    #expect(await engine.snapshot().phase == .finished)

    await engine.tryAgain()
    await engine.settled()

    #expect(done(state(rig, mayPass.id)) != nil)
    #expect(state(rig, never.id) == .failed(reason: "Cloud_FailUnreadable", permanent: true))
}

@Test func addArrangesTheTracksAndStartsTheRun() async throws {
    let rig = Rig()
    let engine = rig.engine()
    await engine.setPermit(true)
    let (quiet, loved) = (song(rig, 1), song(rig, 2, plays: 9))

    await engine.add([quiet, loved, quiet], playlists: [])
    await engine.settled()

    #expect(rig.stored().tracks.map(\.id) == [loved.id, quiet.id])
    #expect(rig.stored().tracks.allSatisfy { done($0.state) != nil })
}

@Test func aScreenThatAppearsLaterReadsTheCurrentSnapshot() async throws {
    let rig = Rig()
    rig.queue([song(rig, 1), song(rig, 2)])
    let engine = await rig.run()

    let now = await engine.snapshot()
    #expect(now.phase == .finished)
    #expect(now.total == 2)
    #expect(now.uploaded == 2)
    #expect(now.known == 0)
    #expect(now.failed.isEmpty)
    #expect(now.current == nil)
    #expect(now.sentBytes == 2)
    #expect(now.bytesLeft == 0)
    #expect(now.quota == .room)

    var later = engine.snapshots.makeAsyncIterator()
    #expect(await later.next() == now)
}
