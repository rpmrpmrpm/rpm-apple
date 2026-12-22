import Testing
import Foundation
import RPMKit
@testable import RPMLibrary

/// What the downloader does when the store answers a sign request with a live encode. It does not
/// download the file. It asks the store to make the rendition and shows the album as preparing. The
/// store in these tests always answers live, so no transfer starts.
@MainActor
@Suite("Downloading a rate the store has not made", .serialized)
struct AlbumDownloadsTests {
    /// A store that has made nothing at any rate.
    actor NothingMade {
        private(set) var signed: [(rpmId: String, kilobits: Int)] = []
        private(set) var asked: [(rpmIds: [String], kilobits: Int)] = []
        private var failing = 0

        func failNextAsk() { failing += 1 }

        func sign(_ rpmId: String, _ rate: AudioLadder.AskedRate) -> (url: URL, kilobits: Int, kind: StreamKind) {
            signed.append((rpmId, rate.kilobits))
            return (URL(string: "https://transcoder.invalid/live")!, rate.kilobits, .live)
        }

        func make(_ rpmIds: [String], _ kilobits: Int) throws {
            if failing > 0 {
                failing -= 1
                throw RPMError.refused(status: 400, reason: nil)
            }
            asked.append((rpmIds, kilobits))
        }
    }

    /// The rate the downloader reads, changeable by a test.
    @MainActor final class Setting { var kilobits = 320 }

    private let store = NothingMade()
    private let setting = Setting()
    private let book = DownloadBook(root: FileManager.default.temporaryDirectory
        .appendingPathComponent("rpm-downloads-\(UUID().uuidString)", isDirectory: true))

    private func downloads() -> AlbumDownloads {
        let store = self.store
        let setting = self.setting
        return AlbumDownloads(
            book: book, reach: NetworkReach(probe: Answers(answered: true)),
            sign: { try await store.sign($0, $1) },
            make: { try await store.make($0, $1) },
            rate: { setting.kilobits })
    }

    private func album(_ key: String, _ ids: [String]) -> CloudAlbum {
        CloudAlbum(key: key, album: key, artist: "Talk Talk",
                   tracks: ids.map { CloudTrack(rpmId: $0, title: $0, album: key) })
    }

    /// Waits for the pump that `download` starts by itself. A second pump would only join that one.
    private func until(_ done: @escaping () async -> Bool) async {
        for _ in 0..<200 {
            if await done() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func aLiveAnswerIsNotDownloadedAndTheStoreIsAskedToMakeIt() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2", "t3"]))
        await until { await !self.store.asked.isEmpty }

        let asked = await store.asked
        #expect(asked.count == 1)
        #expect(asked.first?.rpmIds == ["t1", "t2", "t3"])
        #expect(asked.first?.kilobits == 320)

        #expect(downloads.standing(of: "a")
            == .downloading(have: 0, of: 3, fraction: 0, preparing: true))

        // Every track signed once, and none again before its wait is up.
        await downloads.pump()
        #expect(await store.signed.count == 3)
        #expect(await store.asked.count == 1)
        #expect(book.held("t1") == nil)
    }

    /// The store starts the transcoder at most once every thirty seconds, and each run reads the want list
    /// once. Tracks that are added later wait for the five-minute schedule. So the whole album goes in the
    /// first ask, before the tracks are signed one at a time.
    @Test func theFirstLiveAnswerAsksForEveryTrackStillToCome() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2", "t3", "t4", "t5", "t6"]))
        await until { await self.store.signed.count == 6 }
        await downloads.pump()

        let asked = await store.asked
        #expect(asked.first?.rpmIds == ["t1", "t2", "t3", "t4", "t5", "t6"])
        #expect(asked.count == 1, "the tracks signed after the first ask were asked for again")
    }

    /// A linked file has no copy made by the cloud, so one in a format this phone does not decode
    /// can never be downloaded. It is left out of the album, so the album can be complete, and the
    /// rest of a linked album is asked for as it is.
    @Test func aLinkedTrackThatDoesNotDecodeHereIsLeftOutOfTheAlbum() async {
        let downloads = downloads()
        downloads.download(CloudAlbum(key: "l", album: "l", artist: "", tracks: [
            CloudTrack(rpmId: "l1", relativePath: "x/01.flac", source: .linked, provider: "dropbox"),
            CloudTrack(rpmId: "l2", relativePath: "x/02.wma", source: .linked, provider: "dropbox"),
        ]))
        await until { await !self.store.signed.isEmpty }

        #expect(book.count(of: "l")?.of == 1)
        let signed = await store.signed
        #expect(signed.map(\.rpmId) == ["l1"])
        #expect(signed.first?.kilobits == AudioLadder.original)
    }

    @Test func anAlbumWithNothingThisPhoneCanDownloadIsNotAskedFor() {
        let downloads = downloads()
        downloads.download(CloudAlbum(key: "w", album: "w", artist: "", tracks: [
            CloudTrack(rpmId: "w1", relativePath: "x/01.wma", source: .linked, provider: "onedrive"),
        ]))
        #expect(book.count(of: "w") == nil)
        #expect(downloads.standing(of: "w") == nil)
    }

    @Test func anAskThatFailedIsSentAgainOnTheNextPass() async {
        await store.failNextAsk()
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2"]))
        await until { await self.store.signed.count == 2 }
        await downloads.pump()

        let asked = await store.asked
        #expect(asked.count == 1)
        #expect(asked.first?.rpmIds == ["t1", "t2"])

        // Not signed again: the ask is what was lost, not the answer.
        #expect(await store.signed.count == 2)
    }

    @Test func removingAnAlbumThatIsPreparingEndsItsWait() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2"]))
        await until { await !self.store.asked.isEmpty }

        downloads.remove(["a"])
        #expect(downloads.standing(of: "a") == nil)

        await downloads.pump()
        #expect(await store.signed.count == 2)
        #expect(await store.asked.count == 1)
    }

    @Test func aChangeOfRateSignsAgainAtOnceAndAsksAtTheNewRate() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2"]))
        await until { await !self.store.asked.isEmpty }

        setting.kilobits = 256
        await downloads.pump()

        let signed = await store.signed
        #expect(signed.map(\.kilobits) == [320, 320, 256, 256])

        let asked = await store.asked
        #expect(asked.map(\.kilobits) == [320, 256])
        #expect(asked.last?.rpmIds == ["t1", "t2"])
    }

    /// The phone has no Ogg Vorbis decoder, so with the original as the setting an Ogg file is
    /// asked for as the store's 320 AAC copy. A FLAC on the same record is still the original.
    @Test func anOggOriginalIsAskedForAtTheTopLossyRate() async {
        setting.kilobits = AudioLadder.original
        let downloads = downloads()
        downloads.download(CloudAlbum(key: "s", album: "s", artist: "Satie", tracks: [
            CloudTrack(rpmId: "ogg", relativePath: "Satie/starter-gymnopedie.ogg", title: "ogg"),
            CloudTrack(rpmId: "flac", relativePath: "Satie/Gnossienne.flac", title: "flac"),
        ]))
        await until { await self.store.signed.count == 2 }

        let signed = await store.signed
        #expect(signed.first { $0.rpmId == "ogg" }?.kilobits == 320)
        #expect(signed.first { $0.rpmId == "flac" }?.kilobits == AudioLadder.original)

        // The ask for 320 copies is for the Ogg file only, not for the FLAC that is downloaded
        // as it is.
        await until { await self.store.asked.contains { $0.kilobits == 320 } }
        #expect(await store.asked.first { $0.kilobits == 320 }?.rpmIds == ["ogg"])
    }

    @Test func tryingAgainStartsTheWaitOver() async {
        let downloads = downloads()
        let record = album("a", ["t1"])
        downloads.download(record)
        await until { await !self.store.asked.isEmpty }

        downloads.download(record)
        await until { await self.store.asked.count == 2 }

        #expect(await store.signed.count == 2)
        #expect(await store.asked.count == 2)
    }

    /// Each track says where it stands, for the marks on the rows: the tracks of an album the
    /// store is still making are preparing, and a track nobody asked for is absent.
    @Test func eachTrackOfAnAlbumThatIsPreparingSaysSo() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1", "t2"]))
        await until { downloads.track("t1") == .preparing && downloads.track("t2") == .preparing }

        #expect(downloads.track("t1") == .preparing)
        #expect(downloads.track("t2") == .preparing)
        #expect(downloads.track("t9") == .absent)

        downloads.remove(["a"])
        #expect(downloads.track("t1") == .absent)
        #expect(downloads.coming.isEmpty)
    }

    // ── playlists ──

    private func playlist(_ id: String, _ ids: [String], missing: Int = 0,
                          shelf: CloudShelf = .own) -> PlaylistSet {
        PlaylistSet(id: id, name: id,
                    tracks: ids.map { CloudTrack(rpmId: $0, title: $0, album: "x") },
                    missing: missing, folder: [], stamp: 0, shelf: shelf, origin: .stored)
    }

    /// The tracks the book holds for a downloaded playlist, or nil when it is not downloaded.
    private func held(_ id: String) -> [String]? {
        book.albums.first { $0.key == DownloadBook.playlistKey(id) }?.tracks.map(\.rpmId)
    }

    /// A playlist is kept in its own order, each track once, and without the starter tracks,
    /// which are in the app already.
    @Test func aPlaylistIsKeptWithEachTrackOnceAndNoStarterTracks() {
        let starter = StarterTracks.prefix + "moonlight"
        let entry = AlbumDownloads.entry(for: playlist("p1", ["t2", starter, "t1", "t2"]))

        #expect(entry.key == DownloadBook.playlistKey("p1"))
        #expect(entry.tracks.map(\.rpmId) == ["t2", "t1"])
    }

    @Test func aPlaylistIsDownloadedUnderItsOwnKey() async {
        let downloads = downloads()
        downloads.download(playlist("p1", ["t1", "t2"]))
        await until { await !self.store.asked.isEmpty }

        #expect(await store.asked.first?.rpmIds == ["t1", "t2"])
        #expect(downloads.standing(of: DownloadBook.playlistKey("p1"))
            == .downloading(have: 0, of: 2, fraction: 0, preparing: true))
        #expect(downloads.list.map { $0.album.key } == [DownloadBook.playlistKey("p1")])
    }

    /// **Removing a playlist leaves the tracks an album still holds.** They stay wanted, so the
    /// album goes on downloading them.
    @Test func removingAPlaylistLeavesTheTracksOfADownloadedAlbum() async {
        let downloads = downloads()
        downloads.download(album("a", ["t1"]))
        downloads.download(playlist("p1", ["t1", "t2"]))

        downloads.remove([DownloadBook.playlistKey("p1")])

        #expect(downloads.standing(of: DownloadBook.playlistKey("p1")) == nil)
        #expect(downloads.standing(of: "a") != nil)
        #expect(book.isWanted("t1"))
        #expect(!book.isWanted("t2"))
    }

    /// A downloaded playlist follows its list: songs added are wanted, songs taken out are not.
    @Test func aDownloadedPlaylistFollowsItsList() {
        let downloads = downloads()
        downloads.download(playlist("p1", ["t1", "t2"]))

        downloads.follow([playlist("p1", ["t1", "t3"]), playlist("p2", ["t9"])])

        #expect(held("p1") == ["t1", "t3"])
        #expect(held("p2") == nil, "a list that was not downloaded is not started")
        #expect(!book.isWanted("t2"))
        #expect(book.isWanted("t3"))
    }

    /// **A list with songs this phone cannot resolve only gains songs.** They can be out of
    /// sight for a moment, while the listing is read again, and their files must stay.
    @Test func aListWithUnresolvedSongsOnlyGainsSongs() {
        let downloads = downloads()
        downloads.download(playlist("p1", ["t1", "t2"]))

        downloads.follow([playlist("p1", [], missing: 2)])
        #expect(held("p1") == ["t1", "t2"])

        downloads.follow([playlist("p1", ["t3"], missing: 2)])
        #expect(held("p1") == ["t3", "t1", "t2"])
    }

    /// Another account's list with the same id is not this account's download.
    @Test func anotherAccountsListIsNotFollowed() {
        let downloads = downloads()
        downloads.download(playlist("p1", ["t1"]))

        downloads.follow([playlist("p1", ["t5"], shelf: .of("u2"))])

        #expect(held("p1") == ["t1"])
    }

    // ── one song on its own ──

    private func song(_ id: String) -> CloudTrack {
        CloudTrack(rpmId: id, title: "Song \(id)", artist: "Talk Talk", album: "a")
    }

    /// A song is kept as an album of its one track, under its own key, named by its title and
    /// artist.
    @Test func aSongIsDownloadedUnderItsOwnKey() async {
        let downloads = downloads()
        downloads.download(song("t1"))
        await until { await !self.store.asked.isEmpty }

        let key = DownloadBook.songKey("t1")
        #expect(await store.asked.first?.rpmIds == ["t1"])
        #expect(downloads.standing(of: key)
            == .downloading(have: 0, of: 1, fraction: 0, preparing: true))
        #expect(downloads.isAlone("t1"))
        #expect(downloads.offer(for: "t1") == .stop)
        #expect(downloads.bundled.isEmpty, "a song on its own is no record's or list's")

        let row = downloads.list.first
        #expect(downloads.list.count == 1)
        #expect(row?.album.key == key)
        #expect(row?.album.album == "Song t1")
        #expect(row?.album.artist == "Talk Talk")
    }

    /// Removing the song ends its download, and the menu offers to download it again.
    @Test func removingASongEndsItsDownload() {
        let downloads = downloads()
        downloads.download(song("t1"))
        downloads.remove([DownloadBook.songKey("t1")])

        #expect(downloads.standing(of: DownloadBook.songKey("t1")) == nil)
        #expect(!book.isWanted("t1"))
        #expect(!downloads.isAlone("t1"))
        #expect(downloads.offer(for: "t1") == .download)
        #expect(downloads.list.isEmpty)
    }

    /// **A song in a downloaded record is that record's**: it is in ``AlbumDownloads/bundled``, its
    /// menu offers nothing, and removing the song's own download leaves the record wanting it.
    @Test func aSongOfADownloadedRecordIsTheRecords() {
        let downloads = downloads()
        downloads.download(song("t1"))
        downloads.download(album("a", ["t1", "t2"]))

        #expect(downloads.bundled == ["t1", "t2"])
        #expect(downloads.offer(for: "t1") == nil)
        #expect(downloads.offer(for: "t2") == nil)

        downloads.remove([DownloadBook.songKey("t1")])
        #expect(book.isWanted("t1"))

        downloads.remove(["a"])
        #expect(downloads.bundled.isEmpty)
        #expect(!book.isWanted("t1"))
    }

    /// A starter track is in the app already, and the cloud has nothing to download for it.
    @Test func aStarterTrackIsNotDownloaded() {
        let downloads = downloads()
        downloads.download(song(StarterTracks.prefix + "moonlight"))

        #expect(book.albums.isEmpty)
    }
}
