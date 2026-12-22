import Testing
import RPMKit
@testable import RPMUpload

// Which stored copy of the same audio a track about to be uploaded is: the web's grouping rules, which
// are the desktop's CloudAdoption.

@Test func theDiscDecorationIsTakenOffAnAlbumName() {
    #expect(Release.normalizedAlbumName("Corpus (Disc 2)") == "Corpus")
    #expect(Release.normalizedAlbumName("Album - CD1") == "Album")
}

@Test func aNameThatIsOnlyADecorationKeepsIt() {
    #expect(Release.normalizedAlbumName("Disc 2") == "Disc 2")
}

@Test func aTrackWithNoAlbumIsOnNoRecord() {
    #expect(Release.of(albumArtist: "RPM", artist: "RPM", album: "  ") == nil)
    #expect(Release.of(albumArtist: "RPM", artist: "RPM", album: nil) == nil)
}

@Test func theArtistNamesTheRecordWhenThereIsNoAlbumArtist() {
    #expect(Release.of(albumArtist: " ", artist: "RPM", album: "Corpus (Disc 1)") == "tags:rpm|corpus")
}

@Test func aCopyIsReadFromItsCatalogueRow() {
    var tags = CloudTrackTags()
    tags.albumArtist = "Various"
    tags.trackNumber = 4
    tags.discNumber = -1
    let track = CloudTrack(rpmId: "a", artist: "Snap!", album: "Hits", tags: tags)
    #expect(Release.copy(of: track) == StoredCopy(rpmId: "a", release: "tags:various|hits", track: 4, disc: 0))
}

@Test func anUnknownTrackNumberAgreesWithAnyOther() {
    let a = StoredCopy(rpmId: "a", release: "tags:rpm|corpus", track: 0, disc: 1)
    let b = StoredCopy(rpmId: "b", release: "tags:rpm|corpus", track: 7, disc: 1)
    #expect(Release.same(a, b))
    #expect(!Release.same(a, StoredCopy(rpmId: "c", release: "tags:rpm|corpus", track: 7, disc: 2)))
    #expect(!Release.same(StoredCopy(rpmId: "d", release: nil, track: 7, disc: 1), b))
}

@Test func theTracksOwnEarlierUploadIsPreferredOverAnotherCopyOnTheRecord() {
    let earlier = StoredCopy(rpmId: "first", release: "tags:rpm|corpus", track: 3, disc: 1)
    let own = StoredCopy(rpmId: "0F8FAD5B-own", release: "tags:other|compilation", track: 9, disc: 1)
    let track = StoredCopy(rpmId: "", release: "tags:rpm|corpus", track: 3, disc: 1)
    #expect(Release.sameReleaseCopy([earlier, own], track: track, ownId: "0f8fad5b-own") == "0F8FAD5B-own")
    #expect(Release.sameReleaseCopy([earlier, own], track: track, ownId: nil) == "first")
    #expect(Release.sameReleaseCopy([own], track: track, ownId: nil) == nil)
}
