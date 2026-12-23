import Testing
import Foundation
@testable import RPMKit

private func client(
    _ handler: @escaping @Sendable (URLRequest) -> (HTTPURLResponse, Data)
) -> RPMCloudClient {
    RPMCloudClient(transport: Transport(
        base: URL(string: "https://api.example.com")!,
        tokens: FixedTokens(token: "t"),
        reach: openLine(),
        session: stubbedSession(handler)))
}

private func answering(_ fixtureName: String, seen: Box<URLRequest>, body: Box<Data>) throws -> RPMCloudClient {
    let json = String(data: try fixtureData(fixtureName), encoding: .utf8)!
    return client { request in
        seen.value = request
        body.value = request.bodyData
        return ok(request, json)
    }
}

private func parsed(_ data: Data?) -> NSDictionary {
    (try? JSONSerialization.jsonObject(with: data ?? Data())) as? NSDictionary ?? [:]
}

private let track = UploadInit(
    rpmId: "0f8fad5b-d9cb-469f-a165-70867728950e", sha256: "9f86d081884c7d65", canonicalSize: 4_200_000,
    originalSize: 4_300_000, extension: ".m4a", title: "Jóga", artist: "Björk", album: nil,
    relativePath: "Björk/03 - Jóga.m4a")

@Test func initSendsTheTrackAndReadsAnUploadSlot() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let cloud = try answering("cloud-upload-init", seen: seen, body: body)

    let slot = try await cloud.beginUpload(track)

    #expect(seen.value?.httpMethod == "POST")
    #expect(seen.value?.url?.path == "/cloud/upload/init")
    let sent = parsed(body.value)
    #expect(sent["canonicalSize"] as? Int == 4_200_000)
    #expect(sent["originalSize"] as? Int == 4_300_000)
    #expect(sent["relativePath"] as? String == "Björk/03 - Jóga.m4a")
    #expect(sent["extension"] as? String == ".m4a")
    // A field that is not known is left out of the body. The API reads a missing field as null.
    #expect(sent["album"] == nil)
    #expect(slot.status == .upload)
    #expect(slot.expiresInSeconds == 900)
    #expect(slot.blobUrl?.host == "store.example.com")
    #expect(slot.checksumSha256 == "n4bQgYhMfWWaL+qgxVrQFaO/TxsrC4Is0V1sFbDwCgg=")
    #expect(slot.challengeId == nil)
}

@Test func initReadsAChallenge() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let slot = try await (try answering("cloud-upload-challenge", seen: seen, body: body)).beginUpload(track)

    #expect(slot.status == .challenge)
    #expect(slot.blobUrl == nil)
    #expect(slot.challengeId == "c-42")
    #expect(slot.nonce == "AAECAwQFBgcICQoLDA0ODw==")
    #expect(slot.ranges == [ByteRange(offset: 0, length: 4096), ByteRange(offset: 1_048_576, length: 4096)])
}

@Test func proveSendsTheAnswersInOrder() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let cloud = client { request in
        seen.value = request
        body.value = request.bodyData
        return ok(request, "{}")
    }

    try await cloud.prove(challengeId: "c-42", answers: ["aa", "bb"])

    #expect(seen.value?.httpMethod == "POST")
    #expect(seen.value?.url?.path == "/cloud/upload/prove")
    #expect(parsed(body.value) == ["challengeId": "c-42", "answers": ["aa", "bb"]])
}

@Test func completeReadsTheQuotaItAnswersWith() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let cloud = try answering("cloud-upload-complete", seen: seen, body: body)
    let tags = CatalogueTags(
        durationSeconds: 245.5, trackNumber: 3, trackCount: 12, discNumber: 1, discCount: 2, year: 1997,
        genre: "Electronic", albumArtist: nil, extension: ".m4a", channels: 2, sampleRate: 44100,
        bitsPerSample: 0, bitrateKbps: 256, codecDescription: "AAC (Advanced Audio Coding)", work: nil,
        movementName: nil, movementNumber: 0, composer: nil, advisory: 1)

    let quota = try await cloud.completeUpload(UploadComplete(
        rpmId: track.rpmId, sha256: track.sha256, relativePath: track.relativePath, title: "Jóga",
        artist: "Björk", album: nil, tags: tags))

    #expect(seen.value?.url?.path == "/cloud/upload/complete")
    let sent = parsed(body.value)
    #expect(sent["addedAt"] as? Int == 0, "zero asks the server to store its own time")
    let sentTags = sent["tags"] as? NSDictionary ?? [:]
    #expect(sentTags["trackNumber"] as? Int == 3)
    #expect(sentTags["durationSeconds"] as? Double == 245.5)
    #expect(sentTags["advisory"] as? Int == 1)
    #expect(sentTags["loudnessLufs"] == nil, "complete must not write a loudness of 0")
    #expect(sentTags["favorite"] == nil, "complete must not clear a favourite")
    #expect(quota.usedBytes == 12_010_000_000)
    #expect(quota.quotaBytes == 100_000_000_000)
}

@Test func verifyGivesEachIdItsAnswer() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let answer = try await (try answering("cloud-verify", seen: seen, body: body)).verify(["a", "b"])

    #expect(seen.value?.url?.path == "/cloud/verify")
    #expect(parsed(body.value) == ["rpmIds": ["a", "b"]])
    #expect(answer == ["a": true, "b": false])
}

@Test func artSlotAsksWithTheTypeAndReadsTheAddress() async throws {
    let seen = Box<URLRequest>()
    let cloud = client { request in
        seen.value = request
        return ok(request, #"{"url":"https://store.example.com/art/k?sig=1","expiresInSeconds":900}"#)
    }

    let address = try await cloud.artSlot(key: "0123abcd", contentType: "image/png")

    #expect(seen.value?.httpMethod == "POST")
    #expect(seen.value?.url?.path == "/cloud/art/0123abcd")
    #expect(seen.value?.url?.query(percentEncoded: true) == "contentType=image%2Fpng")
    #expect(address.absoluteString == "https://store.example.com/art/k?sig=1")
}

@Test func renditionSlotAsksWithTheRate() async throws {
    let seen = Box<URLRequest>()
    let cloud = client { request in
        seen.value = request
        return ok(request, #"{"url":"https://store.example.com/r?sig=2","expiresInSeconds":900,"kilobits":96}"#)
    }

    let address = try await cloud.renditionSlot(rpmId: "x", rate: -1)

    #expect(seen.value?.httpMethod == "GET")
    #expect(seen.value?.url?.path == "/cloud/rendition/x/upload")
    #expect(seen.value?.url?.query == "rate=-1")
    #expect(address.absoluteString == "https://store.example.com/r?sig=2")
}

@Test func renditionStoredSaysSoWithTheRate() async throws {
    let seen = Box<URLRequest>()
    let cloud = client { request in
        seen.value = request
        return ok(request, "{}")
    }

    try await cloud.renditionStored(rpmId: "x", rate: 128)

    #expect(seen.value?.httpMethod == "POST")
    #expect(seen.value?.url?.path == "/cloud/rendition/x")
    #expect(seen.value?.url?.query == "rate=128")
}

/// The catalogue route writes every field it is given, so the loudness goes alone. CatalogPush
/// carries CloudTrackTags, whose other fields would arrive as 0 and overwrite the track's.
@Test func loudnessSendsOnlyTheTwoFields() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let cloud = client { request in
        seen.value = request
        body.value = request.bodyData
        return ok(request, #"{"updatedAt":7}"#)
    }

    try await cloud.sendLoudness(rpmId: "x", lufs: -9.5, truePeak: 0.98)

    #expect(seen.value?.httpMethod == "POST")
    #expect(seen.value?.url?.path == "/cloud/catalog/tags")
    #expect(parsed(body.value) == ["items": [["rpmId": "x", "tags": ["loudnessLufs": -9.5, "truePeak": 0.98]]]])
}

@Test func fingerprintReportsGoToTheDatabase() async throws {
    let seen = Box<URLRequest>(), body = Box<Data>()
    let cloud = client { request in
        seen.value = request
        body.value = request.bodyData
        return ok(request, "{}")
    }

    try await cloud.reportFingerprints([FingerprintReport(
        title: "Jóga", artist: "Björk", album: nil, year: 1997, durationSeconds: 305.2, rawFingerprint: [-5, 7])])

    #expect(seen.value?.url?.path == "/fingerprints")
    let item = (parsed(body.value)["items"] as? [NSDictionary])?.first ?? [:]
    #expect(item["title"] as? String == "Jóga")
    #expect(item["rawFingerprint"] as? [Int] == [-5, 7])
    #expect(item["album"] == nil)
}

@Test func noStorageIsRefused402AndAFullStoreIsQuotaExceeded() async throws {
    let none = client { request in
        (HTTPURLResponse(url: request.url!, statusCode: 402, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
    }
    await #expect(throws: RPMError.self) { _ = try await none.beginUpload(track) }
    do {
        _ = try await none.beginUpload(track)
    } catch RPMError.refused(let status, _) {
        #expect(status == 402)
    }

    let full = client { request in
        (HTTPURLResponse(url: request.url!, statusCode: 413, httpVersion: nil, headerFields: nil)!, Data("{}".utf8))
    }
    do {
        _ = try await full.beginUpload(track)
        Issue.record("expected a throw")
    } catch RPMError.quotaExceeded {
    }
}
