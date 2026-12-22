import Foundation
import RPMKit

/// What the engine asks of rpm cloud. `RPMCloudClient` is the real one; the tests use a fake.
public protocol UploadCloud: Sendable {
    func ownTracks() async throws -> [CloudTrack]
    func quota() async throws -> CloudQuota
    func verify(_ rpmIds: [String]) async throws -> [String: Bool]
    func beginUpload(_ request: UploadInit) async throws -> UploadSlot
    func prove(challengeId: String, answers: [String]) async throws
    func completeUpload(_ request: UploadComplete) async throws -> CloudQuota
    func artSlot(key: String, contentType: String) async throws -> URL
    func renditionSlot(rpmId: String, rate: Int) async throws -> URL
    func renditionStored(rpmId: String, rate: Int) async throws
    func sendLoudness(rpmId: String, lufs: Double, truePeak: Double) async throws
    func reportFingerprints(_ items: [FingerprintReport]) async throws
    func sendPlays(deviceId: String, rows: [TrackPlaysEntry]) async throws
    func ownPlaylists() async throws -> [CloudPlaylist]
    func putPlaylist(_ playlist: CloudPlaylist, ifUnchangedSince: Int64?) async throws -> Int64
}
