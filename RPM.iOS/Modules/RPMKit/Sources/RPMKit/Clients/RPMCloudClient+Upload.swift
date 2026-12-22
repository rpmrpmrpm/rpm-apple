import Foundation

// The upload routes, in the order one track uses them. The bytes themselves go to presigned addresses
// in the store, not through this client: those requests must carry no credential of rpm's.
extension RPMCloudClient {
    /// Asks where to send a track. 402 (no storage) arrives as `RPMError.refused(status: 402, ...)`;
    /// 413 and 507 (over the quota) as `.quotaExceeded`.
    public func beginUpload(_ request: UploadInit) async throws -> UploadSlot {
        try await transport.send("POST", "cloud/upload/init", body: request, as: UploadSlot.self)
    }

    /// Answers a challenge: SHA-256 of the nonce and each range, lower-case hex, in the order given.
    public func prove(challengeId: String, answers: [String]) async throws {
        struct Body: Encodable { let challengeId: String; let answers: [String] }
        try await transport.sendVoid("POST", "cloud/upload/prove", body: Body(challengeId: challengeId, answers: answers))
    }

    /// Files the track. The answer is the account's quota after it.
    public func completeUpload(_ request: UploadComplete) async throws -> CloudQuota {
        try await transport.send("POST", "cloud/upload/complete", body: request, as: CloudQuota.self)
    }

    /// Whether the store holds what it takes to rebuild each track: its row, its blob and its sidecar.
    public func verify(_ rpmIds: [String]) async throws -> [String: Bool] {
        struct Body: Encodable { let rpmIds: [String] }
        struct Said: Decodable {
            struct File: Decodable { let rpmId: String; let ok: Bool }
            let files: [File]
        }
        let said = try await transport.send("POST", "cloud/verify", body: Body(rpmIds: rpmIds), as: Said.self)
        return Dictionary(said.files.map { ($0.rpmId, $0.ok) }, uniquingKeysWith: { first, _ in first })
    }

    /// Where to send an album's cover or disc picture (AlbumArtKey).
    public func artSlot(key: String, contentType: String) async throws -> URL {
        let path = "cloud/art/\(escaped(key))?contentType=\(escaped(contentType))"
        return try address(try await transport.send("POST", path, body: nil, as: UrlResponse.self))
    }

    /// Where to send a rendition: rate is kilobits, or -1 for the head clip.
    public func renditionSlot(rpmId: String, rate: Int) async throws -> URL {
        try address(try await transport.get("cloud/rendition/\(escaped(rpmId))/upload?rate=\(rate)", as: UrlResponse.self))
    }

    /// Tells the store a rendition sent to its slot is complete.
    public func renditionStored(rpmId: String, rate: Int) async throws {
        try await transport.sendVoid("POST", "cloud/rendition/\(escaped(rpmId))?rate=\(rate)")
    }

    /// Writes a loudness reading to the catalogue, with no other field: the route writes every field it
    /// is given.
    public func sendLoudness(rpmId: String, lufs: Double, truePeak: Double) async throws {
        struct Reading: Encodable { let loudnessLufs: Double; let truePeak: Double }
        struct Item: Encodable { let rpmId: String; let tags: Reading }
        struct Body: Encodable { let items: [Item] }
        try await transport.sendVoid("POST", "cloud/catalog/tags",
                                     body: Body(items: [Item(rpmId: rpmId, tags: Reading(loudnessLufs: lufs, truePeak: truePeak))]))
    }

    /// Sends fingerprint reports to rpm's recognition database.
    public func reportFingerprints(_ items: [FingerprintReport]) async throws {
        struct Body: Encodable { let items: [FingerprintReport] }
        try await transport.sendVoid("POST", "fingerprints", body: Body(items: items))
    }

    private func address(_ said: UrlResponse) throws -> URL {
        guard let url = URL(string: said.url) else { throw RPMError.badAddress }
        return url
    }
}
