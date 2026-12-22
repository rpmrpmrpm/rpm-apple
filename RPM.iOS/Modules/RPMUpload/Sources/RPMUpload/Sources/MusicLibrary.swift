#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer

/// MediaPlayer gave no answer for the music library (no access, for example). This is not an empty library.
public struct MusicLibraryUnreadable: Error {}

/// The phone's music library: its songs, its playlists, and when it changes.
public final class MusicLibrary: Sendable {
    public init() {}

    public static var authorised: Bool { MPMediaLibrary.authorizationStatus() == .authorized }

    public static func requestAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    /// Every song, read off the main thread: a large library takes seconds.
    public func items() async throws -> [LibraryItem] {
        try await Task.detached(priority: .userInitiated) {
            guard let items = MPMediaQuery.songs().items else { throw MusicLibraryUnreadable() }
            return items.map(LibraryItem.init(_:))
        }.value
    }

    /// The person's playlists, without Genius lists, each with the queued tracks it holds in its order.
    /// A playlist that holds none of them is left out. MediaPlayer gives no folders, so every playlist
    /// is at the top.
    public func playlists(of queued: Set<String>) async throws -> [QueuedPlaylist] {
        try await Task.detached(priority: .userInitiated) {
            guard let collections = MPMediaQuery.playlists().collections else { throw MusicLibraryUnreadable() }
            let lists = collections.compactMap { $0 as? MPMediaPlaylist }
            return lists.compactMap { list -> QueuedPlaylist? in
                guard !list.playlistAttributes.contains(.genius) else { return nil }
                let members = list.items.map { QueuedTrack.id(for: .library(persistentID: $0.persistentID)) }
                    .filter { queued.contains($0) }
                guard !members.isEmpty else { return nil }
                return QueuedPlaylist(sourceId: String(list.persistentID), name: list.name ?? "", folder: [],
                                      members: members, playlistId: nil, entries: [])
            }
        }.value
    }

    /// The person's playlists, without Genius lists, for the picker's Playlists tab.
    public func libraryPlaylists() async throws -> [LibraryPlaylist] {
        try await Task.detached(priority: .userInitiated) {
            guard let collections = MPMediaQuery.playlists().collections else { throw MusicLibraryUnreadable() }
            return collections.compactMap { $0 as? MPMediaPlaylist }
                .filter { !$0.playlistAttributes.contains(.genius) }
                .map { LibraryPlaylist(sourceId: String($0.persistentID), name: $0.name ?? "",
                                       items: $0.items.map(\.persistentID)) }
        }.value
    }

    /// A running total of the readable songs' estimated sizes, one song at a time.
    public func estimatedBytes(_ items: [LibraryItem]) -> AsyncStream<Int64> {
        AsyncStream { continuation in
            let task = Task {
                var total: Int64 = 0
                for item in items where item.isReadable {
                    if Task.isCancelled { break }
                    total += await Self.estimatedBytes(of: item)
                    continuation.yield(total)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The audio track's estimated data rate times the duration, or 0 when AVFoundation cannot say.
    public static func estimatedBytes(of item: LibraryItem) async -> Int64 {
        guard let url = item.assetURL else { return 0 }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let rate = try? await track.load(.estimatedDataRate),
              let duration = try? await asset.load(.duration), duration.isNumeric
        else { return 0 }
        return Int64(Double(rate) * duration.seconds / 8)
    }

    /// One element each time the library changes.
    public var changes: AsyncStream<Void> {
        AsyncStream { continuation in
            MPMediaLibrary.default().beginGeneratingLibraryChangeNotifications()
            let observer = Observer(NotificationCenter.default.addObserver(
                forName: .MPMediaLibraryDidChange, object: nil, queue: nil) { _ in continuation.yield() })
            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(observer.token)
                MPMediaLibrary.default().endGeneratingLibraryChangeNotifications()
            }
        }
    }

    /// The notification token, which is only removed again.
    private final class Observer: @unchecked Sendable {
        let token: any NSObjectProtocol
        init(_ token: any NSObjectProtocol) { self.token = token }
    }
}

extension LibraryItem {
    init(_ media: MPMediaItem) {
        let url = media.assetURL
        let facts = LibraryFacts(
            title: media.title, artist: media.artist, albumArtist: media.albumArtist, album: media.albumTitle,
            genre: media.genre, composer: media.composer, trackNumber: media.albumTrackNumber,
            trackCount: media.albumTrackCount, discNumber: media.discNumber, discCount: media.discCount,
            year: media.releaseDate.map { Calendar(identifier: .gregorian).component(.year, from: $0) } ?? 0,
            explicit: media.isExplicitItem, duration: media.playbackDuration, plays: media.playCount,
            lastPlayedAt: media.lastPlayedDate.map { Int64($0.timeIntervalSince1970) } ?? 0,
            addedAt: Int64(media.dateAdded.timeIntervalSince1970),
            fileExtension: url.map { "." + $0.pathExtension.lowercased() } ?? "", estimatedBytes: 0)
        self.init(persistentID: media.persistentID, assetURL: url, isProtected: media.hasProtectedAsset,
                  isCloudItem: media.isCloudItem, albumPersistentID: media.albumPersistentID, facts: facts)
    }
}
#endif
