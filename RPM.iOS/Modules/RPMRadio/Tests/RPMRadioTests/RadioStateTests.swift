import Testing
import Foundation
import RPMKit
@testable import RPMRadio

/// How the phone uses the `radio/state` response. The desktop's `RadioState` does the same.
@MainActor
struct RadioStateTests {
    /// A fake record. The test sets its answers, and it records each request.
    final class Record: RadioRecord, @unchecked Sendable {
        private let lock = NSLock()
        private var _answers: [Result<RadioRepositoryClient.State, any Error>] = []
        private var _readings: [RadioRepositoryClient.Reading] = []
        private var _stamps: [String] = []
        private var _cards: [String] = []

        func answer(_ result: Result<RadioRepositoryClient.State, any Error>) {
            lock.withLock { _answers.append(result) }
        }

        var readings: [RadioRepositoryClient.Reading] { lock.withLock { _readings } }
        var stamps: [String] { lock.withLock { _stamps } }
        /// Each card picture asked for, as "uuid@stamp".
        var cards: [String] { lock.withLock { _cards } }

        func state(_ reading: RadioRepositoryClient.Reading) async throws -> RadioRepositoryClient.State {
            let next = lock.withLock { () -> Result<RadioRepositoryClient.State, any Error> in
                _readings.append(reading)
                return _answers.isEmpty ? .success(.init(logos: "", hidden: [])) : _answers.removeFirst()
            }
            return try next.get()
        }

        func logo(station uuid: String, stamp: String) async throws -> RadioRepositoryClient.Logo {
            lock.withLock { _stamps.append(stamp) }
            return .none
        }

        func card(station uuid: String, stamp: String) async throws -> Data? {
            lock.withLock { _cards.append(uuid + "@" + stamp) }
            return Data([1])
        }
    }

    /// A clock that the test controls.
    final class Clock: @unchecked Sendable {
        private let start = ContinuousClock.now
        var passed: Duration = .zero
        var now: ContinuousClock.Instant { start.advanced(by: passed) }
    }

    private let station = RadioStation(uuid: "ABC", name: "Radio One",
                                       streamUrl: "https://streams.example/one.mp3")

    /// The groups the admin made land in the rules, in the admin's order. A group the API sent
    /// without a station is left out. This fake serves no pictures, so no group has a banner.
    @Test func anAnswerBringsTheStationGroups() async {
        let record = Record()
        record.answer(.success(.init(logos: "", hidden: [], groups: [
            .init(id: "pinguin", name: "Pinguin Radio", stations: ["A", "b"], suggested: true, banner: true),
            .init(id: "empty", name: "Empty", stations: []),
            .init(id: "other", name: "Other", stations: ["c"]),
        ], groupStamp: "1")))
        let state = RadioState(record: record)

        await state.refresh()

        #expect(state.rules.groups.map(\.id) == ["pinguin", "other"])
        #expect(state.rules.groups.first?.stations == ["a", "b"])
        #expect(state.rules.groups.first?.banner == nil)
        #expect(state.rules.suggestedGroups.isEmpty)
    }

    @Test func nothingIsHiddenAndThereIsNoStampBeforeTheFirstAnswer() {
        let state = RadioState(record: Record())

        #expect(state.isHidden(station.uuid) == false)
        #expect(state.logoStamp.isEmpty)
    }

    @Test func anAnswerHidesItsStationsWhateverTheirCase() async {
        let record = Record()
        record.answer(.success(.init(logos: "20260928", hidden: ["ABC-def"])))
        let state = RadioState(record: record)

        await state.refresh()

        #expect(state.isHidden("abc-DEF"))
        #expect(state.isHidden("other") == false)
        #expect(state.logoStamp == "20260928")
    }

    /// A row that was not folded, such as a favourite, goes only when it is hidden under every uuid
    /// it carries, in any case.
    @Test func aRowThatWasNotFoldedIsHiddenWhenEveryUuidItIsFiledAsIsHidden() async {
        let record = Record()
        record.answer(.success(.init(logos: "", hidden: ["npo-2", "npo-radio-2"])))
        let state = RadioState(record: record)
        var favourite = RadioStation(uuid: "npo-2", name: "NPO 2", streamUrl: "https://a/npo2")
        favourite.alsoFiledAs = ["NPO-RADIO-2"]
        var halfHidden = RadioStation(uuid: "npo-2", name: "NPO 2", streamUrl: "https://a/npo2")
        halfHidden.alsoFiledAs = ["npo-radio-2-aac"]

        await state.refresh()

        let gone = RadioResults.withoutHidden([favourite]) { state.isHidden($0) }
        let kept = RadioResults.withoutHidden([halfHidden]) { state.isHidden($0) }
        #expect(gone.isEmpty)
        #expect(kept == [halfHidden])
    }

    /// Example: NPO Radio 1 has two 32k AAC rows and one 192k MP3 row. With the AAC rows hidden the
    /// station stays on the MP3 stream. With the MP3 row hidden, the row the fold kept, it stays on
    /// an AAC stream and never plays the hidden one.
    @Test func aFoldedStationKeepsTheRowsThatAreNotHidden() async {
        let record = Record()
        record.answer(.success(.init(logos: "", hidden: ["radio1-aac-a", "radio1-aac-b"])))
        let clock = Clock()
        let state = RadioState(record: record, now: { clock.now })

        var aacA = RadioStation(uuid: "radio1-aac-a", name: "NPO Radio 1",
                                streamUrl: "http://icecast.omroep.nl/radio1-sb-aac")
        aacA.codec = "AAC"
        aacA.bitrateKbps = 32
        var mp3 = RadioStation(uuid: "radio1-mp3", name: "NPO Radio 1",
                               streamUrl: "http://icecast.omroep.nl/radio1-bb-mp3")
        mp3.codec = "MP3"
        mp3.bitrateKbps = 192
        var aacB = RadioStation(uuid: "radio1-aac-b", name: "NPO Radio 1",
                                streamUrl: "http://icecast.omroep.nl/radio1-sb-aac-2")
        aacB.codec = "AAC"
        aacB.bitrateKbps = 32
        let folded = RadioResults.onePerStation([aacA, mp3, aacB])
        #expect(folded.map(\.uuid) == ["radio1-mp3"])

        await state.refresh()
        let onTheMp3 = RadioResults.withoutHidden(folded) { state.isHidden($0) }
        #expect(onTheMp3.map(\.uuid) == ["radio1-mp3"])

        record.answer(.success(.init(logos: "", hidden: ["radio1-mp3"])))
        clock.passed = RadioState.fresh + .seconds(1)
        await state.refresh()
        let onAnAac = RadioResults.withoutHidden(folded) { state.isHidden($0) }
        #expect(onAnAac.map(\.uuid) == ["radio1-aac-a"])
    }

    /// The first request after launch goes past the local store, so a change made in the admin
    /// shows after a restart. Later requests read the stored copy.
    @Test func theFirstAskOfALaunchGoesPastTheStoreAndLaterOnesDoNot() async {
        let record = Record()
        let clock = Clock()
        let state = RadioState(record: record, now: { clock.now })

        await state.refresh()
        clock.passed = RadioState.fresh + .seconds(1)
        await state.refresh()

        #expect(record.readings == [.pastTheStore, .stored])
    }

    @Test func anAnswerUnderAnHourOldIsNotAskedAgain() async {
        let record = Record()
        let clock = Clock()
        let state = RadioState(record: record, now: { clock.now })

        await state.refresh()
        clock.passed = .seconds(3599)
        await state.refresh()

        #expect(record.readings.count == 1)
    }

    /// If the phone is offline, that is not an answer from the server, so the next screen that asks
    /// sends a new request.
    @Test func offlineIsNotAnAnswer() async {
        let record = Record()
        record.answer(.failure(RPMError.offline))
        let state = RadioState(record: record)

        await state.refresh()
        await state.refresh()

        #expect(record.readings == [.pastTheStore, .pastTheStore])
    }

    /// After a server error, the last known answer is kept, and the server is not asked again for
    /// an hour.
    @Test func aFailureKeepsTheLastAnswerAndWaitsTheHour() async {
        let record = Record()
        let clock = Clock()
        record.answer(.success(.init(logos: "one", hidden: ["abc"])))
        record.answer(.failure(RPMError.status(502)))
        let state = RadioState(record: record, now: { clock.now })

        await state.refresh()
        clock.passed = RadioState.fresh + .seconds(1)
        await state.refresh()
        await state.refresh()

        #expect(record.readings.count == 2)
        #expect(state.isHidden("abc"))
        #expect(state.logoStamp == "one")
    }

    @Test func aLogoIsAskedForAtTheStampInHand() async throws {
        let record = Record()
        record.answer(.success(.init(logos: "stamp-2", hidden: [])))
        let state = RadioState(record: record)

        _ = try await state.logo(for: station)
        await state.refresh()
        _ = try await state.logo(for: station)

        #expect(record.stamps == ["", "stamp-2"])
    }

    /// A card picture is asked for under the row the answer lists, which can be a folded one, at the
    /// card stamp. A station the answer does not list is not asked for.
    @Test func aCardPictureIsAskedForOnlyWhereTheAnswerListsOne() async throws {
        let record = Record()
        record.answer(.success(.init(logos: "", hidden: [], cards: ["NPO-RADIO-2"], cardStamp: "c-1")))
        let state = RadioState(record: record)
        var folded = RadioStation(uuid: "npo-2", name: "NPO 2", streamUrl: "https://a/npo2")
        folded.alsoFiledAs = ["npo-radio-2"]

        #expect(try await state.cardPicture(for: folded) == nil)
        await state.refresh()

        #expect(state.rules.cards.has(folded))
        #expect(try await state.cardPicture(for: folded) == Data([1]))
        #expect(try await state.cardPicture(for: station) == nil)
        #expect(record.cards == ["npo-radio-2@c-1"])
    }
}
