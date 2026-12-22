import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// The web's entry-ids and explicit-mark tests, and the id a file brings with it.

private let mb = "b1a9c0e9-d987-4042-ae91-78d6a3267d69"

@Test func rpmIdsStartWithRpmInAnyCase() {
    #expect(TrackIds.isRpm("rpm-0f3c"))
    #expect(TrackIds.isRpm(" RPM-0f3c "))
    #expect(!TrackIds.isRpm(mb))
    #expect(!TrackIds.isRpm(nil))
}

@Test func rpmIdsAreTakenOutOfTheMusicBrainzFieldsOnly() {
    let tags = TrackTags([
        .title: .text("rpm-1"), .musicBrainzReleaseId: .text("rpm-0f3c"),
        .musicBrainzRecordingId: .text(mb), .musicBrainzReleaseGroupId: .text("RPM-77"),
    ])
    #expect(TrackIds.withoutRpmIds(tags) == TrackTags([.title: .text("rpm-1"), .musicBrainzRecordingId: .text(mb)]))
}

@Test func theSidecarAnImportUploadsHoldsNoRpmIdAsAMusicBrainzId() throws {
    let tags = TrackTags([.title: .text("One"), .musicBrainzReleaseId: .text("rpm-rel"), .musicBrainzRecordingId: .text(mb)])
    let sidecar = try decoded(Sidecar.json(tags: tags, rpmId: "id-1", path: "A/1.flac", extension: ".flac", art: nil))
    #expect(sidecar["MusicBrainzReleaseId"] == nil)
    #expect(sidecar["MusicBrainzRecordingId"] as? String == mb)
}

@Test func aGuidInTheFileIsKeptInLowerCase() {
    #expect(TrackIds.idFor(fileId: "0F8FAD5B-D9CB-469F-A165-70867728950E", mint: { "minted" })
            == "0f8fad5b-d9cb-469f-a165-70867728950e")
}

@Test func anythingElseInTheFileGetsANewId() {
    #expect(TrackIds.idFor(fileId: "not-a-guid", mint: { "minted" }) == "minted")
    #expect(TrackIds.idFor(fileId: nil, mint: { "minted" }) == "minted")
}

private let mark = "\u{1F174}"

@Test func theMarkIsTakenOffATitleThatEndsWithItAfterASpace() {
    #expect(ExplicitMark.split("Killah \(mark)") == ("Killah", true))
    #expect(ExplicitMark.split("Manchild \(mark)  ") == ("Manchild", true))
}

@Test func aTitleWithoutTheMarkAtItsEndIsLeftExactlyAsItWas() {
    for title in ["Killah", mark, "Killah\(mark)", "A \(mark) B", ""] {
        #expect(ExplicitMark.split(title) == (title, false))
    }
}

@Test func noTitleGivesNoTitle() {
    #expect(ExplicitMark.split(nil) == (nil, false))
}

@Test func theCatalogueCarriesTheAdvisoryTheTagsWereReadWith() {
    let marked = CatalogueTags(tags: TrackTags([.title: .text("Killah"), .advisory: .whole(1)]), extension: ".m4a")
    #expect(marked.advisory == 1)
    let unknown = CatalogueTags(tags: TrackTags([.title: .text("Killah")]), extension: ".m4a")
    #expect(unknown.advisory == 0)
}

@Test func thereAreFiftyFieldsWithTheSidecarsNames() {
    #expect(TagField.allCases.count == 50)
    #expect(TagField.musicBrainzReleaseArtistId.rawValue == "MusicBrainzReleaseArtistId")
    #expect(TagField.composers.rawValue == "Composers")
}

@Test func tagsSurviveBeingStoredWithTheirKinds() throws {
    let tags = TrackTags([.title: .text("T"), .durationSeconds: .real(200), .bpm: .real(120.5), .year: .whole(1997)])
    let stored = try JSONEncoder().encode(tags)
    #expect(try JSONDecoder().decode(TrackTags.self, from: stored) == tags)
}

@Test func readersGiveNothingForAnAbsentField() {
    let tags = TrackTags([.durationSeconds: .whole(12)])
    #expect(tags.text(.title) == nil)
    #expect(tags.whole(.year) == 0)
    #expect(tags.real(.durationSeconds) == 12)
}

@Test func aNumberThatIsNotFiniteReadsAsNotSet() {
    let tags = TrackTags([.durationSeconds: .real(.nan), .bpm: .real(-.infinity)])
    #expect(tags.real(.durationSeconds) == 0)
    #expect(tags.real(.bpm) == 0)
}

func decoded(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}
