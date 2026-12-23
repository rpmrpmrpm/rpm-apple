import Foundation

// What the upload routes read and answer. The names on the wire are the server's
// (rpm-server CloudContracts.cs), and the sequence they serve is the desktop's CloudSyncService.Upload.

/// A track about to be uploaded: POST cloud/upload/init.
public struct UploadInit: Encodable, Sendable, Equatable {
    public let rpmId: String
    /// Lower-case hex of the canonical copy: the key of the blob in rpm cloud.
    public let sha256: String
    public let canonicalSize: Int64
    public let originalSize: Int64
    /// With the dot: ".m4a".
    public let `extension`: String
    public let title: String?
    public let artist: String?
    public let album: String?
    public let relativePath: String

    public init(rpmId: String, sha256: String, canonicalSize: Int64, originalSize: Int64, extension: String,
                title: String?, artist: String?, album: String?, relativePath: String) {
        self.rpmId = rpmId
        self.sha256 = sha256
        self.canonicalSize = canonicalSize
        self.originalSize = originalSize
        self.extension = `extension`
        self.title = title
        self.artist = artist
        self.album = album
        self.relativePath = relativePath
    }
}

/// A slice of the canonical copy to hash, to prove the caller holds the bytes the store already has.
public struct ByteRange: Codable, Sendable, Equatable {
    public let offset: Int64
    public let length: Int64

    public init(offset: Int64, length: Int64) {
        self.offset = offset
        self.length = length
    }
}

/// Where to send a track. For `.upload` the blob goes to `blobUrl`. For `.challenge` the store already
/// holds the bytes, and the caller answers the challenge instead. The sidecar is sent in both cases.
public struct UploadSlot: Decodable, Sendable, Equatable {
    public enum Status: String, Decodable, Sendable { case upload, challenge }

    public let status: Status
    public let sidecarUrl: URL
    /// How long the addresses may be used, counted from when the server signed them. A caller that
    /// counts from when it sent the request stays on the safe side.
    public let expiresInSeconds: Int
    public let blobUrl: URL?
    /// Base64 SHA-256 of the blob, sent back as x-amz-checksum-sha256.
    public let checksumSha256: String?
    public let challengeId: String?
    /// Base64.
    public let nonce: String?
    public let ranges: [ByteRange]?

    public init(status: Status, sidecarUrl: URL, expiresInSeconds: Int, blobUrl: URL?, checksumSha256: String?,
                challengeId: String?, nonce: String?, ranges: [ByteRange]?) {
        self.status = status
        self.sidecarUrl = sidecarUrl
        self.expiresInSeconds = expiresInSeconds
        self.blobUrl = blobUrl
        self.checksumSha256 = checksumSha256
        self.challengeId = challengeId
        self.nonce = nonce
        self.ranges = ranges
    }
}

/// The catalogue fields complete writes on the account's row, exactly the web's catalogueTags. Fields
/// that are not listed here (loudness, favourite) are left as the row has them.
public struct CatalogueTags: Encodable, Sendable, Equatable {
    public let durationSeconds: Double
    public let trackNumber: Int
    public let trackCount: Int
    public let discNumber: Int
    public let discCount: Int
    public let year: Int
    public let genre: String?
    public let albumArtist: String?
    public let `extension`: String
    public let channels: Int
    public let sampleRate: Int
    public let bitsPerSample: Int
    public let bitrateKbps: Int
    public let codecDescription: String?
    public let work: String?
    public let movementName: String?
    public let movementNumber: Int
    public let composer: String?
    /// 1 explicit, 2 clean, 0 not known (which the store reads as no answer, not as clean).
    public let advisory: Int

    public init(durationSeconds: Double, trackNumber: Int, trackCount: Int, discNumber: Int, discCount: Int,
                year: Int, genre: String?, albumArtist: String?, extension: String, channels: Int,
                sampleRate: Int, bitsPerSample: Int, bitrateKbps: Int, codecDescription: String?, work: String?,
                movementName: String?, movementNumber: Int, composer: String?, advisory: Int) {
        self.durationSeconds = durationSeconds
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.year = year
        self.genre = genre
        self.albumArtist = albumArtist
        self.extension = `extension`
        self.channels = channels
        self.sampleRate = sampleRate
        self.bitsPerSample = bitsPerSample
        self.bitrateKbps = bitrateKbps
        self.codecDescription = codecDescription
        self.work = work
        self.movementName = movementName
        self.movementNumber = movementNumber
        self.composer = composer
        self.advisory = advisory
    }
}

/// A track whose bytes and sidecar are in the store: POST cloud/upload/complete. From its answer on, the
/// track is in rpm cloud.
public struct UploadComplete: Encodable, Sendable, Equatable {
    public let rpmId: String
    public let sha256: String
    public let relativePath: String
    public let title: String?
    public let artist: String?
    public let album: String?
    public let tags: CatalogueTags
    /// Always zero. The server reads zero as its own time now, so a track uploaded from the phone
    /// shows in Recently added. The date a song joined the phone's Music library is not sent,
    /// because it can be years ago.
    public let addedAt: Int64 = 0

    public init(rpmId: String, sha256: String, relativePath: String, title: String?, artist: String?,
                album: String?, tags: CatalogueTags) {
        self.rpmId = rpmId
        self.sha256 = sha256
        self.relativePath = relativePath
        self.title = title
        self.artist = artist
        self.album = album
        self.tags = tags
    }
}

/// One report to rpm's recognition database: this audio is this song.
public struct FingerprintReport: Encodable, Sendable, Equatable {
    public let title: String
    public let artist: String
    public let album: String?
    public let year: Int
    public let durationSeconds: Double
    /// Chromaprint's raw values as signed 32-bit numbers, as the browser sends them.
    public let rawFingerprint: [Int32]

    public init(title: String, artist: String, album: String?, year: Int, durationSeconds: Double,
                rawFingerprint: [Int32]) {
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.durationSeconds = durationSeconds
        self.rawFingerprint = rawFingerprint
    }
}
