import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// The card that offers the music that arrived on the phone.

private func item(_ id: UInt64, album: UInt64, title: String, artist: String) -> LibraryItem {
    let facts = LibraryFacts(title: "Song \(id)", artist: artist, albumArtist: artist, album: title, genre: nil,
                             composer: nil, trackNumber: 1, trackCount: 0, discNumber: 0, discCount: 0, year: 0,
                             explicit: false, duration: 200, plays: 0, lastPlayedAt: 0, addedAt: 0,
                             fileExtension: ".m4a", estimatedBytes: 0)
    return LibraryItem(persistentID: id, assetURL: URL(string: "ipod-library://item/item.m4a?id=\(id)"),
                       isProtected: false, isCloudItem: false, albumPersistentID: album, facts: facts)
}

private let discovery = (1...10).map { item($0, album: 1, title: "Discovery", artist: "Daft Punk") }
private let others = [item(20, album: 2, title: "Arrival", artist: "ABBA"), item(30, album: 3, title: "Kid A", artist: "Radiohead")]

@Test func oneAlbum() {
    let text = NewMusicCard.text(discovery, bytes: 1_000)
    #expect(text.title == Loc.get("Upload_NewTracks", "10"))
    #expect(text.line == Loc.get("Upload_NewOneAlbum", "Discovery", "Daft Punk", SizeText.of(1_000)))
    #expect(text.covers == [1])
}

@Test func twoMoreAlbums() {
    let text = NewMusicCard.text(discovery + others, bytes: 100_663_296)
    #expect(text.title == Loc.get("Upload_NewTracks", "12"))
    #expect(text.line == Loc.get("Upload_NewMoreAlbums", "Discovery", "Daft Punk", "2", SizeText.of(100_663_296)))
    #expect(text.covers == [1, 2, 3])
}

@Test func oneMoreAlbum() {
    let text = NewMusicCard.text([others[0], others[1]], bytes: 10)
    #expect(text.title == Loc.get("Upload_NewTracks", "2"))
    #expect(text.line == Loc.get("Upload_NewMoreAlbumsOne", "Arrival", "ABBA", SizeText.of(10)))
}

@Test func oneTrack() {
    #expect(NewMusicCard.text([others[0]], bytes: 10).title == Loc.get("Upload_NewTracksOne"))
}

@Test func newMusicWaitsForTheListing() {
    #expect(NewMusicCard.offer(fresh: 12, listingRead: false, welcomeOpen: false, uploadsWithoutAsking: false) == .none)
    #expect(NewMusicCard.offer(fresh: 12, listingRead: false, welcomeOpen: false, uploadsWithoutAsking: true) == .none)
}

@Test func notDuringTheWelcome() {
    #expect(NewMusicCard.offer(fresh: 12, listingRead: true, welcomeOpen: true, uploadsWithoutAsking: false) == .none)
}

@Test func nothingNewOffersNothing() {
    #expect(NewMusicCard.offer(fresh: 0, listingRead: true, welcomeOpen: false, uploadsWithoutAsking: false) == .none)
}

@Test func withoutAskingUploadsNow() {
    #expect(NewMusicCard.offer(fresh: 12, listingRead: true, welcomeOpen: false, uploadsWithoutAsking: true) == .uploadNow)
    #expect(NewMusicCard.offer(fresh: 12, listingRead: true, welcomeOpen: false, uploadsWithoutAsking: false) == .card)
}

// The check runs again whenever one of its facts changes, whichever arrives last.

private let facts = NewMusicCard.Facts(account: "a", mayRead: true, listing: 1, listingRead: true,
                                       welcomeOpen: false, ownTracks: 10)

@Test func theCheckRunsAgainWhenTheWallIsReadAfterThePhone() {
    let before = NewMusicCard.Facts(account: "a", mayRead: true, listing: 1, listingRead: false,
                                    welcomeOpen: false, ownTracks: 0)
    #expect(facts != before)
}

@Test func theCheckRunsAgainWhenTheWelcomeEnds() {
    let open = NewMusicCard.Facts(account: "a", mayRead: true, listing: 1, listingRead: true,
                                  welcomeOpen: true, ownTracks: 10)
    #expect(facts != open)
}

@Test func theCheckRunsAgainForEachReadOfThePhone() {
    let next = NewMusicCard.Facts(account: "a", mayRead: true, listing: 2, listingRead: true,
                                  welcomeOpen: false, ownTracks: 10)
    #expect(facts != next)
}

@Test func theCheckRunsAgainWhenTheCollectionChanges() {
    let more = NewMusicCard.Facts(account: "a", mayRead: true, listing: 1, listingRead: true,
                                  welcomeOpen: false, ownTracks: 11)
    #expect(facts != more)
}

@Test func theCheckRunsAgainWhenAccessOrTheAccountChanges() {
    #expect(facts != NewMusicCard.Facts(account: "a", mayRead: false, listing: 1, listingRead: true,
                                        welcomeOpen: false, ownTracks: 10))
    #expect(facts != NewMusicCard.Facts(account: "b", mayRead: true, listing: 1, listingRead: true,
                                        welcomeOpen: false, ownTracks: 10))
}
