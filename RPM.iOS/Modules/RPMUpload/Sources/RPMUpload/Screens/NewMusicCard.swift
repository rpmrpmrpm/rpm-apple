import Foundation
import RPMKit

/// The card that offers music that arrived on the phone (`NewMusic`).
public enum NewMusicCard {
    public enum Offer: Sendable, Equatable {
        case none
        case card
        /// The person turned on "Upload new music without asking".
        case uploadNow
    }

    public struct Text: Sendable, Equatable {
        /// "12 new tracks on this phone".
        public let title: String
        /// "Discovery, Daft Punk, and 2 more albums (96 MB)".
        public let line: String
        /// The album persistent ids of up to three covers.
        public let covers: [UInt64]
    }

    /// What the app's new-music check reads. The app runs the check again whenever these change, so
    /// the card does not depend on which of them arrives last: a read of the phone's library, the own
    /// collection read onto the wall, or the end of the welcome.
    ///
    /// "Upload new music without asking" is left out on purpose. Turning it on from the card must not
    /// upload the card's songs at once; the next check uses it.
    public struct Facts: Hashable, Sendable {
        public let account: String?
        /// Whether the music library may be read.
        public let mayRead: Bool
        /// Raised by each read of the phone's library that answered (`PhoneMusic.listing`).
        public let listing: Int
        /// Whether the own collection is on the wall and read.
        public let listingRead: Bool
        public let welcomeOpen: Bool
        /// The number of tracks in the own collection. The songs the account holds come from it.
        public let ownTracks: Int

        public init(account: String?, mayRead: Bool, listing: Int, listingRead: Bool, welcomeOpen: Bool,
                    ownTracks: Int) {
            self.account = account
            self.mayRead = mayRead
            self.listing = listing
            self.listingRead = listingRead
            self.welcomeOpen = welcomeOpen
            self.ownTracks = ownTracks
        }
    }

    /// Whether to offer `fresh` new songs. Nothing is offered while the own listing has not been read,
    /// because every song would look new, nor while the welcome is open, which asks itself.
    public static func offer(fresh: Int, listingRead: Bool, welcomeOpen: Bool, uploadsWithoutAsking: Bool) -> Offer {
        guard fresh > 0, listingRead, !welcomeOpen else { return .none }
        return uploadsWithoutAsking ? .uploadNow : .card
    }

    public static func text(_ fresh: [LibraryItem], bytes: Int64) -> Text {
        var order: [UInt64] = []
        for item in fresh where !order.contains(item.albumPersistentID) { order.append(item.albumPersistentID) }
        let title = fresh.count == 1 ? Loc.get("Upload_NewTracksOne") : Loc.get("Upload_NewTracks", fresh.count.formatted())
        let size = SizeText.of(bytes)
        guard let firstAlbum = order.first, let first = fresh.first(where: { $0.albumPersistentID == firstAlbum })?.facts
        else { return Text(title: title, line: size, covers: []) }
        let album = first.album ?? ""
        let artist = (first.albumArtist?.isEmpty == false ? first.albumArtist : first.artist) ?? ""
        let more = order.count - 1
        let line = more == 0 ? Loc.get("Upload_NewOneAlbum", album, artist, size)
            : more == 1 ? Loc.get("Upload_NewMoreAlbumsOne", album, artist, size)
            : Loc.get("Upload_NewMoreAlbums", album, artist, more.formatted(), size)
        return Text(title: title, line: line, covers: Array(order.prefix(3)))
    }
}
