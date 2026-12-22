import Foundation
import Testing
import RPMKit
@testable import RPMUpload

private func seenFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("seen-\(UUID().uuidString)")
}

private let empty = Holdings(tracks: [])

@Test func freshIsWhatWasNotSeenAndIsNotInTheCloud() {
    let music = NewMusic(folder: seenFolder(), account: "acc-1")
    // Fernando is track 2 on the phone (libraryItem numbers tracks by their id) and in the cloud.
    let holdings = Holdings(tracks: [stored("cloud", track: 2, title: "Fernando")])
    music.noteSeen([libraryItem(5)])

    let fresh = music.fresh(in: [libraryItem(1, title: "SOS"), libraryItem(2, title: "Fernando"),
                                 libraryItem(3, protected: true), libraryItem(4, asset: false, cloud: true),
                                 libraryItem(5)],
                            holdings: holdings)

    #expect(fresh.map(\.persistentID) == [1])
}

@Test func notNowKeepsThemFromAskingAgain() {
    let folder = seenFolder()
    let music = NewMusic(folder: folder, account: "acc-1")
    let items = [libraryItem(1), libraryItem(2)]
    #expect(music.fresh(in: items, holdings: empty).count == 2)

    music.noteSeen(items)

    #expect(music.fresh(in: items, holdings: empty).isEmpty)
    #expect(NewMusic(folder: folder, account: "acc-1").fresh(in: items, holdings: empty).isEmpty)
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("uploads/acc-1.seen.json").path))
}

@Test func aSongDownloadedSinceCountsAsNew() {
    let music = NewMusic(folder: seenFolder(), account: "acc-1")
    music.noteSeen([libraryItem(1, asset: false, cloud: true)])

    #expect(music.fresh(in: [libraryItem(1)], holdings: empty).map(\.persistentID) == [1])
}

@Test func eachAccountHasItsOwnSeenSet() {
    let folder = seenFolder()
    NewMusic(folder: folder, account: "acc-1").noteSeen([libraryItem(1)])

    #expect(NewMusic(folder: folder, account: "acc-2").fresh(in: [libraryItem(1)], holdings: empty).count == 1)
    #expect(NewMusic(folder: folder, account: "acc-1").fresh(in: [libraryItem(1)], holdings: empty).isEmpty)
}
