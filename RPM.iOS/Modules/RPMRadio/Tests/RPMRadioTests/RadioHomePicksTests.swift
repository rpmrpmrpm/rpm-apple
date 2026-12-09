import Foundation
import Testing
@testable import RPMRadio

/// The same rules are tested in the Android app's `RadioHomePicksTest.kt`. Change both files
/// together.

private func station(_ uuid: String, tags: [String] = [], folded: [String] = [],
                     country: String? = nil) -> RadioStation {
    var made = RadioStation(uuid: uuid, name: uuid.uppercased(),
                            streamUrl: "https://\(uuid).example/stream")
    made.tags = tags
    made.alsoFiledAs = folded
    made.countryCode = country
    return made
}

private func uuids(_ picks: [StationPick]) -> [String] { picks.map(\.station.uuid) }

private func listen(_ station: RadioStation, _ seconds: Double, lastHeardAt: Int64) -> RadioListens.Listen {
    RadioListens.Listen(station: station, heardSeconds: seconds, tunes: 1, lastHeardAt: lastHeardAt)
}

@Test func theBannerTakesTwoHeardTwoOfTheStaffsAndTheRestFromTheOthersOneOfEachInTurn() {
    let heard = [station("h1"), station("h2"), station("h3")]
    let staff = [station("s1"), station("s2"), station("s3")]
    let others = [station("f1"), station("f2"), station("f3")]
    let banner = RadioHomePicks.banner(heard: heard, staff: staff, others: others)
    #expect(uuids(banner) == ["h1", "s1", "f1", "h2", "s2", "f2"])
    #expect(banner.prefix(3).map(\.why) == [.heard, .staff, .forYou])
}

@Test func theBannerSaysTheOthersAreLocalWhenTheyAre() {
    let banner = RadioHomePicks.banner(heard: [], staff: [], others: [station("l1")], othersWhy: .local)
    #expect(banner == [StationPick(station: station("l1"), why: .local)])
}

@Test func theBannerFillsFromTheHeardAndTheStaffsStationsWhenTheOthersRunShort() {
    let heard = [station("h1"), station("h2"), station("h3"), station("h4")]
    let staff = [station("s1"), station("s2"), station("s3")]
    let banner = RadioHomePicks.banner(heard: heard, staff: staff, others: [station("f1")])
    #expect(uuids(banner) == ["h1", "s1", "f1", "h2", "s2", "h3"])
}

@Test func theBannerTakesTheBestDressedStationsOfEachListFirstAndPutsThemFirst() {
    let heard = [station("h1"), station("h2"), station("h3"), station("h4")]
    let staff = [station("s1"), station("s2"), station("s3")]
    let others = [station("f1"), station("f2"), station("f3")]
    // 2: a card picture and a description; 1: a card picture alone.
    let dressed = ["h4": 1, "h3": 2, "s3": 1, "f3": 1]
    let banner = RadioHomePicks.banner(heard: heard, staff: staff, others: others) { dressed[$0.uuid] ?? 0 }
    #expect(uuids(banner) == ["h3", "s3", "f3", "h4", "s1", "f1"])
    #expect(banner.prefix(3).map(\.why) == [.heard, .staff, .forYou])
}

@Test func theBannerListsAStationOnce() {
    let banner = RadioHomePicks.banner(heard: [station("a")], staff: [station("A"), station("b")],
                                       others: [station("b"), station("c")])
    #expect(uuids(banner) == ["a", "b", "c"])
}

@Test func theStaffsStationsTakeOneFromEachGroupInTurnStartingFurtherOnEachDay() {
    let pinguin = [station("p1"), station("p2"), station("p3")]
    let other = [station("o1"), station("o2")]
    #expect(RadioHomePicks.staff([pinguin, other], day: 0).map(\.uuid) == ["p1", "o1", "p2", "o2", "p3"])
    #expect(RadioHomePicks.staff([pinguin, other], day: 1).map(\.uuid) == ["p2", "o2", "p3", "o1", "p1"])
    #expect(RadioHomePicks.staff([pinguin, other], day: 3).map(\.uuid) == ["p1", "o2", "p2", "o1", "p3"])
}

@Test func theSuggestedGroupsTakeTurnsOnTheRadioHomeOneLaunchEach() {
    let groups = ["pinguin", "other", "third"]
    #expect((1...4).map { RadioHomePicks.staffGroup(groups, launch: $0) } == ["pinguin", "other", "third", "pinguin"])
    #expect(RadioHomePicks.staffGroup(["pinguin"], launch: 7) == "pinguin")
    #expect(RadioHomePicks.staffGroup([String](), launch: 1) == nil)
}

@Test func aFoldedEntryCountsAsTheStationItIsFoldedInto() {
    let quick = RadioHomePicks.quick(pinned: [station("main", folded: ["other"])],
                                     saved: [station("other"), station("saved")],
                                     suggested: [])
    #expect(uuids(quick) == ["main", "saved"])
}

@Test func theQuickSelectionPutsPinnedThenThreeSavedThenSuggestedAtMostSixteen() {
    let pinned = [station("p1"), station("p2")]
    let saved = [station("p1"), station("s1"), station("s2"), station("s3"), station("s4")]
    let suggested = (1...20).map { station("f\($0)") }
    let quick = RadioHomePicks.quick(pinned: pinned, saved: saved, suggested: suggested)
    #expect(quick.count == 16)
    #expect(uuids(Array(quick.prefix(6))) == ["p1", "p2", "s1", "s2", "s3", "f1"])
    #expect(quick.prefix(6).map(\.why) == [.pinned, .pinned, .saved, .saved, .saved, .forYou])
}

@Test func theSavedRowPutsTheStationSavedOrHeardMostRecentlyFirst() {
    // Saved in this order: a, b, c, d. a was heard last of all; d was never heard.
    let saved = [station("a"), station("b"), station("c"), station("d")]
    let savedAt: [String: Int64] = ["a": 1_000, "b": 2_000, "c": 3_000, "d": 4_000]
    let heard = [listen(station("a"), 60, lastHeardAt: 9), listen(station("b"), 600, lastHeardAt: 1)]
    #expect(RadioHomePicks.savedRow(saved, savedAt: savedAt, heard: heard).map(\.uuid) == ["a", "d", "c", "b"])
}

@Test func theSavedRowKeepsTheNewestSavedFirstWhenNothingTellsThemApart() {
    let saved = [station("a"), station("b"), station("c")]
    #expect(RadioHomePicks.savedRow(saved, savedAt: [:], heard: []).map(\.uuid) == ["c", "b", "a"])
}

@Test func mostHeardPutsTheSavedStationsHeardMostFirstThenTheNewestSaved() {
    let saved = [station("a"), station("b"), station("c"), station("d")]
    let heard = [listen(station("x"), 900, lastHeardAt: 1), listen(station("c"), 600, lastHeardAt: 1),
                 listen(station("a"), 60, lastHeardAt: 1)]
    #expect(RadioHomePicks.mostHeard(saved, heard: heard).map(\.uuid) == ["c", "a", "d", "b"])
}

@Test func tasteCountsGenresAndTheFirstStationsBreakATie() {
    let stations = [
        station("a", tags: ["jazz"]),
        station("b", tags: ["rock"]),
        station("c", tags: ["rock", "classic rock"]),
        station("d", tags: ["jazz"]),
        station("e", tags: ["pop"]),
    ]
    #expect(RadioHomePicks.taste(stations) == ["Jazz", "Rock"])
}

@Test func suggestionsTakeOneFromEachGenreInTurnAndSkipKnownStations() {
    let jazz = [station("known"), station("j1"), station("j2")]
    let rock = [station("r1"), station("r2"), station("j1")]
    let suggested = RadioHomePicks.suggested(home: [jazz, rock], abroad: [], country: "NL",
                                             known: [station("known")], most: 4)
    #expect(suggested.map(\.uuid) == ["r1", "j1", "r2", "j2"])
}

@Test func suggestionsPutOneFromAbroadAfterEveryTwoFromHomeFromANewCountryFirst() {
    let home = [(1...6).map { station("nl\($0)", country: "NL") }]
    let abroad = [[
        station("w-nl", country: "NL"),
        station("de1", country: "DE"),
        station("de2", country: "DE"),
        station("fr1", country: "FR"),
    ]]
    let suggested = RadioHomePicks.suggested(home: home, abroad: abroad, country: "nl", known: [], most: 9)
    #expect(suggested.map(\.uuid) == ["nl1", "nl2", "de1", "nl3", "nl4", "fr1", "nl5", "nl6", "de2"])
}

@Test func suggestionsFillFromAbroadWhenHomeRunsOut() {
    let suggested = RadioHomePicks.suggested(
        home: [[station("nl1", country: "NL")]],
        abroad: [[station("de1", country: "DE"), station("de2", country: "DE"), station("be1", country: "BE")]],
        country: "NL",
        known: [])
    #expect(suggested.map(\.uuid) == ["nl1", "de1", "be1", "de2"])
}

@Test func withoutLeavesOutTheGivenStationsAndTheirFoldedEntries() {
    let left = RadioHomePicks.without([station("a"), station("b"), station("c"), station("b")],
                                      [station("x", folded: ["A"])])
    #expect(left.map(\.uuid) == ["b", "c"])
}

@Test func theQuickSelectionIsCutIntoPanelsOfFourReadDown() {
    let picks = (1...6).map { StationPick(station: station("s\($0)"), why: .saved) }
    let panels = RadioHomePicks.inPanels(picks)
    #expect(panels.map { $0.map(\.station.uuid) } == [["s1", "s2", "s3", "s4"], ["s5", "s6"]])
    #expect(RadioHomePicks.inPanels([]).isEmpty)
}
