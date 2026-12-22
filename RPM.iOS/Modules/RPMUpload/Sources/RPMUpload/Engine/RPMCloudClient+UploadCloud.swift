import Foundation
import RPMKit

extension RPMCloudClient: UploadCloud {
    public func ownTracks() async throws -> [CloudTrack] {
        try await list(.own)
    }

    public func sendPlays(deviceId: String, rows: [TrackPlaysEntry]) async throws {
        _ = try await sendTrackPlays(deviceId: deviceId, rows: rows)
    }

    public func ownPlaylists() async throws -> [CloudPlaylist] {
        try await playlists(.own)
    }
}
