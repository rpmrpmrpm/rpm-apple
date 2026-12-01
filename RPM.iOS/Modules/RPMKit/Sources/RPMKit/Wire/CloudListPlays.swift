import Foundation

/// One device's play total for one list, as the store holds it (`cloud/list-plays`).
///
/// A play of a list is a start of the whole list: its Play key, Shuffle, or a song tapped on the
/// list's own page. Song plays travel separately (``CloudTrackPlays``). The rows have the same
/// shape as the song rows: one per list per device, holding that device's own total, so a row
/// sent twice changes nothing.
///
/// The key is the same on every app: `generated:<kind>|<genre>|<decade>` for a list the computer
/// cut, `playlist:<cloud playlist id>` for a playlist the listener made.
public struct CloudListPlays: Codable, Hashable, Sendable {
    public let key: String

    /// Which device played it. This device's own rows come back in the listing too, and this is
    /// how they are told apart and left alone.
    public let deviceId: String

    public let plays: Int64

    /// That device's own clock, unix MILLISECONDS. The song rows use seconds; this one does not.
    public let lastPlayedAt: Int64

    /// The store's own clock, unix seconds. What the device compares against the stamp it last
    /// took in.
    public let updatedAt: Int64

    public init(key: String, deviceId: String, plays: Int64, lastPlayedAt: Int64,
                updatedAt: Int64 = 0) {
        self.key = key; self.deviceId = deviceId; self.plays = plays
        self.lastPlayedAt = lastPlayedAt; self.updatedAt = updatedAt
    }

    // Written out because every field but the key has to survive being absent, as in
    // `CloudTrackPlays`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key          = try c.decode(String.self, forKey: .key)
        deviceId     = try c.decodeIfPresent(String.self, forKey: .deviceId) ?? ""
        plays        = try c.decodeIfPresent(Int64.self, forKey: .plays) ?? 0
        lastPlayedAt = try c.decodeIfPresent(Int64.self, forKey: .lastPlayedAt) ?? 0
        updatedAt    = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }
}

/// What this device sends: its own total for one list.
public struct ListPlaysEntry: Codable, Hashable, Sendable {
    public let key: String
    public let plays: Int64

    /// Unix milliseconds.
    public let lastPlayedAt: Int64

    public init(key: String, plays: Int64, lastPlayedAt: Int64) {
        self.key = key; self.plays = plays; self.lastPlayedAt = lastPlayedAt
    }
}
