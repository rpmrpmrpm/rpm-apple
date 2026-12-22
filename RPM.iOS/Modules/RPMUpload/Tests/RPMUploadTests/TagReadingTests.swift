import Foundation
import Testing
import RPMMedia
@testable import RPMUpload

// Tags read from a file come out as the web's tag reader (music-metadata) gives them. TagFixtures is
// written by scripts/make_tag_fixtures.py in the rpm repo; its expected.json is what the web reads.

private enum TagFixtures {
    static let folder: URL = Bundle.module.url(forResource: "TagFixtures", withExtension: nil)!

    /// Each file with the fields the web reads from it.
    static func expected() throws -> [(name: String, tags: TrackTags)] {
        let data = try Data(contentsOf: folder.appendingPathComponent("expected.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let files = try #require(root["files"] as? [String: [String: Any]])
        return try files.keys.sorted().map { name in
            var tags = TrackTags()
            for (key, value) in files[name]! {
                let field = try #require(TagField(rawValue: key), "\(key) is not a field")
                switch value {
                case let text as String: tags[field] = .text(text)
                case let number as Int: tags[field] = .whole(number)
                default: Issue.record("\(name): \(key) has a value of another kind")
                }
            }
            return (name, tags)
        }
    }
}

/// The fields FFmpeg's stream gives, which expected.json leaves out.
private let streamFields: Set<TagField> = [.durationSeconds, .channels, .sampleRate, .bitsPerSample,
                                           .bitrateKbps, .codecDescription]

@Test func eachTagFixtureReadsAsTheWebReadsIt() async throws {
    let expected = try TagFixtures.expected()
    #expect(expected.count == 10)
    for (name, want) in expected {
        let read = FileTagReader.tags(try await MediaModule.shared.tags(of: TagFixtures.folder.appendingPathComponent(name)))
        for field in TagField.allCases where !streamFields.contains(field) {
            if let value = want[field] {
                #expect(read[field] == value, "\(name): \(field.rawValue)")
            } else {
                // A field the web leaves empty is empty here too.
                #expect(read[field] == nil || read[field]!.isEmpty, "\(name): \(field.rawValue) = \(String(describing: read[field]))")
            }
        }
    }
}

private func file(_ entries: [(String, String)], duration: Double = 0) -> FileTags {
    FileTags(entries: entries.map { Tag(key: $0.0, value: $0.1) }, duration: duration, picture: nil, codec: "",
             channels: 0, sampleRate: 0, bitsPerSample: 0, bitRate: 0)
}

@Test func aSeparateTotalTakesThePlaceOfTheCountAfterTheSlash() {
    let tags = FileTagReader.tags(file([("track", "3/10"), ("TRACKTOTAL", "12"), ("disc", "1/2"), ("TOTALDISCS", "3")]))
    #expect(tags.whole(.trackNumber) == 3)
    #expect(tags.whole(.trackCount) == 12)
    #expect(tags.whole(.discNumber) == 1)
    #expect(tags.whole(.discCount) == 3)
}

@Test func numbersAreReadAsParseIntReadsThem() {
    let tags = FileTagReader.tags(file([("track", " 07 of 9"), ("disc", "B/2"), ("TBPM", "120.7")]))
    #expect(tags.whole(.trackNumber) == 7)
    #expect(tags.whole(.trackCount) == 0)
    #expect(tags.whole(.discNumber) == 0)
    #expect(tags.whole(.discCount) == 2)
    #expect(tags[.bpm] == .real(120))
}

@Test func aYearIsTheFirstFourCharactersOfTheDate() {
    #expect(FileTagReader.tags(file([("date", "2019-05-01")])).whole(.year) == 2019)
    #expect(FileTagReader.tags(file([("date", "May 2019")])).whole(.year) == 0)
    #expect(FileTagReader.tags(file([("date", "May 2019"), ("year", "2019")])).whole(.year) == 2019)
}

@Test func theExplicitMarkBecomesTheAdvisory() {
    let tags = FileTagReader.tags(file([("title", "Killah \u{1F174}")]))
    #expect(tags.text(.title) == "Killah")
    #expect(tags.whole(.advisory) == 1)
    #expect(FileTagReader.tags(file([("title", "Killah")]))[.advisory] == nil)
}

@Test func composersAreJoined() {
    #expect(FileTagReader.tags(file([("composer", "Satie"), ("COMPOSER", "Debussy")])).text(.composers) == "Satie; Debussy")
}

@Test func theRpmIdComesFromItsOwnKey() {
    #expect(FileTagReader.tags(file([("RPM_ID", "abc")])).text(.rpmId) == "abc")
    #expect(FileTagReader.tags(file([("TXXX:rpm_id", "abc")])).text(.rpmId) == "abc")
    #expect(FileTagReader.tags(file([("NOT_RPM_ID", "abc")])).text(.rpmId) == nil)
}

@Test func lyricsFromAnId3FrameAreFound() {
    #expect(FileTagReader.tags(file([("lyrics-eng", "La la")])).text(.lyrics) == "La la")
}

@Test func theStreamFactsComeFromFFmpeg() {
    let read = FileTags(entries: [], duration: 6.5, picture: nil, codec: "FLAC (Free Lossless Audio Codec)",
                        channels: 2, sampleRate: 44100, bitsPerSample: 24, bitRate: 786_500)
    let tags = FileTagReader.tags(read)
    #expect(tags[.durationSeconds] == .real(6.5))
    #expect(tags.whole(.channels) == 2)
    #expect(tags.whole(.sampleRate) == 44100)
    #expect(tags.whole(.bitsPerSample) == 24)
    #expect(tags.whole(.bitrateKbps) == 787)
    #expect(tags.text(.codecDescription) == "FLAC (Free Lossless Audio Codec)")
    #expect(FileTagReader.tags(file([])).text(.codecDescription) == nil)
}

private func facts(title: String? = nil, albumArtist: String? = nil, track: Int = 0, explicit: Bool = false,
                   duration: Double = 0) -> LibraryFacts {
    LibraryFacts(title: title, artist: nil, albumArtist: albumArtist, album: nil, genre: nil, composer: nil,
                 trackNumber: track, trackCount: 0, discNumber: 0, discCount: 0, year: 0, explicit: explicit,
                 duration: duration, plays: 0, lastPlayedAt: 0, addedAt: 0, fileExtension: ".m4a",
                 estimatedBytes: 0)
}

@Test func theLibrarysValuesWinAndTheFileFillsTheRest() {
    let fromFile = TrackTags([.title: .text("X"), .titleSort: .text("S"), .trackNumber: .whole(9),
                              .albumArtist: .text("File"), .durationSeconds: .real(200)])
    let tags = fromFile.overlaid(by: facts(title: "A", albumArtist: "B", track: 4, duration: 199))
    #expect(tags.text(.title) == "A")
    #expect(tags.text(.albumArtist) == "B")
    #expect(tags.whole(.trackNumber) == 4)
    #expect(tags.text(.titleSort) == "S")
    #expect(tags.real(.durationSeconds) == 200)
}

@Test func theLibrarysLengthIsUsedOnlyWhenTheFileGaveNone() {
    #expect(TrackTags().overlaid(by: facts(duration: 199)).real(.durationSeconds) == 199)
}

@Test func aLibraryValueThatIsEmptyLeavesTheFilesValue() {
    let tags = TrackTags([.title: .text("X"), .trackNumber: .whole(9)]).overlaid(by: facts(title: " ", track: 0))
    #expect(tags.text(.title) == "X")
    #expect(tags.whole(.trackNumber) == 9)
}

@Test func aLibraryThatSaysNotExplicitLeavesTheFilesMark() {
    let marked = TrackTags([.title: .text("X"), .advisory: .whole(1)])
    #expect(marked.overlaid(by: facts(explicit: false)).whole(.advisory) == 1)
    #expect(TrackTags().overlaid(by: facts(explicit: true)).whole(.advisory) == 1)
}

@Test func theLibrarysTitleLosesItsExplicitMark() {
    let tags = TrackTags().overlaid(by: facts(title: "Killah \u{1F174}"))
    #expect(tags.text(.title) == "Killah")
    #expect(tags.whole(.advisory) == 1)
}

@Test func rawMP3FramesTakeTheLibrarysLengthAndTheBitRateFromIt() {
    // Measured with FFmpeg 8.1.3: a 30 s LAME V0 file with 5 s of silence at the start, without its
    // header, reads as 124.42 s at 32 kbit/s. The frames are 497,679 bytes.
    let fromFFmpeg = TrackTags([.title: .text("Quiet start"), .durationSeconds: .real(124.42), .bitrateKbps: .whole(32)])

    let tags = fromFFmpeg.withLengthOfRawFrames(seconds: 30, bytes: 497_679)

    #expect(tags.real(.durationSeconds) == 30)
    #expect(tags.whole(.bitrateKbps) == 133)
    #expect(tags.text(.title) == "Quiet start")
    // A library that gives no length leaves FFmpeg's values.
    #expect(fromFFmpeg.withLengthOfRawFrames(seconds: 0, bytes: 497_679).real(.durationSeconds) == 124.42)
}

@Test func aVorbisPerformerIsNotTheConductor() {
    #expect(FileTagReader.tags(file([("PERFORMER", "Glenn Gould")])).text(.conductor) == nil)
    // FFmpeg's name for the ID3 frame TPE3, which music-metadata reads as the conductor.
    #expect(FileTagReader.tags(file([("performer", "Herbert von Karajan")])).text(.conductor) == "Herbert von Karajan")
    #expect(FileTagReader.tags(file([("CONDUCTOR", "Herbert von Karajan"), ("performer", "Other")])).text(.conductor)
            == "Herbert von Karajan")
}
