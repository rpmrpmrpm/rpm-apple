import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// What the music library holds that can be uploaded, and which of it is new since rpm last asked.

func libraryItem(_ id: UInt64, asset: Bool = true, protected: Bool = false, cloud: Bool = false, bytes: Int64 = 100,
                 title: String? = "Song") -> LibraryItem {
    let facts = LibraryFacts(title: title, artist: "ABBA", albumArtist: "ABBA", album: "Arrival", genre: nil,
                             composer: nil, trackNumber: Int(id), trackCount: 0, discNumber: 0, discCount: 0, year: 0,
                             explicit: false, duration: 200, plays: 0, lastPlayedAt: 0, addedAt: 0,
                             fileExtension: ".m4a", estimatedBytes: bytes)
    return LibraryItem(persistentID: id, assetURL: asset ? URL(string: "ipod-library://item/item.m4a?id=\(id)") : nil,
                       isProtected: protected, isCloudItem: cloud, albumPersistentID: 7, facts: facts)
}

@Test func countsReadableProtectedAndNotDownloadedApart() {
    let count = LibraryCensus.count([
        libraryItem(1), libraryItem(2, bytes: 50), libraryItem(3, protected: true),
        libraryItem(4, asset: false, protected: true, cloud: true), libraryItem(5, asset: false, cloud: true),
        libraryItem(6, asset: false),
    ])

    #expect(count == LibraryCount(readable: 2, protected: 2, notDownloaded: 1, estimatedBytes: 150))
}

@Test func queuesOnlyReadableItemsWithTheirFacts() {
    let items = [libraryItem(1, title: "SOS"), libraryItem(2, title: nil), libraryItem(3, protected: true),
                 libraryItem(5, asset: false, cloud: true)]

    let queued = LibraryCensus.queued(items)

    #expect(queued.map(\.id) == ["library:1", "library:2"])
    #expect(queued.map(\.origin) == [.library(persistentID: 1), .library(persistentID: 2)])
    #expect(queued.map(\.facts) == [items[0].facts, items[1].facts])
    #expect(queued.map(\.name) == ["SOS.m4a", "item.m4a"])
    #expect(queued.allSatisfy { $0.state == .waiting && $0.rpmId == nil })
}
