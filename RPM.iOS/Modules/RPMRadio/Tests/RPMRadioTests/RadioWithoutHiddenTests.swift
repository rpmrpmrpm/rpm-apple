import Testing
@testable import RPMRadio

/// The admin hides directory ROWS. A station in the list is several rows folded into one, so hiding
/// some of its rows has to leave the others playing, and the hidden ones must never be played.
///
/// The same cases are tested in `RPM.Core.Tests/RadioWithoutHiddenTests.cs`. Change both files
/// together.
struct RadioWithoutHiddenTests {
    private func station(_ name: String, _ codec: String, _ bitrate: Int, stream: String? = nil,
                         country: String = "NL") -> RadioStation {
        var made = RadioStation(uuid: "\(name)-\(codec)-\(bitrate)",
                                name: name,
                                streamUrl: stream ?? "http://example.test/\(name)/\(codec)/\(bitrate)")
        made.codec = codec
        made.bitrateKbps = bitrate
        made.countryCode = country
        made.reachable = true
        return made
    }

    /// Whether a row is hidden, by its uuid in any case.
    private func hidden(_ uuids: String...) -> (String) -> Bool {
        let set = Set(uuids.map { $0.lowercased() })
        return { set.contains($0.lowercased()) }
    }

    /// The one station in `stations`, or a failed test when there is not exactly one.
    private func single(_ stations: [RadioStation]) throws -> RadioStation {
        try #require(stations.count == 1)
        return stations[0]
    }

    @Test func aFoldedStationRemembersEveryRowItWasMadeFrom() throws {
        let one = try single(RadioResults.onePerStation([
            station("NPO Radio 1", "AAC", 32),
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 64),
        ]))

        #expect(one.mergedFrom.map(\.uuid)
                == ["NPO Radio 1-AAC-32", "NPO Radio 1-MP3-192", "NPO Radio 1-AAC-64"])
        #expect(one.mergedFrom.allSatisfy { $0.mergedFrom.isEmpty })
    }

    @Test func hidingTheWeakerStreamsKeepsTheStationOnItsBestOne() throws {
        let folded = RadioResults.onePerStation([
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 32),
        ])

        let one = try single(RadioResults.withoutHidden(folded, hidden("NPO Radio 1-AAC-32")))

        #expect(one.bitrateKbps == 192)
        #expect(!one.alsoFiledAs.contains("NPO Radio 1-AAC-32"))
    }

    /// The fold picks the highest bitrate. When that stream is hidden (for example, because its
    /// audio is bad), the station plays the best of the streams that are left, not the hidden one.
    @Test func aHiddenBestStreamIsNeverPlayed() throws {
        let folded = RadioResults.onePerStation([
            station("NPO Radio 1", "MP3", 320),
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 32),
        ])
        #expect(try single(folded).bitrateKbps == 320)

        let one = try single(RadioResults.withoutHidden(folded, hidden("NPO Radio 1-MP3-320")))

        #expect(one.bitrateKbps == 192)
        #expect(one.mergedFrom.map(\.uuid) == ["NPO Radio 1-MP3-192", "NPO Radio 1-AAC-32"])
    }

    @Test func aStationWithEveryRowHiddenLeavesTheList() {
        let folded = RadioResults.onePerStation([
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 32),
            station("Qmusic", "MP3", 128),
        ])

        let shown = RadioResults.withoutHidden(folded, hidden("NPO Radio 1-MP3-192", "NPO Radio 1-AAC-32"))

        #expect(shown.map(\.name) == ["Qmusic"])
    }

    /// A favourite is one stream somebody chose and was never folded. It goes only when it is
    /// hidden under every uuid it carries, and it is never swapped for another stream.
    @Test func aRowThatWasNotFoldedGoesOnlyWhenAllItsUuidsAreHidden() {
        var favourite = station("NPO Radio 1", "AAC", 32)
        favourite.alsoFiledAs = ["other"]

        #expect(RadioResults.withoutHidden([favourite], hidden(favourite.uuid)) == [favourite])
        #expect(RadioResults.withoutHidden([favourite], hidden(favourite.uuid, "other")).isEmpty)
    }

    @Test func nothingHiddenReturnsTheSameList() {
        let folded = RadioResults.onePerStation([
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 32),
        ])

        #expect(RadioResults.withoutHidden(folded, hidden()) == folded)
    }

    /// "NPO 2" and "NPO Radio 2" share one address and fold into one station. When the row the
    /// fold kept is hidden, the row that is left is the station, in the same place in the list.
    @Test func rowsLeftThatNoLongerBelongTogetherTakeTheStationsPlace() {
        let folded = RadioResults.onePerStation([
            station("Qmusic", "MP3", 128),
            station("NPO Radio 2", "MP3", 192, stream: "http://icecast.test/radio2"),
            station("NPO 2", "MP3", 192, stream: "http://icecast.test/radio2"),
            station("Sky Radio", "MP3", 128),
        ])
        #expect(folded.map(\.name) == ["Qmusic", "NPO Radio 2", "Sky Radio"])

        // The kept row is hidden, so the station is now only "NPO 2", which still plays.
        let shown = RadioResults.withoutHidden(folded, hidden("NPO Radio 2-MP3-192"))

        #expect(shown.map(\.name) == ["Qmusic", "NPO 2", "Sky Radio"])
    }

    /// The rules the screens draw with apply the same rule: the station stays, on the stream that
    /// is not hidden.
    @Test func theShownListPlaysOnlyTheStreamsThatAreNotHidden() throws {
        let folded = RadioResults.onePerStation([
            station("NPO Radio 1", "MP3", 192),
            station("NPO Radio 1", "AAC", 32),
        ])
        let rules = StationRules(hidden: ["npo radio 1-mp3-192"], edits: [:])

        let one = try single(rules.shown(folded))

        #expect(one.uuid == "NPO Radio 1-AAC-32")
        #expect(one.bitrateKbps == 32)
    }
}
