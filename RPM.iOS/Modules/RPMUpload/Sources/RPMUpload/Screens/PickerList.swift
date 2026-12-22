import Foundation
import RPMKit
import RPMLibrary

/// A playlist of the music library, as the picker's Playlists tab lists it.
public struct LibraryPlaylist: Sendable, Equatable {
    public let sourceId: String
    public let name: String
    /// The songs' persistent ids, in the playlist's order, with repeats.
    public let items: [UInt64]

    public init(sourceId: String, name: String, items: [UInt64]) {
        self.sourceId = sourceId
        self.name = name
        self.items = items
    }
}

/// An album of the music library, with its readable songs.
public struct PickerAlbum: Sendable, Equatable, Identifiable {
    /// The library's album persistent id.
    public let id: UInt64
    public let title: String
    /// The album artist, else the artist.
    public let artist: String
    /// The readable songs, by disc and track number.
    public let tracks: [LibraryItem]
    /// The collection has this album already, so it starts unticked.
    public let alreadyHeld: Bool

    /// The queued-track ids of its songs.
    public var trackIds: [String] { tracks.map { QueuedTrack.id(for: .library(persistentID: $0.persistentID)) } }
}

/// What the own collection holds, to mark the library's albums, songs and playlists that are in it already.
public struct HeldMusic: Sendable {
    /// The album's record key (`Release.of`) to the sets of track titles of the wall's albums with that key.
    private let titles: [String: [Set<String>]]
    /// The account's playlist names, lowercased and trimmed.
    private let playlists: Set<String>
    /// The label the upload puts in brackets after a playlist name the account already uses.
    private let label: String

    /// - Parameters:
    ///   - own: the own shelf as read. Starter records are not the person's music and are left out.
    ///   - playlists: the names of the account's playlists.
    ///   - label: the label in brackets that the upload adds to a name that is taken (`Upload_PlaylistLabel`).
    public init(_ own: [CloudAlbum], playlists: [String], label: String) {
        var titles: [String: [Set<String>]] = [:]
        for album in own where !StarterTracks.isStarter(album) {
            guard let key = Release.of(albumArtist: album.artist, artist: album.artist, album: album.album) else { continue }
            titles[key, default: []].append(Set(album.tracks.map { Self.title($0.title) }))
        }
        self.titles = titles
        self.playlists = Set(playlists.map(Self.name))
        self.label = label
    }

    /// Whether the account has a playlist with this name, or with this name and the label in brackets,
    /// as the upload names it when the name is taken. The tracks are not compared: the library's songs
    /// have no rpm ids before they are uploaded.
    public func holdsPlaylist(named name: String) -> Bool {
        playlists.contains(Self.name(name)) || playlists.contains(Self.name("\(name) (\(label))"))
    }

    private static func name(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Whether the collection has an album with the same album artist (else artist) and album, holding
    /// every one of these titles. Names compare without regard to case and surrounding spaces.
    public func holds(albumArtist: String?, artist: String?, album: String?, titles wanted: [String?]) -> Bool {
        guard !wanted.isEmpty, let key = Release.of(albumArtist: albumArtist, artist: artist, album: album),
              let held = titles[key] else { return false }
        let names = wanted.map(Self.title)
        return held.contains { set in names.allSatisfy(set.contains) }
    }

    private static func title(_ title: String?) -> String {
        (ExplicitMark.split(title).title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The picker's list of the music library: its albums, songs and playlists, what starts ticked, and the
/// footer. Ticks are queued-track ids for songs and albums, and source ids for playlists.
public struct PickerList: Sendable {
    public let albums: [PickerAlbum]
    /// The readable songs, by title.
    public let songs: [LibraryItem]
    public let playlists: [LibraryPlaylist]
    /// The persistent ids of the songs the collection holds: same album artist (else artist), album and title.
    public let heldSongs: Set<UInt64>
    /// The source ids of the playlists the account has under the same name.
    public let heldPlaylists: Set<String>
    /// Every song counted: readable, protected, not downloaded.
    public let cannot: LibraryCount
    private let byId: [UInt64: LibraryItem]

    /// `held` is nil while the own listing has not been read: then nothing is marked as held.
    public init(items: [LibraryItem], playlists: [LibraryPlaylist], held: HeldMusic?) {
        let readable = items.filter(\.isReadable)
        var groups: [UInt64: [LibraryItem]] = [:]
        for item in readable { groups[item.albumPersistentID, default: []].append(item) }
        albums = groups.map { id, songs in
            let tracks = songs.sorted { ($0.facts.discNumber, $0.facts.trackNumber) < ($1.facts.discNumber, $1.facts.trackNumber) }
            let first = tracks[0].facts
            let owner = (first.albumArtist?.trimmingCharacters(in: .whitespaces).isEmpty == false ? first.albumArtist : first.artist) ?? ""
            let alreadyHeld = held?.holds(albumArtist: first.albumArtist, artist: first.artist, album: first.album,
                                          titles: tracks.map(\.facts.title)) ?? false
            return PickerAlbum(id: id, title: first.album ?? "", artist: owner, tracks: tracks, alreadyHeld: alreadyHeld)
        }.sorted { Self.before($0.title, $1.title, then: $0.artist, $1.artist) }
        songs = readable.sorted { Self.before($0.facts.title ?? "", $1.facts.title ?? "", then: "", "") }
        self.playlists = playlists
        heldSongs = held.map { held in
            Set(readable.filter {
                held.holds(albumArtist: $0.facts.albumArtist, artist: $0.facts.artist, album: $0.facts.album,
                           titles: [$0.facts.title])
            }.map(\.persistentID))
        } ?? []
        heldPlaylists = held.map { held in Set(playlists.filter { held.holdsPlaylist(named: $0.name) }.map(\.sourceId)) } ?? []
        cannot = LibraryCensus.count(items)
        byId = Dictionary(readable.map { ($0.persistentID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Every song of every album the collection does not hold.
    public func startTicks() -> Set<String> {
        Set(albums.filter { !$0.alreadyHeld }.flatMap(\.trackIds))
    }

    /// The songs to upload: those ticked, and the readable songs of the playlists ticked, in the
    /// library's order. Their sizes are those of the items the list was made with.
    public func queued(tracks: Set<String>, playlists ticked: Set<String>) -> [QueuedTrack] {
        let ids = picked(tracks: tracks, playlists: ticked)
        return LibraryCensus.queued(songs.filter { ids.contains($0.persistentID) })
    }

    /// The playlists ticked, each with its readable songs in its order.
    public func queuedPlaylists(_ ticked: Set<String>) -> [QueuedPlaylist] {
        playlists.filter { ticked.contains($0.sourceId) }.map { list in
            QueuedPlaylist(sourceId: list.sourceId, name: list.name, folder: [],
                           members: list.items.filter { byId[$0] != nil }.map { QueuedTrack.id(for: .library(persistentID: $0)) },
                           playlistId: nil, entries: [])
        }
    }

    /// "214 tracks (1.1 GB)" and "19 albums picked". An album counts as picked when all its songs are.
    public func footer(tracks: Set<String>, playlists ticked: Set<String>) -> (tracks: String, albums: String) {
        let ids = picked(tracks: tracks, playlists: ticked)
        let bytes = ids.reduce(Int64(0)) { $0 + max(0, byId[$1]?.facts.estimatedBytes ?? 0) }
        let size = SizeText.of(bytes)
        let trackLine = ids.count == 1 ? Loc.get("Upload_TracksSizeOne", size)
            : Loc.get("Upload_TracksSize", ids.count.formatted(), size)
        let whole = albums.filter { album in album.tracks.allSatisfy { ids.contains($0.persistentID) } }.count
        let albumLine = whole == 1 ? Loc.get("Upload_AlbumsPickedOne") : Loc.get("Upload_AlbumsPicked", whole.formatted())
        return (trackLine, albumLine)
    }

    /// Why some songs are not in the list, or nil when all are.
    public var cannotLine: String? {
        let (protected, missing) = (cannot.protected, cannot.notDownloaded)
        switch (protected > 0, missing > 0) {
        case (true, true):
            return Loc.get("Upload_CannotCount", (protected + missing).formatted(), protected.formatted(), missing.formatted())
        case (true, false):
            return protected == 1 ? Loc.get("Upload_ProtectedCountOne") : Loc.get("Upload_ProtectedCount", protected.formatted())
        case (false, true):
            return missing == 1 ? Loc.get("Upload_NotDownloadedCountOne")
                : Loc.get("Upload_NotDownloadedCount", missing.formatted())
        case (false, false):
            return nil
        }
    }

    private func picked(tracks: Set<String>, playlists ticked: Set<String>) -> Set<UInt64> {
        var ids = Set(byId.keys.filter { tracks.contains(QueuedTrack.id(for: .library(persistentID: $0))) })
        for list in playlists where ticked.contains(list.sourceId) {
            ids.formUnion(list.items.filter { byId[$0] != nil })
        }
        return ids
    }

    private static func before(_ a: String, _ b: String, then c: String, _ d: String) -> Bool {
        switch a.localizedStandardCompare(b) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: c.localizedStandardCompare(d) == .orderedAscending
        }
    }
}
