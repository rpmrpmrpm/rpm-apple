import CryptoKit
import Foundation
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

// One track through the engine, with the web importer's cases ("the upload sequence") and the phone's own.

private func state(_ rig: Rig, _ index: Int = 0) -> TrackState { rig.stored().tracks[index].state }

private func done(_ state: TrackState) -> DoneTrack? {
    if case .done(let track) = state { return track }
    return nil
}

/// The calls after the run's start (the listing and the quota).
private func steps(_ rig: Rig) -> [String] {
    rig.log.all.filter { $0 != "ownTracks" && $0 != "quota" }
}

private func arrival(_ rig: Rig, _ id: UInt64 = 1, track: Int = 1) -> QueuedTrack {
    let song = libraryTrack(id, track: track)
    rig.reader.set(song.id) { $0.tags = onArrival(track) }
    return song
}

@Test func runsTheStepsInTheDesktopOrderAndCountsTheTrackAtComplete() async throws {
    let rig = Rig()
    let song = arrival(rig)
    rig.reader.set(song.id) { $0.cover = Picture(data: Data([1, 2]), mime: "image/png") }
    rig.queue([song])
    let doneAtArt = Locked<Bool?>(nil)
    rig.cloud.on.change {
        $0.artSlot = { _ in
            doneAtArt.value = done(state(rig)) != nil
            return URL(string: "https://s/art")!
        }
    }

    await rig.run()

    #expect(steps(rig) == [
        "beginUpload", "PUT https://s/sidecar", "PUT https://s/blob sum", "completeUpload",
        "artSlot", "PUT https://s/art",
        "renditionSlot -1", "PUT https://s/rendition/-1", "renditionStored -1",
        "renditionSlot 128", "PUT https://s/rendition/128", "renditionStored 128",
        "sendLoudness",
    ])
    #expect(doneAtArt.value == true)
    #expect(done(state(rig))?.known == false)
    #expect(done(state(rig))?.rpmId == "new-id-1")
    #expect(rig.reader.closes.value == 1)
}

@Test func theSidecarAndTheCompleteDescribeTheTrack() async throws {
    let rig = Rig()
    let song = arrival(rig, track: 3)
    rig.reader.set(song.id) { $0.cover = Picture(data: Data([1, 2]), mime: "image/png") }
    rig.queue([song])

    await rig.run()

    let begun = try #require(rig.cloud.inits.value.first)
    #expect(begun.sha256 == String(repeating: "a", count: 64))
    #expect(begun.canonicalSize == 3)
    #expect(begun.originalSize == 8)
    #expect(begun.extension == ".m4a")
    #expect(begun.relativePath == "ABBA/Arrival/03 - Song.m4a")
    let sidecar = try decoded(try #require(rig.transfers.sent.value[URL(string: "https://s/sidecar")!]))
    #expect(sidecar["RpmId"] as? String == "new-id-1")
    #expect(sidecar["Art"] as? String == "AQI=")
    let complete = try #require(rig.cloud.completes.value.first)
    #expect(complete.tags.trackNumber == 3)
    #expect(complete.relativePath == begun.relativePath)
    #expect(rig.transfers.sent.value[URL(string: "https://s/blob")!] == Data([1, 2, 3]))
}

@Test func aFileWithNoTitleTagIsListedUnderItsNameAndTheSidecarStaysAsTheFileIs() async throws {
    let rig = Rig()
    let song = libraryTrack(1, title: "09 - Winner")
    rig.reader.set(song.id) { $0.tags = TrackTags([.durationSeconds: .real(200)]) }
    rig.queue([song])

    await rig.run()

    #expect(rig.cloud.inits.value.first?.title == "09 - Winner")
    let complete = try #require(rig.cloud.completes.value.first)
    #expect(complete.title == "09 - Winner")
    #expect(complete.relativePath == "Unknown Artist/09 - Winner.m4a")
    let sidecar = try decoded(try #require(rig.transfers.sent.value[URL(string: "https://s/sidecar")!]))
    #expect(sidecar["Title"] == nil)
}

@Test func provesPossessionInsteadOfUploadingWhenTheStoreHasTheBytes() async throws {
    let rig = Rig()
    let song = arrival(rig)
    rig.queue([song])
    let nonce = Data([7, 7])
    rig.cloud.on.change { $0.beginUpload = { _ in .challenge(nonce: nonce, ranges: [ByteRange(offset: 1, length: 2)]) } }

    await rig.run()

    let expected = SHA256.hash(data: Data([7, 7, 2, 3])).map { String(format: "%02x", $0) }.joined()
    #expect(rig.cloud.proofs.value.map(\.answers) == [[expected]])
    #expect(!steps(rig).contains { $0.hasPrefix("PUT https://s/blob") })
    #expect(steps(rig).prefix(4) == ["beginUpload", "PUT https://s/sidecar", "prove", "completeUpload"])
    #expect(done(state(rig)) != nil)
}

@Test func doesNotStoreAudioTheAccountHoldsOnTheSameRecordAfterVerifying() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change { $0.ownTracks = { [stored("old-id")] } }

    await rig.run()

    #expect(steps(rig) == ["verify old-id"])
    #expect(done(state(rig))?.rpmId == "old-id")
    #expect(done(state(rig))?.known == true)
}

@Test func uploadsWhenTheListingIsStaleAndTheStoreNoLongerHasIt() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change {
        $0.ownTracks = { [stored("old-id")] }
        $0.verify = { _ in ["old-id": false] }
    }

    await rig.run()

    #expect(steps(rig).prefix(2) == ["verify old-id", "beginUpload"])
    #expect(done(state(rig))?.known == false)
}

@Test func uploadsTheSameAudioOnAnotherRecordAsATrackOfItsOwn() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change { $0.ownTracks = { [stored("best-of", album: "The Best of ABBA", track: 19)] } }

    await rig.run()

    #expect(!steps(rig).contains { $0.hasPrefix("verify") })
    #expect(rig.cloud.inits.value.first?.rpmId == "new-id-1")
    #expect(done(state(rig))?.known == false)
}

@Test func takesTheCopyOnThisRecordWhenTheAccountHoldsTheAudioOnTwo() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change {
        $0.ownTracks = { [stored("best-of", album: "The Best of ABBA", track: 19), stored("on-arrival")] }
    }

    await rig.run()

    #expect(steps(rig) == ["verify on-arrival"])
    #expect(done(state(rig))?.rpmId == "on-arrival")
}

@Test func anotherTrackNumberOnARecordOfTheSameNameIsAnotherTrack() async throws {
    let rig = Rig()
    rig.queue([arrival(rig, track: 1)])
    rig.cloud.on.change { $0.ownTracks = { [stored("old-id", track: 7, title: "Tiger")] } }

    await rig.run()

    #expect(!steps(rig).contains { $0.hasPrefix("verify") })
    #expect(done(state(rig))?.known == false)
}

@Test func countsTheSameSongWithinOneSecondAsAlreadyThere() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change {
        $0.ownTracks = { [stored("desktop", sha256: String(repeating: "d", count: 64), seconds: 200.6)] }
    }

    await rig.run()

    #expect(steps(rig) == ["verify desktop"])
    #expect(done(state(rig))?.rpmId == "desktop")
    #expect(done(state(rig))?.known == true)
}

@Test func findsTheSameAudioTwiceInOneQueue() async throws {
    let rig = Rig()
    rig.queue([arrival(rig, 1), arrival(rig, 2)])

    await rig.run()

    #expect(rig.cloud.inits.value.count == 1)
    #expect(steps(rig).filter { $0.hasPrefix("verify") } == ["verify new-id-1"])
    #expect(done(state(rig, 1))?.rpmId == "new-id-1")
    #expect(done(state(rig, 1))?.known == true)
}

@Test func aSecondTrackOfTheSameNameOnTheRecordIsUploaded() async throws {
    // "Interlude" at track 3 and at track 9 of one album, both 200 seconds, with other audio.
    let rig = Rig()
    let three = libraryTrack(1, title: "Interlude", track: 3)
    let nine = libraryTrack(2, title: "Interlude", track: 9)
    rig.queue([three, nine])
    for (track, number, byte) in [(three, 3, UInt8(1)), (nine, 9, UInt8(2))] {
        rig.reader.set(track.id) {
            $0.tags = onArrival(number, title: "Interlude")
            $0.audio = { folder in
                let file = folder.appendingPathComponent("\(number).m4a")
                try Data([byte]).write(to: file)
                return .file(file, extension: ".m4a")
            }
        }
    }
    rig.media.copies.value = ["3.m4a": (Data([1, 1]), String(repeating: "3", count: 64)),
                              "9.m4a": (Data([2, 2]), String(repeating: "9", count: 64))]

    await rig.run()

    #expect(rig.cloud.inits.value.count == 2)
    #expect(done(state(rig, 1))?.known == false)
    #expect(done(state(rig, 1))?.rpmId != done(state(rig, 0))?.rpmId)
}

@Test func keepsAnIdAlreadyInTheFile() async throws {
    let rig = Rig()
    let song = arrival(rig)
    rig.reader.set(song.id) { $0.tags[.rpmId] = .text("0F8FAD5B-D9CB-469F-A165-70867728950E") }
    rig.queue([song])

    await rig.run()

    #expect(rig.cloud.inits.value.first?.rpmId == "0f8fad5b-d9cb-469f-a165-70867728950e")
}

@Test func keepsTheIdChosenBeforeAnInterruptedInit() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    let savedAtInit = Locked<String?>(nil)
    rig.cloud.on.change {
        $0.beginUpload = { _ in
            savedAtInit.value = rig.stored().tracks[0].rpmId
            return .upload()
        }
    }

    await rig.run()

    #expect(savedAtInit.value == "new-id-1")
    #expect(rig.cloud.inits.value.first?.rpmId == "new-id-1")

    let again = Rig()
    var song = arrival(again)
    song.rpmId = "kept-id"
    again.queue([song])
    await again.run()
    #expect(again.cloud.inits.value.first?.rpmId == "kept-id")
}

/// Complete sends zero as the date added, so the server stores its own time and the record shows in
/// Recently added. A song added to the phone's Music library years ago is uploaded today.
@Test func completeLeavesTheDateAddedToTheServer() async throws {
    let rig = Rig()
    let song = libraryTrack(1, track: 1)
    rig.reader.set(song.id) { $0.tags = onArrival(1) }
    rig.queue([song])

    await rig.run()

    #expect(rig.cloud.completes.value.map(\.addedAt) == [0])
}

@Test func stopsWithStorageFullBeforeInitWhenTheTrackDoesNotFit() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change { $0.quota = { .used(99_999_999, of: 100_000_000) } }

    await rig.run()

    #expect(steps(rig).isEmpty)
    #expect(state(rig) == .waiting)
    #expect(rig.stored().neededBytes == 3)
}

@Test func aFullAccountStillFindsATrackItHolds() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change {
        $0.ownTracks = { [stored("there")] }
        $0.quota = { .used(100, of: 100) }
    }

    await rig.run()

    #expect(done(state(rig))?.rpmId == "there")
    #expect(done(state(rig))?.known == true)
    #expect(rig.stored().neededBytes == nil)
}

@Test func treatsAnUnlimitedAccountAsHavingRoom() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change { $0.quota = { .used(100, of: 50, unlimited: true) } }

    await rig.run()

    #expect(done(state(rig)) != nil)
}

@Test func turnsA402IntoStorageFull() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.cloud.on.change { $0.beginUpload = { _ in throw RPMError.refused(status: 402, reason: nil) } }

    await rig.run()

    #expect(rig.cloud.inits.value.count == 1)
    #expect(state(rig) == .waiting)
    #expect(rig.stored().neededBytes == 3)
}

@Test func failsAnUnreadableFileAtOnceWithoutRetrying() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    rig.media.failure.value = MediaError(code: -1_094_995_529, message: "Invalid data found when processing input")

    await rig.run()

    #expect(state(rig) == .failed(reason: "Cloud_FailUnreadable", permanent: true))
    #expect(rig.media.canonicalCalls.value == 1)
}

@Test func triesADroppedUploadAgain() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    let drops = Locked(1)
    rig.transfers.handler.value = { address in
        if address.lastPathComponent == "blob", drops.change({ $0 -= 1; return $0 >= 0 }) {
            throw TransferError.interrupted("The network connection was lost.")
        }
    }

    await rig.run()

    #expect(rig.cloud.inits.value.count == 2)
    #expect(done(state(rig)) != nil)
}

@Test func failsATrackWhoseSourceIsGoneAfterThreeTriesAndGoesOn() async throws {
    let rig = Rig()
    let gone = arrival(rig, 1)
    let next = arrival(rig, 2, track: 2)
    rig.reader.set(gone.id) { $0.failure = NSError(domain: "MPErrorDomain", code: 4) }
    rig.media.copies.change { $0["Song.m4a"] = (Data([1, 2, 3]), String(repeating: "a", count: 64)) }
    rig.queue([gone, next])

    await rig.run()

    #expect(state(rig, 0) == .failed(reason: "Cloud_FailUnknown", permanent: false))
    #expect(rig.reader.prepares.value.filter { $0 == gone.id }.count == 3)
    #expect(done(state(rig, 1)) != nil)
}

@Test func asksForANewAddressWhenTheOldOneHasExpired() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    let calls = Locked(0)
    rig.cloud.on.change {
        $0.beginUpload = { _ in
            let call = calls.change { $0 += 1; return $0 }
            if call == 1 { rig.clock.advance(900) }
            return .upload("\(call)")
        }
    }

    await rig.run()

    #expect(rig.cloud.inits.value.count == 2)
    #expect(steps(rig).filter { $0.hasPrefix("PUT https://s/sidecar") || $0.hasPrefix("PUT https://s/blob") }
            == ["PUT https://s/sidecar2", "PUT https://s/blob2 sum"])
}

@Test func asksForANewAddressWhenAWaitForWiFiOutlastedIt() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])
    let engine = rig.engine()
    let calls = Locked(0)
    rig.cloud.on.change {
        $0.beginUpload = { _ in .upload("\(calls.change { $0 += 1; return $0 })") }
    }
    // Wi-Fi is lost after the sidecar is sent, so the audio waits for it with the address in hand.
    rig.transfers.handler.value = { address in
        if address.absoluteString == "https://s/sidecar1" { rig.network.set(Reach(isOnline: true, costsData: true, isConstrained: false)) }
    }
    await engine.setPermit(true)
    await engine.start()
    try await until(engine) { $0.phase == .waiting(.wifi) }

    rig.clock.advance(900)
    rig.network.set(.freely)
    await engine.settled()

    #expect(rig.cloud.inits.value.count == 2)
    #expect(steps(rig).filter { $0.hasPrefix("PUT https://s/blob") } == ["PUT https://s/blob2 sum"])
    #expect(done(state(rig))?.known == false)
}

@Test func aCoverOfATypeTheServerDoesNotSignIsNotSent() async throws {
    let rig = Rig()
    let song = arrival(rig)
    rig.reader.set(song.id) { $0.cover = Picture(data: Data([1]), mime: "image/gif") }
    rig.queue([song])

    await rig.run()

    #expect(!rig.log.all.contains("artSlot"))
    #expect(done(state(rig)) != nil)
}

@Test func countsATrackAsUploadedEvenIfItsTailFails() async throws {
    let rig = Rig()
    let song = arrival(rig)
    rig.reader.set(song.id) { $0.cover = Picture(data: Data([1]), mime: "image/jpeg") }
    rig.queue([song])
    rig.cloud.on.change {
        $0.artSlot = { _ in throw RPMError.status(500) }
        $0.renditionStored = { _ in throw RPMError.status(500) }
    }

    await rig.run()

    #expect(done(state(rig)) != nil)
    #expect(rig.cloud.inits.value.count == 1)
}

@Test func sendsTheCoverOncePerAlbumAndNothingOverTwelveMiB() async throws {
    let rig = Rig()
    let first = arrival(rig, 1, track: 1)
    let second = arrival(rig, 2, track: 2)
    let big = libraryTrack(3, title: "Big", album: "Voulez-Vous")
    let cover = Picture(data: Data([1, 2]), mime: "image/png")
    rig.reader.set(first.id) { $0.cover = cover }
    rig.reader.set(second.id) { $0.cover = cover; $0.tags[.title] = .text("Second") }
    rig.reader.set(big.id) {
        $0.tags = onArrival(1, album: "Voulez-Vous", title: "Big")
        $0.cover = Picture(data: Data(count: 12 * 1024 * 1024 + 1), mime: "image/jpeg")
    }
    rig.media.copies.change {
        $0["Song.m4a"] = (Data([1, 2, 3]), String(repeating: "a", count: 64))
        $0["Big.m4a"] = (Data([7]), String(repeating: "c", count: 64))
    }
    // The second track has its own audio, so it is uploaded and reaches the cover step.
    rig.reader.set(second.id) { $0.audio = { folder in
        let file = folder.appendingPathComponent("Second.m4a")
        try Data([5]).write(to: file)
        return .file(file, extension: ".m4a")
    } }
    rig.media.copies.change { $0["Second.m4a"] = (Data([5]), String(repeating: "e", count: 64)) }
    rig.queue([first, second, big])

    await rig.run()

    #expect(rig.cloud.inits.value.count == 3)
    #expect(steps(rig).filter { $0 == "artSlot" }.count == 1)
}

@Test func aCoverThatWasNotSentIsSentWithTheNextTrackOfTheAlbum() async throws {
    let rig = Rig()
    let first = arrival(rig, 1, track: 1)
    let second = arrival(rig, 2, track: 2)
    let cover = Picture(data: Data([1, 2]), mime: "image/png")
    rig.reader.set(first.id) { $0.cover = cover }
    rig.reader.set(second.id) {
        $0.cover = cover
        $0.tags[.title] = .text("Second")
        $0.audio = { folder in
            let file = folder.appendingPathComponent("Second.m4a")
            try Data([5]).write(to: file)
            return .file(file, extension: ".m4a")
        }
    }
    rig.media.copies.change { $0["Second.m4a"] = (Data([5]), String(repeating: "e", count: 64)) }
    let coverPuts = Locked(0)
    rig.transfers.handler.value = { address in
        guard address.lastPathComponent == "art" else { return }
        let refused = coverPuts.change { $0 += 1; return $0 == 1 }
        if refused { throw TransferError.refused(status: 500) }
    }
    rig.queue([first, second])

    await rig.run()

    #expect(steps(rig).filter { $0 == "artSlot" }.count == 2)
    #expect(rig.transfers.sent.value[URL(string: "https://s/art")!] == Data([1, 2]))
}

@Test func aTrackWhoseCompleteAnsweredBeforeTheAppEndedIsUploadedAndGetsItsRenditions() async throws {
    let rig = Rig()
    var song = arrival(rig)
    // The id was saved before init. complete answered, and the app ended before the track was saved as
    // done, so the account holds the audio under the track's own id.
    song.rpmId = "mine-1"
    rig.queue([song])
    rig.cloud.on.change { $0.ownTracks = { [stored("mine-1")] } }

    await rig.run()

    let track = done(state(rig))
    #expect(track?.rpmId == "mine-1")
    #expect(track?.known == false)
    #expect(rig.cloud.inits.value.isEmpty)
    #expect(steps(rig).contains("renditionSlot 128"))
    #expect(steps(rig).contains("sendLoudness"))
}

@Test func leavesNoWorkFilesBehind() async throws {
    let rig = Rig()
    rig.queue([arrival(rig)])

    await rig.run()

    let left = (try? FileManager.default.contentsOfDirectory(atPath: rig.work.path)) ?? []
    #expect(left.isEmpty)
}

@Test func clearsWorkFilesAnEarlierLaunchLeft() async throws {
    let rig = Rig()
    let left = rig.work.appendingPathComponent("0011223344556677", isDirectory: true)
    try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: left.appendingPathComponent("canonical.m4a"))
    rig.queue([arrival(rig)])

    await rig.run()

    #expect(!FileManager.default.fileExists(atPath: left.path))
}

@Test func sendsTheDesktopsHashForAFixture() async throws {
    let fixtures = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    let expected = try #require(try JSONSerialization.jsonObject(
        with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
    let files = try #require(expected["files"] as? [String: [String: Any]])
    let hash = try #require(files["aac.m4a"]?["canonical_sha256"] as? String)

    let rig = Rig()
    let song = arrival(rig)
    rig.reader.set(song.id) { $0.audio = { _ in .file(fixtures.appendingPathComponent("aac.m4a"), extension: ".m4a") } }
    rig.queue([song])

    await rig.run(rig.engine(media: MediaModule.shared))

    #expect(rig.cloud.inits.value.first?.sha256 == hash)
    #expect(done(state(rig)) != nil)
    #expect(FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("aac.m4a").path))
}
