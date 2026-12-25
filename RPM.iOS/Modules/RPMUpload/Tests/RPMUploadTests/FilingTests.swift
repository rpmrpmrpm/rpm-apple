import Testing
@testable import RPMUpload

// The same cases as the web's "filing a track", so a track uploaded from a phone sits under the same
// path as one uploaded from a browser or a desktop.

private let facts = TrackTags([
    .artist: .text("Radiohead"), .album: .text("OK Computer"),
    .title: .text("Paranoid Android"), .trackNumber: .whole(2),
])

private func with(_ changes: [TagField: TagValue?]) -> TrackTags {
    var tags = facts
    for (field, value) in changes { tags[field] = value }
    return tags
}

@Test func theDefaultPatternFilesByArtistAndAlbum() {
    #expect(Filing.relativePath(facts, fileName: "x.flac", extension: ".flac")
            == "Radiohead/OK Computer/02 - Paranoid Android.flac")
}

@Test func theAlbumArtistNamesTheFolder() {
    let tags = with([.artist: .text("Snap!"), .albumArtist: .text("Various")])
    #expect(Filing.relativePath(tags, fileName: "x.mp3", extension: ".mp3")
            == "Various/OK Computer/02 - Paranoid Android.mp3")
}

@Test func aTrackWithNoAlbumIsFiledOneLevelUp() {
    #expect(Filing.relativePath(with([.album: .text("")]), fileName: "x.mp3", extension: ".mp3")
            == "Radiohead/02 - Paranoid Android.mp3")
}

@Test func noNumberDropsTheNumberAndItsSeparator() {
    #expect(Filing.relativePath(with([.trackNumber: .whole(0)]), fileName: "x.mp3", extension: ".mp3")
            == "Radiohead/OK Computer/Paranoid Android.mp3")
}

@Test func noTagsFallBackToTheFileNameAndAnUnknownArtist() {
    #expect(Filing.relativePath(TrackTags(), fileName: "My Song.flac", extension: ".flac")
            == "Unknown Artist/My Song.flac")
}

@Test func theListedTitleIsTheTitleTag() {
    #expect(Filing.listedTitle(facts, fileName: "02 x.flac") == "Paranoid Android")
}

@Test func aTrackWithNoTitleTagIsListedUnderItsFileName() {
    #expect(Filing.listedTitle(TrackTags(), fileName: "09 - Winner.mp3") == "09 - Winner")
    #expect(Filing.listedTitle(with([.title: .text("  ")]), fileName: "Mr.T.mp3") == "Mr.T")
}

@Test func aTrackWithNoTitleTagAndNoFileNameHasNoListedTitle() {
    #expect(Filing.listedTitle(TrackTags(), fileName: ".mp3") == nil)
}

@Test func aSegmentIsCleaned() {
    #expect(Filing.sanitizeSegment("AC/DC: Back?  In*Black.") == "AC DC Back InBlack")
    #expect(Filing.sanitizeSegment("CON") == "CON_")
    #expect(Filing.sanitizeSegment("   ") == "Unknown")
    #expect(Filing.sanitizeSegment(String(repeating: "x", count: 200)).utf16.count == 120)
}

// JavaScript cuts at 120 UTF-16 units and can leave half of a surrogate pair; a Swift string cannot hold
// half a pair, so the whole character goes.
@Test func aCharacterAcrossTheCutIsLeftOut() {
    let segment = String(repeating: "x", count: 119) + "\u{1F600}" + "tail"
    #expect(Filing.sanitizeSegment(segment) == String(repeating: "x", count: 119))
}
