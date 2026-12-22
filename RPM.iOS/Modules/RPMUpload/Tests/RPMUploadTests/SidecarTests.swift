import Foundation
import ImageIO
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

// The web's "what goes to the store".

@Test func theSidecarHasTheDesktopsNamesAndLeavesEmptyFieldsOut() throws {
    let tags = TrackTags([.title: .text("T"), .genre: .text(""), .year: .whole(0), .trackNumber: .whole(3),
                          .durationSeconds: .real(0)])
    let sidecar = try decoded(Sidecar.json(tags: tags, rpmId: "id-1", path: "A/T.flac", extension: ".flac",
                                           art: Picture(data: Data([1, 2]), mime: "image/png")))
    #expect(sidecar["Version"] as? Int == 5)
    #expect(sidecar["RelativePath"] as? String == "A/T.flac")
    #expect(sidecar["Extension"] as? String == ".flac")
    #expect(sidecar["Title"] as? String == "T")
    #expect(sidecar["TrackNumber"] as? Int == 3)
    #expect(sidecar["RpmId"] as? String == "id-1")
    #expect(sidecar["Art"] as? String == "AQI=")
    #expect(sidecar["ArtMime"] as? String == "image/png")
    #expect(sidecar["Genre"] == nil)
    #expect(sidecar["Year"] == nil)
    #expect(sidecar["DurationSeconds"] == nil)
}

@Test func aNumberThatIsNotFiniteIsLeftOutOfTheSidecar() throws {
    let tags = TrackTags([.title: .text("T"), .durationSeconds: .real(.nan), .bpm: .real(.infinity)])
    let sidecar = try decoded(Sidecar.json(tags: tags, rpmId: "id-1", path: "A/T.flac", extension: ".flac", art: nil))
    #expect(sidecar["DurationSeconds"] == nil)
    #expect(sidecar["Bpm"] == nil)
}

@Test func theSidecarsIdIsTheOneTheTrackIsStoredUnder() throws {
    let tags = TrackTags([.title: .text("T"), .rpmId: .text("from-the-file")])
    let sidecar = try decoded(Sidecar.json(tags: tags, rpmId: "id-1", path: "A/T.flac", extension: ".flac", art: nil))
    #expect(sidecar["RpmId"] as? String == "id-1")
    #expect(sidecar["Art"] == nil)
    #expect(sidecar["ArtMime"] == nil)
}

@Test func theCatalogueFieldsGoUnderTheWireNames() {
    let tags = TrackTags([.durationSeconds: .real(12.5), .trackNumber: .whole(1), .composers: .text("C")])
    let catalogue = CatalogueTags(tags: tags, extension: ".flac")
    #expect(catalogue.durationSeconds == 12.5)
    #expect(catalogue.trackNumber == 1)
    #expect(catalogue.extension == ".flac")
    #expect(catalogue.composer == "C")
}

@Test func aChallengeIsAnsweredOverTheNonceAndTheExactBytes() throws {
    let file = try temporaryFile(Data([0, 1, 2, 3, 4, 5]))
    let answers = try Challenge.answers(file: file, nonce: Data([9, 9]), ranges: [ByteRange(offset: 2, length: 3)])
    // SHA-256 of 09 09 02 03 04.
    #expect(answers == ["9598bc8565684e22d907a7543bf198a2a3ecf4d67dbbfd7ae0e4684da5aed748"])
}

@Test func aRangeOutsideTheFileIsRefused() throws {
    let file = try temporaryFile(Data(count: 4))
    #expect(throws: (any Error).self) {
        try Challenge.answers(file: file, nonce: Data([0]), ranges: [ByteRange(offset: 3, length: 4)])
    }
    #expect(throws: (any Error).self) {
        try Challenge.answers(file: file, nonce: Data([0]), ranges: [ByteRange(offset: -1, length: 2)])
    }
    #expect(throws: (any Error).self) {
        try Challenge.answers(file: file, nonce: Data([0]), ranges: [ByteRange(offset: 0, length: 0)])
    }
}

@Test func coverTypesAreThoseTheServerSignsFor() throws {
    let png = Picture(data: Data([0x89, 0x50, 0x4E, 0x47]), mime: "image/png")
    #expect(TrackIds.signableCover(png) == png)
    let webp = Picture(data: Data([1]), mime: "image/webp")
    #expect(TrackIds.signableCover(webp) == webp)
    let jpeg = Picture(data: Data([0xFF, 0xD8, 0xFF]), mime: "image/jpeg")
    #expect(TrackIds.signableCover(jpeg) == jpeg)

    // Any other picture is sent as a JPEG made from it, so the bytes match the type they are sent as.
    let gif = Picture(data: try twoByTwo(as: "com.compuserve.gif"), mime: "image/gif")
    let converted = try #require(TrackIds.signableCover(gif))
    #expect(converted.mime == "image/jpeg")
    #expect(converted.data.prefix(3) == Data([0xFF, 0xD8, 0xFF]))
    // A picture that cannot be read is not sent.
    #expect(TrackIds.signableCover(Picture(data: Data([1]), mime: "image/gif")) == nil)
}

/// A 2 by 2 picture in the type named.
private func twoByTwo(as type: String) throws -> Data {
    let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

@Test func aFailureTheSameBytesWouldMeetAgainIsPermanent() {
    #expect(Failure.classify("Invalid data found when processing input") == ("Cloud_FailUnreadable", true))
    #expect(Failure.classify("Rematrix is needed") == ("Cloud_FailChannels", true))
    #expect(Failure.classify("could not write header") == ("Cloud_FailTranscode", true))
    #expect(Failure.classify("The upload was interrupted.") == ("Cloud_FailUnknown", false))
}

func temporaryFile(_ bytes: Data) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try bytes.write(to: url)
    return url
}
