import Foundation
import Testing
import RPMKit
@testable import RPMRadio

/// How a station group from `radio/state` is read, and which groups the radio home suggests.

private typealias Wire = RadioRepositoryClient.State.Group

private func address(_ id: String, _ logo: Bool) -> URL? {
    URL(string: "https://api.example.com/radio/group/\(id)" + (logo ? "/logo" : ""))
}

@Test func aGroupIsReadWithItsUuidsInLowerCaseEachOnce() {
    let wire = Wire(id: " pinguin ", name: " Pinguin Radio ", stations: ["A", " a ", "B", ""],
                    suggested: true, banner: true, description: "  ", bio: "One.\n\nTwo.",
                    logo: false, logoStation: "B")
    let group = StationGroup.of(wire, address: address)

    #expect(group?.id == "pinguin")
    #expect(group?.name == "Pinguin Radio")
    #expect(group?.stations == ["a", "b"])
    #expect(group?.banner == address("pinguin", false))
    #expect(group?.logo == nil)
    #expect(group?.description == nil)
    #expect(group?.bio == "One.\n\nTwo.")
    #expect(group?.logoStation == "b")
}

@Test func aGroupWithoutAnIdANameOrAStationIsLeftOut() {
    #expect(StationGroup.of(Wire(id: "", name: "A", stations: ["a"]), address: address) == nil)
    #expect(StationGroup.of(Wire(id: "a", name: " ", stations: ["a"]), address: address) == nil)
    #expect(StationGroup.of(Wire(id: "a", name: "A", stations: [" "]), address: address) == nil)
}

@Test func aLinkThatIsNotAWebAddressAndALogoStationOutsideTheGroupAreLeftOut() {
    let wire = Wire(id: "g", name: "G", stations: ["a"],
                    links: [.init(url: "mailto:hi@example.com"), .init(url: "https://example.com", name: " ")],
                    logoStation: "z")
    let group = StationGroup.of(wire, address: address)

    #expect(group?.links == [StationLink(url: "https://example.com")])
    #expect(group?.logoStation == nil)
}

@Test func theLogoStationIsTheChosenOneElseTheFirst() {
    let one = RadioStation(uuid: "A", name: "One", streamUrl: "https://a.example/stream")
    let two = RadioStation(uuid: "B", name: "Two", streamUrl: "https://b.example/stream")
    let chosen = StationGroup(id: "g", name: "G", stations: ["a", "b"], suggested: true, banner: nil,
                              logoStation: "b")
    let plain = StationGroup(id: "g", name: "G", stations: ["a", "b"], suggested: true, banner: nil)

    #expect(chosen.logoStation(of: [one, two])?.uuid == "B")
    #expect(plain.logoStation(of: [one, two])?.uuid == "A")
}

@Test func aLinkIsKnownByItsSiteAndShownWithoutItsScheme() {
    #expect(LinkSite.of("https://www.facebook.com/pinguin") == .facebook)
    #expect(LinkSite.of("https://m.youtube.com/@pinguin") == .youTube)
    #expect(LinkSite.of("https://twitter.com/pinguin") == .x)
    #expect(LinkSite.of("https://notfacebook.com") == .other)
    #expect(LinkSite.of("https://pinguinradio.com") == .other)
    #expect(StationLink(url: "https://www.pinguinradio.com/").shown == "pinguinradio.com")
    #expect(StationLink(url: "https://www.pinguinradio.com/").host == "pinguinradio.com")
}

@Test func onlySuggestedGroupsWithABannerAreSuggested() {
    let banner = URL(string: "https://api.example.com/radio/group/a")
    let shown = StationGroup(id: "a", name: "A", stations: ["a"], suggested: true, banner: banner)
    let bare = StationGroup(id: "b", name: "B", stations: ["b"], suggested: true, banner: nil)
    let quiet = StationGroup(id: "c", name: "C", stations: ["c"], suggested: false, banner: banner)
    let other = StationGroup(id: "d", name: "D", stations: ["d"], suggested: true, banner: banner)
    let rules = StationRules(hidden: [], edits: [:], groups: [shown, bare, quiet, other])

    #expect(rules.suggestedGroups.map(\.id) == ["a", "d"])
    #expect(rules.others(than: shown).map(\.id) == ["d"])
    #expect(rules.group("c") == quiet)
    #expect(rules.group("gone") == nil)
}
