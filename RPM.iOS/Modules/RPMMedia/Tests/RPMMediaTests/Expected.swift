import Foundation

/// What the desktop app's own ffmpeg and fpcalc make of each fixture: Fixtures/expected.json, written by
/// scripts/make_media_fixtures.py in the rpm repo.
struct Expected: Decodable {
    struct File: Decodable {
        let canonicalSha256: String?
        let canonicalSize: Int64?
        let frames44100: Int?
        let fingerprint: Print?
        let tags: [String: String]?
        let pictureMime: String?
        let stream: Stream?
        /// For frames without a LAME header: the file they were taken from, and its delay and padding.
        let from: String?
        let startTrim: Int?
        let endTrim: Int?

        enum CodingKeys: String, CodingKey {
            case canonicalSha256 = "canonical_sha256", canonicalSize = "canonical_size", frames44100 = "frames_44100"
            case fingerprint, tags, pictureMime = "picture_mime", from, startTrim = "start_trim", endTrim = "end_trim"
            case stream
        }
    }

    /// The first audio stream as the desktop's ffprobe describes it.
    struct Stream: Decodable {
        let codec: String
        let channels: Int
        let sampleRate: Int
        let bitsPerSample: Int
        let bitRate: Int64

        enum CodingKeys: String, CodingKey {
            case codec, channels, sampleRate = "sample_rate", bitsPerSample = "bits_per_sample", bitRate = "bit_rate"
        }
    }

    struct Print: Decodable {
        let text: String
        let raw: [Int32]
        let seconds: Double
    }

    struct Level: Decodable {
        let lufs: Double
        let truePeak: Double

        enum CodingKeys: String, CodingKey { case lufs, truePeak = "true_peak" }
    }

    let files: [String: File]
    let loudness: [String: Level]

    static let folder: URL = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

    static let shared: Expected = {
        let data = try! Data(contentsOf: folder.appendingPathComponent("expected.json"))
        return try! JSONDecoder().decode(Expected.self, from: data)
    }()

    static func file(_ name: String) -> File {
        guard let file = shared.files[name] else { fatalError("expected.json has no \(name)") }
        return file
    }

    /// Every fixture the desktop makes a canonical copy of.
    static var canonicalCases: [String] {
        shared.files.filter { $0.value.canonicalSha256 != nil }.keys.sorted()
    }

    /// Every fixture fpcalc gives a fingerprint for.
    static var fingerprintCases: [String] {
        shared.files.filter { $0.value.fingerprint != nil }.keys.sorted()
    }

    /// The fixtures the desktop's ffmpeg refuses.
    static var refusedCases: [String] {
        shared.files.filter { $0.value.canonicalSha256 == nil }.keys.sorted()
    }
}

func fixture(_ name: String) -> URL {
    Expected.folder.appendingPathComponent(name)
}

/// A path in a folder of its own, so tests that run at the same time never share an output.
func temp(_ name: String) -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("RPMMediaTests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent(name)
}
