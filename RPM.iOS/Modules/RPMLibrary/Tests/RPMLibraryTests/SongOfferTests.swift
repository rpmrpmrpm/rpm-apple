import Testing
@testable import RPMLibrary

/// What a song's long-press menu offers for its download. The Android phone's `SongOfferTest`
/// checks the same.
@MainActor
@Suite("The download item of a song's menu")
struct SongOfferTests {
    private let downloading = AlbumDownloads.Standing.downloading(have: 0, of: 1, fraction: 0.4,
                                                                  preparing: false)

    @Test func aSongNotOnThePhoneOffersADownload() {
        #expect(SongOffer.of(own: nil, bundled: false) == .download)
    }

    @Test func aSongOnItsWayOffersToStop() {
        #expect(SongOffer.of(own: downloading, bundled: false) == .stop)
        #expect(SongOffer.of(own: .downloading(have: 0, of: 1, fraction: 0, preparing: true),
                             bundled: false) == .stop)
    }

    @Test func aSongOnThePhoneOffersToRemoveIt() {
        #expect(SongOffer.of(own: .onPhone, bundled: false) == .remove)
    }

    /// A download that is stuck is tried again with the same item that started it.
    @Test func aStuckSongOffersToTryAgain() {
        #expect(SongOffer.of(own: .stuck(have: 0, of: 1), bundled: false) == .download)
    }

    /// **A song of a downloaded record or playlist has no item**, whether or not it also has its
    /// own download. Its file belongs to the record or the list as a whole; see ``SongOffer``.
    @Test func aSongThatARecordOrPlaylistHoldsOffersNothing() {
        for own: AlbumDownloads.Standing? in [nil, downloading, .onPhone, .stuck(have: 0, of: 1)] {
            #expect(SongOffer.of(own: own, bundled: true) == nil)
        }
    }
}
