import AVFoundation
import Foundation
import Testing
import RPMMedia
@testable import RPMUpload

// Taking the audio out as AVFoundation gives it on an iPhone, on rpm's own fixtures: the canonical copy
// of what comes out must equal the desktop's copy of the file.

private let fixtures = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

private func desktopHash(_ name: String) throws -> String {
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
    let files = try #require((json as? [String: Any])?["files"] as? [String: [String: Any]])
    return try #require(files[name]?["canonical_sha256"] as? String)
}

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// The plain copy, the trimmed copy when there are trims, and the one `CopyChoice` picks with no holdings.
private func copies(of raw: URL, trims: GaplessTrims, in work: URL) async throws
    -> (plain: CanonicalCopy, trimmed: CanonicalCopy?, picked: CanonicalCopy) {
    let plain = try await MediaModule.shared.canonical(of: raw, to: work.appendingPathComponent("plain.mp3"))
    var trimmed: CanonicalCopy?
    if trims.start > 0 || trims.end > 0 {
        trimmed = try await MediaModule.shared.canonical(ofRawMP3: raw, to: work.appendingPathComponent("trimmed.mp3"),
                                                         trims: trims)
    }
    let picked = CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: trims.start, holdings: Holdings(tracks: []))
    return (plain, trimmed, picked)
}

@Test(arguments: ["aac.m4a", "alac.m4a"])
func aacAndAlacKeepTheDesktopsCanonicalBytes(_ name: String) async throws {
    let work = try folder()
    let audio = try await LibraryExport.export(fixtures.appendingPathComponent(name), fileExtension: ".m4a", into: work)

    guard case .file(let file, let ext) = audio else { Issue.record("\(audio) is not a file"); return }
    #expect(ext == ".m4a")
    let copy = try await MediaModule.shared.canonical(of: file, to: work.appendingPathComponent("canonical.m4a"))
    #expect(copy.sha256 == (try desktopHash(name)))
}

@Test func anAacKeepsTheFilesOwnTagsButLeavesTheCoverOut() async throws {
    let work = try folder()
    let audio = try await LibraryExport.export(fixtures.appendingPathComponent("aac.m4a"), fileExtension: ".m4a", into: work)

    guard case .file(let file, _) = audio else { Issue.record("\(audio) is not a file"); return }
    let read = try await MediaModule.shared.tags(of: file)
    let tags = FileTagReader.tags(read)
    #expect(tags.text(.title) == "Parity")
    #expect(tags.text(.artist) == "rpm")
    #expect(tags.text(.album) == "Corpus")
    #expect(tags.whole(.trackNumber) == 3)
    #expect(read.picture == nil)
}

@Test(arguments: ["aac.m4a", "cbr.mp3"])
func theCoverComesFromTheFileAsItIsStored(_ name: String) async throws {
    let file = fixtures.appendingPathComponent(name)
    let stored = try await MediaModule.shared.tags(of: file).picture

    let picture = await LibraryExport.embeddedPicture(of: file)

    #expect(picture != nil)
    #expect(picture == stored)
}

@Test func aFileWithoutACoverHasNone() async {
    #expect(await LibraryExport.embeddedPicture(of: fixtures.appendingPathComponent("alac.m4a")) == nil)
}

@Test(arguments: [("s16.wav", ".wav", "wav"), ("be.aif", ".aif", "aiff")])
func wavAndAiffKeepTheirOwnContainerAndExtension(_ name: String, _ ext: String, _ container: String) async throws {
    let work = try folder()
    let audio = try await LibraryExport.export(fixtures.appendingPathComponent(name), fileExtension: ext, into: work)

    guard case .file(let file, let given) = audio else { Issue.record("\(audio) is not a file"); return }
    #expect(file.pathExtension == container)
    #expect(given == ext)
    let copy = try await MediaModule.shared.canonical(of: file, to: work.appendingPathComponent("canonical" + ext))
    #expect(copy.sha256 == (try desktopHash(name)))
}

@Test(arguments: ["cbr.mp3", "vbr.mp3", "shortpad.mp3"])
func anMp3GivesItsRawFramesAndTrims(_ name: String) async throws {
    let work = try folder()
    let audio = try await LibraryExport.export(fixtures.appendingPathComponent(name), fileExtension: ".mp3", into: work)

    guard case .rawMP3(let raw, let trims) = audio else { Issue.record("\(audio) is not raw MP3"); return }
    let made = try await copies(of: raw, trims: trims, in: work)
    let hash = try desktopHash(name)
    #expect(made.plain.sha256 == hash || made.trimmed?.sha256 == hash, "trims \(trims)")
    #expect(made.picked.sha256 == hash)
}

@Test func aCutFileIsAnError() async throws {
    let work = try folder()
    let hash = try desktopHash("cut.mp3")
    do {
        let audio = try await LibraryExport.export(fixtures.appendingPathComponent("cut.mp3"), fileExtension: ".mp3",
                                                   into: work)
        guard case .rawMP3(let raw, let trims) = audio else { Issue.record("\(audio) is not raw MP3"); return }
        let made = try await copies(of: raw, trims: trims, in: work)
        #expect(made.picked.sha256 != hash, "trims \(trims)")
    } catch {
        #expect(!String(describing: error).isEmpty)
    }
}

@Test func writesTheSampleRateAsAiffStoresIt() {
    #expect(LibraryExport.extended(44100) == Data([0x40, 0x0E, 0xAC, 0x44, 0, 0, 0, 0, 0, 0]))
    #expect(LibraryExport.extended(48000) == Data([0x40, 0x0E, 0xBB, 0x80, 0, 0, 0, 0, 0, 0]))
}

@Test func anotherFormatIsRefused() async throws {
    let work = try folder()
    await #expect(throws: (any Error).self) {
        try await LibraryExport.export(fixtures.appendingPathComponent("plain.flac"), fileExtension: ".flac", into: work)
    }
}

/// A writer that has stopped, as a full disk stops it, and its input, which never has room again.
private func waitOnAStoppedWriter() async throws {
    let output = FileManager.default.temporaryDirectory.appendingPathComponent("stopped-\(UUID().uuidString).m4a")
    defer { try? FileManager.default.removeItem(at: output) }
    let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
    ])
    writer.add(input)
    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    writer.cancelWriting()
    try await LibraryExport.waitForRoom(in: input, of: writer)
}

@Test func aWriterThatStoppedEndsTheWaitForRoom() async throws {
    let outcome = await withTaskGroup(of: String.self) { group in
        group.addTask {
            do {
                try await waitOnAStoppedWriter()
                return "room"
            } catch is CancellationError {
                return "still waiting"
            } catch {
                return "error"
            }
        }
        // Only tells an end from a hang. The suite runs tests in parallel, so the writer's error can take
        // more than a second or two to arrive.
        group.addTask {
            try? await Task.sleep(for: .seconds(10))
            return "still waiting"
        }
        let first = await group.next() ?? ""
        group.cancelAll()
        return first
    }
    #expect(outcome == "error")
}
