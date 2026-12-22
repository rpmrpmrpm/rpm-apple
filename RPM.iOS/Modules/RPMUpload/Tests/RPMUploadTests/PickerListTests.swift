import Foundation
import Testing
import RPMKit
import RPMLibrary
@testable import RPMUpload

// The picker's list of the music library: albums, songs and playlists, what starts ticked, and the footer.

private func item(_ id: UInt64, album: UInt64 = 1, albumTitle: String = "The Book of Secrets",
                  artist: String = "Loreena McKennitt", title: String? = nil, track: Int? = nil, bytes: Int64 = 100,
                  protected: Bool = false, notDownloaded: Bool = false) -> LibraryItem {
    let facts = LibraryFacts(title: title ?? "Song \(id)", artist: artist, albumArtist: artist, album: albumTitle,
                             genre: nil, composer: nil, trackNumber: track ?? Int(id), trackCount: 0, discNumber: 0,
                             discCount: 0, year: 0, explicit: false, duration: 200, plays: 0, lastPlayedAt: 0,
                             addedAt: 0, fileExtension: ".m4a", estimatedBytes: bytes)
    let readable = !protected && !notDownloaded
    return LibraryItem(persistentID: id, assetURL: readable ? URL(string: "ipod-library://item/item.m4a?id=\(id)") : nil,
                       isProtected: protected, isCloudItem: notDownloaded, albumPersistentID: album, facts: facts)
}

private func wallAlbum(_ titles: [String], album: String = "The Book of Secrets",
                       artist: String = "Loreena McKennitt") -> CloudAlbum {
    CloudAlbum(key: "k-\(album)", album: album, artist: artist,
               tracks: titles.enumerated().map { CloudTrack(rpmId: "r\($0.offset)", sha256: "", title: $0.element,
                                                            artist: artist, album: album) })
}

/// The collection's albums, with no playlists.
private func heldAlbums(_ own: [CloudAlbum]) -> HeldMusic {
    HeldMusic(own, playlists: [], label: "iPhone")
}

private func playlist(_ id: String, _ name: String) -> LibraryPlaylist {
    LibraryPlaylist(sourceId: id, name: name, items: [])
}

@Test func albumsGroupByTheLibrarysAlbumIdInTrackOrder() {
    let list = PickerList(items: [item(3, track: 2), item(1, track: 1), item(9, album: 2, albumTitle: "Arrival", artist: "ABBA")],
                          playlists: [], held: nil)

    #expect(list.albums.map(\.title) == ["Arrival", "The Book of Secrets"])
    #expect(list.albums[1].tracks.map(\.persistentID) == [1, 3])
    #expect(list.albums[1].artist == "Loreena McKennitt")
}

@Test func anAlbumTheCollectionHoldsStartsUnticked() {
    let items = [item(1, title: "Prologue"), item(2, title: "The Mummers' Dance"), item(5, album: 2, albumTitle: "Arrival", artist: "ABBA")]
    let held = heldAlbums([wallAlbum(["Prologue", "The Mummers' Dance", "Skellig"])])

    let list = PickerList(items: items, playlists: [], held: held)

    #expect(list.albums.first { $0.title == "The Book of Secrets" }?.alreadyHeld == true)
    #expect(list.startTicks() == ["library:5"])
}

@Test func anAlbumWithOneMoreTrackIsNotHeld() {
    let items = [item(1, title: "Prologue"), item(2, title: "Night Ride Home")]
    let list = PickerList(items: items, playlists: [], held: heldAlbums([wallAlbum(["Prologue"])]))

    #expect(list.albums.first?.alreadyHeld == false)
    #expect(list.startTicks() == ["library:1", "library:2"])
}

@Test func titlesAndNamesCompareWithoutCaseOrSpaces() {
    let items = [item(1, title: "prologue ")]
    let list = PickerList(items: items, playlists: [],
                          held: heldAlbums([wallAlbum(["Prologue"], album: "THE BOOK OF SECRETS", artist: " loreena mckennitt")]))

    #expect(list.albums.first?.alreadyHeld == true)
}

@Test func noListingMarksNothing() {
    let list = PickerList(items: [item(1)], playlists: [], held: nil)

    #expect(list.albums.first?.alreadyHeld == false)
    #expect(list.startTicks() == ["library:1"])
}

@Test func starterRecordsAreNotHeld() {
    let starter = StarterTracks.albums[0]
    let items = starter.tracks.enumerated().map {
        item(UInt64($0.offset + 1), albumTitle: starter.album, artist: starter.artist, title: $0.element.title)
    }

    let list = PickerList(items: items, playlists: [], held: heldAlbums(StarterTracks.albums))

    #expect(list.albums.first?.alreadyHeld == false)
}

@Test func aSongTheCollectionHoldsIsMarked() {
    let items = [item(1, title: "Prologue"), item(2, title: "Skellig"), item(5, album: 2, albumTitle: "Arrival", artist: "ABBA", title: "Prologue")]
    let list = PickerList(items: items, playlists: [], held: heldAlbums([wallAlbum(["prologue "])]))

    #expect(list.heldSongs == [1])
}

@Test func aPlaylistTheAccountHasUnderItsNameOrWithTheLabelIsMarked() {
    let lists = [playlist("a", "Road trip"), playlist("b", "Gym"), playlist("c", "Calm"), playlist("d", "Night")]
    let held = HeldMusic([], playlists: ["road trip ", "Calm (iPhone)", "Night (iPad)"], label: "iPhone")

    let list = PickerList(items: [], playlists: lists, held: held)

    #expect(list.heldPlaylists == ["a", "c"])
}

@Test func noListingMarksNoSongOrPlaylist() {
    let list = PickerList(items: [item(1)], playlists: [playlist("a", "Road trip")], held: nil)

    #expect(list.heldSongs.isEmpty)
    #expect(list.heldPlaylists.isEmpty)
}

@Test func unreadableSongsAreLeftOutAndCounted() {
    let list = PickerList(items: [item(1), item(2, protected: true), item(3, notDownloaded: true)], playlists: [], held: nil)

    #expect(list.songs.map(\.persistentID) == [1])
    #expect(list.albums.first?.tracks.map(\.persistentID) == [1])
    #expect(list.cannot == LibraryCount(readable: 1, protected: 1, notDownloaded: 1, estimatedBytes: 100))
}

@Test func theFooterCountsTracksAndWholeAlbums() {
    let items = [item(1, bytes: 1_000_000), item(2, bytes: 1_000_000), item(5, album: 2, albumTitle: "Arrival", bytes: 500_000)]
    let list = PickerList(items: items, playlists: [], held: nil)

    let footer = list.footer(tracks: ["library:1", "library:5"], playlists: [])

    #expect(footer.tracks == Loc.get("Upload_TracksSize", "2", SizeText.of(1_500_000)))
    #expect(footer.albums == Loc.get("Upload_AlbumsPickedOne"))
}

@Test func theFooterUsesTheOneKeys() {
    let list = PickerList(items: [item(1, bytes: 300)], playlists: [], held: nil)

    let footer = list.footer(tracks: ["library:1"], playlists: [])

    #expect(footer.tracks == Loc.get("Upload_TracksSizeOne", SizeText.of(300)))
    #expect(footer.albums == Loc.get("Upload_AlbumsPickedOne"))
}

@Test func theCannotLineNamesBothCounts() {
    let both = PickerList(items: [item(1), item(2, protected: true), item(3, notDownloaded: true), item(4, notDownloaded: true)],
                          playlists: [], held: nil)
    #expect(both.cannotLine == Loc.get("Upload_CannotCount", "3", "1", "2"))

    let protectedOnly = PickerList(items: [item(1), item(2, protected: true)], playlists: [], held: nil)
    #expect(protectedOnly.cannotLine == Loc.get("Upload_ProtectedCountOne"))

    #expect(PickerList(items: [item(1)], playlists: [], held: nil).cannotLine == nil)
}

@Test func aTickedPlaylistBringsItsReadableTracks() {
    let items = [item(1), item(2), item(3, protected: true), item(4)]
    let mix = LibraryPlaylist(sourceId: "p1", name: "Mix", items: [2, 3, 2, 1])
    let list = PickerList(items: items, playlists: [mix], held: nil)

    let queued = list.queued(tracks: ["library:4"], playlists: ["p1"])
    let lists = list.queuedPlaylists(["p1"])

    #expect(Set(queued.map(\.id)) == ["library:1", "library:2", "library:4"])
    #expect(lists == [QueuedPlaylist(sourceId: "p1", name: "Mix", folder: [], members: ["library:2", "library:2", "library:1"],
                                     playlistId: nil, entries: [])])
    #expect(list.footer(tracks: ["library:4"], playlists: ["p1"]).tracks == Loc.get("Upload_TracksSize", "3", SizeText.of(300)))
}

// The picker keeps the person's ticks when the library changes while it is open, and builds a new list.
// A tick of a song that left the library must not be counted or uploaded.
@Test func aTickOfASongThatLeftTheLibraryIsNotCountedOrUploaded() {
    let after = PickerList(items: [item(1), item(2)], playlists: [], held: nil)

    let ticks: Set<String> = ["library:1", "library:3"]

    #expect(after.queued(tracks: ticks, playlists: []).map(\.id) == ["library:1"])
    #expect(after.footer(tracks: ticks, playlists: []).tracks == Loc.get("Upload_TracksSizeOne", SizeText.of(100)))
}
