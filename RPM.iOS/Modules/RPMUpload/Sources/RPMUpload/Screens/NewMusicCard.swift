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
