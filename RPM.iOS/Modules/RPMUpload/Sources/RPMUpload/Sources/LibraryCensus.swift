import Foundation

/// What rpm reads from one song of the phone's music library.
public struct LibraryItem: Sendable, Equatable {
    public let persistentID: UInt64
    /// nil when the song is not on the phone, or when it is protected.
    public let assetURL: URL?
    /// The song is protected (Apple Music), so its audio cannot be read.
    public let isProtected: Bool
    /// The song is in the person's cloud library.
    public let isCloudItem: Bool
    public let albumPersistentID: UInt64
    public let facts: LibraryFacts

    public init(persistentID: UInt64, assetURL: URL?, isProtected: Bool, isCloudItem: Bool, albumPersistentID: UInt64,
                facts: LibraryFacts) {
        self.persistentID = persistentID
        self.assetURL = assetURL
        self.isProtected = isProtected
        self.isCloudItem = isCloudItem
        self.albumPersistentID = albumPersistentID
        self.facts = facts
    }

    /// The same song with a worked-out size (``SizeBook``).
    public func with(estimatedBytes: Int64) -> LibraryItem {
        var facts = facts
        facts.estimatedBytes = estimatedBytes
        return LibraryItem(persistentID: persistentID, assetURL: assetURL, isProtected: isProtected,
                           isCloudItem: isCloudItem, albumPersistentID: albumPersistentID, facts: facts)
    }

    /// The audio can be read: it is on the phone and not protected.
    public var isReadable: Bool { assetURL != nil && !isProtected }
    /// The song is in the cloud library and not downloaded. It can be uploaded once it is downloaded.
    public var isNotDownloaded: Bool { assetURL == nil && isCloudItem && !isProtected }
}

public struct LibraryCount: Sendable, Equatable {
    public let readable: Int
    public let protected: Int
    public let notDownloaded: Int
    /// The estimated size of the readable songs.
    public let estimatedBytes: Int64

    public init(readable: Int, protected: Int, notDownloaded: Int, estimatedBytes: Int64) {
        self.readable = readable
        self.protected = protected
        self.notDownloaded = notDownloaded
        self.estimatedBytes = estimatedBytes
    }
}

/// Counts the music library, and turns its readable songs into queued tracks.
public enum LibraryCensus {
    /// A song that is neither readable, protected nor in the cloud library is counted nowhere.
    public static func count(_ items: [LibraryItem]) -> LibraryCount {
        var readable = 0
        var protected = 0
        var notDownloaded = 0
        var bytes: Int64 = 0
        for item in items {
            if item.isProtected {
                protected += 1
            } else if item.isReadable {
                readable += 1
                bytes += max(0, item.facts.estimatedBytes)
            } else if item.isNotDownloaded {
                notDownloaded += 1
            }
        }
        return LibraryCount(readable: readable, protected: protected, notDownloaded: notDownloaded,
                            estimatedBytes: bytes)
    }

    /// The readable songs, in the library's order. The name is the title with the file's extension, or
    /// "item" as the library's own file name has it.
    public static func queued(_ items: [LibraryItem]) -> [QueuedTrack] {
        items.filter(\.isReadable).map { item in
            let title = UploadEngine.filled(item.facts.title) ?? "item"
            return QueuedTrack(origin: .library(persistentID: item.persistentID), name: title + item.facts.fileExtension,
                               facts: item.facts)
        }
    }
}
