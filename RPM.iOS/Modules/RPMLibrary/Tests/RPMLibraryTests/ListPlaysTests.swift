import Testing
import Foundation
@testable import RPMLibrary
import RPMKit

/// How often each list has been started, on this device and on the listener's other devices.
///
/// Kept like the song plays (``PlayLogTests``): this device's own totals apart from every other
/// device's, so a send never repeats somebody else's plays or loses its own.
struct ListPlaysTests {
    private func row(_ key: String, _ device: String, plays: Int64,
                     at lastPlayed: Int64 = 1, stamp: Int64 = 1) -> CloudListPlays {
        CloudListPlays(key: key, deviceId: device, plays: plays, lastPlayedAt: lastPlayed, updatedAt: stamp)
    }

    @Test func aStartIsCountedAndCanBeSent() async {
        let log = ListPlays(inMemory: true)

        await log.note("generated:Calm||0", at: 500)
        await log.note("generated:Calm||0", at: 900)

        #expect(await log.everythingPlayed()["generated:Calm||0"] == ListPlays.Played(plays: 2, lastPlayedAt: 900))
        let unsent = await log.unsent(limit: 50, in: log.pass())
        #expect(unsent == [ListPlaysEntry(key: "generated:Calm||0", plays: 2, lastPlayedAt: 900)])
    }

    @Test func whatHasBeenSentIsNotOfferedAgain() async {
        let log = ListPlays(inMemory: true)
        await log.note("playlist:p1", at: 500)

        await log.noteSent(await log.unsent(limit: 50, in: log.pass()), in: log.pass())

        #expect(await log.unsent(limit: 50, in: log.pass()).isEmpty)
    }

    /// A start counted while a send was on its way is still unsent after that send's answer.
    @Test func aStartCountedDuringASendStaysUnsent() async {
        let log = ListPlays(inMemory: true)
        await log.note("playlist:p1", at: 500)
        let sending = await log.unsent(limit: 50, in: log.pass())
        await log.note("playlist:p1", at: 600)

        await log.noteSent(sending, in: log.pass())

        #expect(await log.unsent(limit: 50, in: log.pass())
            == [ListPlaysEntry(key: "playlist:p1", plays: 2, lastPlayedAt: 600)])
    }

    /// The total is this device's own count plus every other device's row. The last play is the
    /// newest of them. This device's own row coming back from the store is not counted again.
    @Test func theTotalIsOwnPlusTheOtherDevices() async {
        let log = ListPlays(inMemory: true)
        await log.note("generated:Calm||0", at: 500)

        await log.apply([row("generated:Calm||0", "desk", plays: 3, at: 700),
                         row("generated:Calm||0", "tv", plays: 1, at: 300),
                         row("generated:Calm||0", "me", plays: 9, at: 9_000)],
                        mine: "me", in: log.pass())

        #expect(await log.everythingPlayed()["generated:Calm||0"] == ListPlays.Played(plays: 5, lastPlayedAt: 700))
    }

    /// Each row is that device's whole total, so a newer row replaces the one held.
    @Test func aDevicesNewRowReplacesItsOldOne() async {
        let log = ListPlays(inMemory: true)

        await log.apply([row("playlist:p1", "desk", plays: 2, at: 100)], mine: "me", in: log.pass())
        await log.apply([row("playlist:p1", "desk", plays: 4, at: 200)], mine: "me", in: log.pass())

        #expect(await log.everythingPlayed()["playlist:p1"] == ListPlays.Played(plays: 4, lastPlayedAt: 200))
    }

    /// A pass from before a sign-out takes nothing in and sends nothing.
    @Test func aPassFromBeforeASignOutDoesNothing() async {
        let log = ListPlays(inMemory: true)
        let old = await log.pass()
        await log.forget()
        await log.note("playlist:p1", at: 500)

        await log.apply([row("playlist:p2", "desk", plays: 1)], mine: "me", in: old)

        #expect(await log.unsent(limit: 50, in: old).isEmpty)
        #expect(await log.everythingPlayed()["playlist:p2"] == nil)
    }

    @Test func playsSurviveARelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("list-plays.json.z")

        let first = ListPlays(at: path)
        await first.note("generated:Decade||1980", at: 500)

        let again = ListPlays(at: path)
        await again.load()

        #expect(await again.everythingPlayed()["generated:Decade||1980"] == ListPlays.Played(plays: 1, lastPlayedAt: 500))
    }
}
