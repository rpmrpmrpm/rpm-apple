import CryptoKit
import Foundation
import RPMKit

/// A picked file, as a security-scoped bookmark: the file's own, or a picked folder's with the path of
/// the file under it.
public struct FileBookmark: Codable, Sendable, Equatable {
    public let data: Data
    /// The path under the folder, or nil when the bookmark is the file's own.
    public let child: String?

    public init(data: Data, child: String?) {
        self.data = data
        self.child = child
    }
}

/// Where a queued track's audio comes from.
public enum TrackOrigin: Codable, Sendable, Equatable {
    /// A song in the phone's music library.
    case library(persistentID: UInt64)
    /// A file picked from Files.
    case file(FileBookmark)
}

/// A track the run has finished with: uploaded, or found already in the account.
public struct DoneTrack: Codable, Sendable, Equatable {
    public let rpmId: String
    public let sha256: String
    /// True when the account already held it and nothing was uploaded.
    public let known: Bool
    /// The stored copy, so a later track with the same audio finds it.
    public let copy: StoredCopy
    public let song: SongKey?
    /// Whether the track's play count from the music library has been sent.
    public var playsSent: Bool

    public init(rpmId: String, sha256: String, known: Bool, copy: StoredCopy, song: SongKey?, playsSent: Bool) {
        self.rpmId = rpmId
        self.sha256 = sha256
        self.known = known
        self.copy = copy
        self.song = song
        self.playsSent = playsSent
    }
}

public enum TrackState: Codable, Sendable, Equatable {
    case waiting
    case done(DoneTrack)
    /// `reason` is a strings key. A permanent failure is not tried again.
    case failed(reason: String, permanent: Bool)
}

public struct QueuedTrack: Codable, Sendable, Equatable, Identifiable {
    /// "library:<persistentID>", or "file:" and the SHA-256 of the bookmark and the path under it, so the
    /// same song or file added twice is one track.
    public let id: String
    public let origin: TrackOrigin
    /// The file name, used for the title when the tags have none.
    public let name: String
    /// What the music library says; nil for a picked file.
    public var facts: LibraryFacts?
    /// Chosen before cloud/upload/init and kept across launches, so a track the app was stopped in the
    /// middle of is sent again under the same id.
    public var rpmId: String?
    public var state: TrackState

    public init(origin: TrackOrigin, name: String, facts: LibraryFacts?) {
        self.id = Self.id(for: origin)
        self.origin = origin
        self.name = name
        self.facts = facts
        self.rpmId = nil
        self.state = .waiting
    }

    /// The music library song a track id names, or nil for a picked file. The screens use it to show
    /// the song's cover.
    public static func libraryPersistentID(of id: String) -> UInt64? {
        guard id.hasPrefix(libraryPrefix) else { return nil }
        return UInt64(id.dropFirst(libraryPrefix.count))
    }

    private static let libraryPrefix = "library:"

    public static func id(for origin: TrackOrigin) -> String {
        switch origin {
        case .library(let persistentID):
            return libraryPrefix + String(persistentID)
        case .file(let bookmark):
            var hash = SHA256()
            hash.update(data: bookmark.data)
            if let child = bookmark.child {
                hash.update(data: Data([0]))
                hash.update(data: Data(child.utf8))
            }
            return "file:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }
}

/// A playlist from the music library, made again in rpm cloud once its tracks are there.
public struct QueuedPlaylist: Codable, Sendable, Equatable {
    /// The library's id for the playlist.
    public let sourceId: String
    public let name: String
    /// The folders it sits in, outermost first.
    public let folder: [String]
    /// QueuedTrack ids in the playlist's order, with repeats.
    public let members: [String]
    /// The playlist's id in rpm cloud, once it is made.
    public var playlistId: String?
    /// The rpm ids written to it so far.
    public var entries: [String]

    public init(sourceId: String, name: String, folder: [String], members: [String], playlistId: String?,
                entries: [String]) {
        self.sourceId = sourceId
        self.name = name
        self.folder = folder
        self.members = members
        self.playlistId = playlistId
        self.entries = entries
    }
}

/// Everything one account has queued for upload from this phone.
///
/// A field added later is read with `decodeIfPresent` and a default, so a queue that an earlier version
/// wrote is still read. A change that an earlier version could not read raises `version`; such a version
/// then leaves the file alone (`StoreFile.WrittenByNewerApp`) instead of moving it aside.
public struct UploadQueue: Codable, Sendable, Equatable {
    /// The form this version writes, and the newest it reads.
    public static let version = 1

    public let account: String
    public var tracks: [QueuedTrack]
    public var playlists: [QueuedPlaylist]
    /// The person allowed uploads over mobile data.
    public var overMobileData: Bool
    /// The person paused the queue; it does not start by itself.
    public var pausedByPerson: Bool
    /// The size of the track that met a full store, so the run knows how much room it waits for.
    public var neededBytes: Int64?
    /// The index of the first track of the newest pick: what one press of Upload added, with what was
    /// added while it ran. The screens count from here. Tracks before it are done or failed, so nothing
    /// before it is removed and the index stays right.
    public var pickStart: Int
    /// A new value each time `UploadStore` writes the whole queue, so two writes of the same tracks still
    /// differ and a change file names exactly one of them. Nil in memory.
    var written: String?

    private enum CodingKeys: String, CodingKey {
        case version, account, tracks, playlists, overMobileData, pausedByPerson, neededBytes, pickStart, written
    }

    public init(account: String) {
        self.account = account
        self.tracks = []
        self.playlists = []
        self.overMobileData = false
        self.pausedByPerson = false
        self.neededBytes = nil
        self.pickStart = 0
    }

    public init(from decoder: any Decoder) throws {
        let stored = try decoder.container(keyedBy: CodingKeys.self)
        if try stored.decodeIfPresent(Int.self, forKey: .version) ?? 1 > Self.version {
            throw StoreFile.WrittenByNewerApp()
        }
        account = try stored.decode(String.self, forKey: .account)
        tracks = try stored.decodeIfPresent([QueuedTrack].self, forKey: .tracks) ?? []
        playlists = try stored.decodeIfPresent([QueuedPlaylist].self, forKey: .playlists) ?? []
        overMobileData = try stored.decodeIfPresent(Bool.self, forKey: .overMobileData) ?? false
        pausedByPerson = try stored.decodeIfPresent(Bool.self, forKey: .pausedByPerson) ?? false
        neededBytes = try stored.decodeIfPresent(Int64.self, forKey: .neededBytes)
        pickStart = try stored.decodeIfPresent(Int.self, forKey: .pickStart) ?? 0
        written = try stored.decodeIfPresent(String.self, forKey: .written)
    }

    public func encode(to encoder: any Encoder) throws {
        var stored = encoder.container(keyedBy: CodingKeys.self)
        try stored.encode(Self.version, forKey: .version)
        try stored.encode(account, forKey: .account)
        try stored.encode(tracks, forKey: .tracks)
        try stored.encode(playlists, forKey: .playlists)
        try stored.encode(overMobileData, forKey: .overMobileData)
        try stored.encode(pausedByPerson, forKey: .pausedByPerson)
        try stored.encodeIfPresent(neededBytes, forKey: .neededBytes)
        try stored.encode(pickStart, forKey: .pickStart)
        try stored.encodeIfPresent(written, forKey: .written)
    }
}
