import Foundation
import RPMKit
import RPMMedia
@testable import RPMUpload

// Stand-ins for the server, the media module, the sources, the transfers and the network, so the whole
// sequence runs with `swift test`. FakeCloud and FakeTransfers write into one log, in the order the calls
// arrive, as the web's test does with its `calls` list.

/// A value shared with `@Sendable` closures, behind a lock.
final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    func change<R>(_ body: (inout T) throws -> R) rethrows -> R { try lock.withLock { try body(&stored) } }
}

final class Log: @unchecked Sendable {
    private let entries = Locked<[String]>([])
    func add(_ entry: String) { entries.change { $0.append(entry) } }
    var all: [String] { entries.value }
}

extension CloudQuota {
    static func used(_ used: Int64, of total: Int64, unlimited: Bool = false) -> CloudQuota {
        CloudQuota(usedBytes: used, quotaBytes: total, fileCount: 0, unlimited: unlimited, supporter: unlimited,
                   tester: false, store: nil)
    }
    static let room = CloudQuota.used(0, of: 100_000_000)
}

extension UploadSlot {
    static func upload(_ tag: String = "", expires: Int = 900) -> UploadSlot {
        UploadSlot(status: .upload, sidecarUrl: URL(string: "https://s/sidecar\(tag)")!, expiresInSeconds: expires,
                   blobUrl: URL(string: "https://s/blob\(tag)")!, checksumSha256: "sum", challengeId: nil, nonce: nil,
                   ranges: nil)
    }

    static func challenge(nonce: Data, ranges: [ByteRange]) -> UploadSlot {
        UploadSlot(status: .challenge, sidecarUrl: URL(string: "https://s/sidecar")!, expiresInSeconds: 900,
                   blobUrl: nil, checksumSha256: nil, challengeId: "c", nonce: nonce.base64EncodedString(),
                   ranges: ranges)
    }
}

final class FakeCloud: UploadCloud, @unchecked Sendable {
    struct Handlers {
        var ownTracks: @Sendable () async throws -> [CloudTrack] = { [] }
        var quota: @Sendable () async throws -> CloudQuota = { .room }
        var verify: @Sendable ([String]) async throws -> [String: Bool] = { ids in
            Dictionary(ids.map { ($0, true) }, uniquingKeysWith: { a, _ in a })
        }
        var beginUpload: @Sendable (UploadInit) async throws -> UploadSlot = { _ in .upload() }
        var completeUpload: @Sendable (UploadComplete) async throws -> CloudQuota = { _ in .room }
        var artSlot: @Sendable (String) async throws -> URL = { _ in URL(string: "https://s/art")! }
        var renditionStored: @Sendable (Int) async throws -> Void = { _ in }
        var sendPlays: @Sendable () async throws -> Void = {}
        var ownPlaylists: @Sendable () async throws -> [CloudPlaylist] = { [] }
        var putPlaylist: @Sendable (CloudPlaylist, Int64?) async throws -> Int64 = { _, _ in 1 }
        var reportFingerprints: @Sendable () async throws -> Void = {}
    }

    let log: Log
    let on = Locked(Handlers())
    let inits = Locked<[UploadInit]>([])
    let completes = Locked<[UploadComplete]>([])
    let proofs = Locked<[(id: String, answers: [String])]>([])
    let reports = Locked<[[FingerprintReport]]>([])
    let plays = Locked<[(deviceId: String, rows: [TrackPlaysEntry])]>([])
    let playlistsPut = Locked<[(playlist: CloudPlaylist, ifUnchangedSince: Int64?)]>([])

    init(log: Log) { self.log = log }

    func ownTracks() async throws -> [CloudTrack] { log.add("ownTracks"); return try await on.value.ownTracks() }
    func quota() async throws -> CloudQuota { log.add("quota"); return try await on.value.quota() }
    func verify(_ rpmIds: [String]) async throws -> [String: Bool] {
        log.add("verify \(rpmIds.joined(separator: ","))")
        return try await on.value.verify(rpmIds)
    }
    func beginUpload(_ request: UploadInit) async throws -> UploadSlot {
        log.add("beginUpload")
        inits.change { $0.append(request) }
        return try await on.value.beginUpload(request)
    }
    func prove(challengeId: String, answers: [String]) async throws {
        log.add("prove")
        proofs.change { $0.append((challengeId, answers)) }
    }
    func completeUpload(_ request: UploadComplete) async throws -> CloudQuota {
        log.add("completeUpload")
        completes.change { $0.append(request) }
        return try await on.value.completeUpload(request)
    }
    func artSlot(key: String, contentType: String) async throws -> URL {
        log.add("artSlot")
        return try await on.value.artSlot(key)
    }
    func renditionSlot(rpmId: String, rate: Int) async throws -> URL {
        log.add("renditionSlot \(rate)")
        return URL(string: "https://s/rendition/\(rate)")!
    }
    func renditionStored(rpmId: String, rate: Int) async throws {
        log.add("renditionStored \(rate)")
        try await on.value.renditionStored(rate)
    }
    func sendLoudness(rpmId: String, lufs: Double, truePeak: Double) async throws { log.add("sendLoudness") }
    func reportFingerprints(_ items: [FingerprintReport]) async throws {
        log.add("reportFingerprints \(items.count)")
        try await on.value.reportFingerprints()
        reports.change { $0.append(items) }
    }
    func sendPlays(deviceId: String, rows: [TrackPlaysEntry]) async throws {
        log.add("sendPlays \(rows.count)")
        plays.change { $0.append((deviceId, rows)) }
        try await on.value.sendPlays()
    }
    func ownPlaylists() async throws -> [CloudPlaylist] {
        log.add("ownPlaylists")
        return try await on.value.ownPlaylists()
    }
    func putPlaylist(_ playlist: CloudPlaylist, ifUnchangedSince: Int64?) async throws -> Int64 {
        log.add("putPlaylist \(playlist.name)")
        playlistsPut.change { $0.append((playlist, ifUnchangedSince)) }
        return try await on.value.putPlaylist(playlist, ifUnchangedSince)
    }
}

final class FakeTransfers: Transfers, @unchecked Sendable {
    let log: Log
    /// Called for each PUT before it is logged as done; throw to fail it.
    let handler = Locked<@Sendable (URL) async throws -> Void>({ _ in })
    /// The bytes of each file sent, by address.
    let sent = Locked<[URL: Data]>([:])
    /// Whether each PUT was allowed over mobile data, in order.
    let mobile = Locked<[Bool]>([])

    init(log: Log) { self.log = log }

    func put(_ file: URL, to address: URL, contentType: String, checksum: String?, overMobileData: Bool,
             progress: @escaping @Sendable (Double) -> Void) async throws {
        try await handler.value(address)
        let bytes = try Data(contentsOf: file)
        sent.change { $0[address] = bytes }
        mobile.change { $0.append(overMobileData) }
        log.add("PUT \(address.absoluteString)" + (checksum.map { " \($0)" } ?? ""))
        progress(1)
    }
}

final class FakeMedia: UploadMedia, @unchecked Sendable {
    /// The canonical copy's bytes and hash for each source file name; "a"*64 over three bytes by default.
    let copies = Locked<[String: (bytes: Data, sha256: String)]>([:])
    let trimmedCopy = Locked<(bytes: Data, sha256: String)>((Data([9, 9, 9]), String(repeating: "t", count: 64)))
    let canonicalCalls = Locked(0)
    let failure = Locked<(any Error)?>(nil)
    let print = Locked(Fingerprint(text: "", raw: [], seconds: 0))
    /// Called before each rendition is written, with its rate.
    let onRendition = Locked<@Sendable (Int) async -> Void>({ _ in })

    func canonical(of source: URL, to output: URL) async throws -> CanonicalCopy {
        canonicalCalls.change { $0 += 1 }
        if let failure = failure.value { throw failure }
        let copy = copies.value[source.lastPathComponent] ?? (Data([1, 2, 3]), String(repeating: "a", count: 64))
        try copy.bytes.write(to: output)
        return CanonicalCopy(url: output, sha256: copy.sha256, size: Int64(copy.bytes.count))
    }

    func canonical(ofRawMP3 source: URL, to output: URL, trims: GaplessTrims) async throws -> CanonicalCopy {
        let copy = trimmedCopy.value
        try copy.bytes.write(to: output)
        return CanonicalCopy(url: output, sha256: copy.sha256, size: Int64(copy.bytes.count))
    }

    func tags(of file: URL) async throws -> FileTags {
        FileTags(entries: [], duration: 0, picture: nil, codec: "", channels: 0, sampleRate: 0, bitsPerSample: 0, bitRate: 0)
    }

    func fingerprint(of file: URL) async throws -> Fingerprint { print.value }

    func rendition(of file: URL, to output: URL, kilobits: Int, seconds: Double) async throws {
        await onRendition.value(kilobits)
        try Data([UInt8(kilobits % 256)]).write(to: output)
    }

    func loudness(of file: URL) async throws -> Loudness? { Loudness(lufs: -14.5, truePeak: 0.9) }
}

/// Gives each queued track a small file and the tags set for it.
final class FakeReader: TrackReader, @unchecked Sendable {
    struct Source {
        var tags = TrackTags([.title: .text("Song"), .artist: .text("ABBA")])
        var cover: Picture?
        var audio: ((URL) throws -> PreparedAudio)?
        var failure: (any Error)?
    }

    let sources = Locked<[String: Source]>([:])
    let prepares = Locked<[String]>([])
    let closes = Locked(0)
    /// Called at the start of each prepare, with the track's id.
    let onPrepare = Locked<@Sendable (String) async -> Void>({ _ in })

    func set(_ id: String, _ change: (inout Source) -> Void) {
        sources.change { change(&$0[id, default: Source()]) }
    }

    func prepare(_ track: QueuedTrack, in folder: URL, media: any UploadMedia) async throws -> PreparedTrack {
        prepares.change { $0.append(track.id) }
        await onPrepare.value(track.id)
        let source = sources.value[track.id] ?? Source()
        if let failure = source.failure { throw failure }
        let audio: PreparedAudio
        if let make = source.audio {
            audio = try make(folder)
        } else {
            let file = folder.appendingPathComponent(track.name)
            try Data([0, 1, 2, 3, 4, 5, 6, 7]).write(to: file)
            audio = .file(file, extension: ".m4a")
        }
        return PreparedTrack(audio: audio, originalSize: 8, tags: source.tags, cover: source.cover,
                             close: { [closes] in closes.change { $0 += 1 } })
    }
}

final class FakeNetwork: NetworkState, @unchecked Sendable {
    private let reach = Locked(Reach.freely)
    private let listeners = Locked<[UUID: AsyncStream<Reach>.Continuation]>([:])

    var now: Reach { reach.value }

    var changes: AsyncStream<Reach> {
        AsyncStream { continuation in
            let id = UUID()
            listeners.change { $0[id] = continuation }
            continuation.onTermination = { [listeners] _ in listeners.change { $0[id] = nil } }
        }
    }

    func set(_ next: Reach) {
        reach.value = next
        for listener in listeners.value.values { listener.yield(next) }
    }

    /// A change that sends no report, as when iOS leaves one out or a doubt about the line runs out.
    func quietly(_ next: Reach) {
        reach.value = next
    }
}

/// A clock the test moves on by hand.
final class FakeClock: @unchecked Sendable {
    let date = Locked(Date(timeIntervalSince1970: 1_800_000_000))
    func advance(_ seconds: TimeInterval) { date.change { $0 += seconds } }
}

/// One engine with its fakes and a fresh folder.
struct Rig: Sendable {
    let log = Log()
    let cloud: FakeCloud
    let transfers: FakeTransfers
    let media = FakeMedia()
    let reader = FakeReader()
    let network = FakeNetwork()
    let clock = FakeClock()
    let folder: URL
    let store: UploadStore
    /// Shared by every engine of the rig, so a second engine never mints an id the first one used.
    let ids = Locked(0)
    /// The waits the engines asked for, in order.
    let sleeps = Locked<[Duration]>([])

    init(account: String = "acc-1") {
        cloud = FakeCloud(log: log)
        transfers = FakeTransfers(log: log)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("engine-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = UploadStore(folder: folder, account: account)
    }

    var work: URL { folder.appendingPathComponent("work") }

    func engine(media: (any UploadMedia)? = nil, reader: (any TrackReader)? = nil) -> UploadEngine {
        let (clock, ids, sleeps) = (clock, ids, sleeps)
        return UploadEngine(account: "acc-1", cloud: cloud, media: media ?? self.media, reader: reader ?? self.reader,
                            transfers: transfers, network: network, store: store, work: work,
                            playlistLabel: "this phone", now: { clock.date.value },
                            sleep: { duration in
                                sleeps.change { $0.append(duration) }
                                // A wait for the network looks again after each of these. Returning at
                                // once would make a waiting engine spin.
                                if duration == UploadEngine.networkRecheck { try? await Task.sleep(for: .milliseconds(1)) }
                            },
                            mint: { ids.change { $0 += 1; return "new-id-\($0)" } })
    }

    /// Starts the stored queue on an engine in the foreground and returns when the run has ended.
    @discardableResult
    func run(_ engine: UploadEngine? = nil) async -> UploadEngine {
        let engine = engine ?? self.engine()
        await engine.setPermit(true)
        await engine.start()
        await engine.settled()
        return engine
    }

    /// Queues the tracks, as an earlier launch would have left them.
    func queue(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist] = []) {
        var queue = UploadQueue(account: "acc-1")
        queue.tracks = tracks
        queue.playlists = playlists
        store.save(queue)
    }

    func stored() -> UploadQueue { UploadStore(folder: folder, account: "acc-1").load() }
}

func libraryTrack(_ id: UInt64, title: String = "Song", album: String? = "Arrival", track: Int = 1,
                  plays: Int = 0) -> QueuedTrack {
    let facts = LibraryFacts(title: title, artist: "ABBA", albumArtist: "ABBA", album: album, genre: nil,
                             composer: nil, trackNumber: track, trackCount: 0, discNumber: 0, discCount: 0, year: 0,
                             explicit: false, duration: 200, plays: plays, lastPlayedAt: 0,
                             fileExtension: ".m4a", estimatedBytes: 3)
    return QueuedTrack(origin: .library(persistentID: id), name: "\(title).m4a", facts: facts)
}

/// The tags of a song on ABBA's Arrival, as the reader would give them.
func onArrival(_ track: Int = 1, album: String = "Arrival", title: String = "Song") -> TrackTags {
    TrackTags([.title: .text(title), .artist: .text("ABBA"), .albumArtist: .text("ABBA"), .album: .text(album),
               .trackNumber: .whole(track), .durationSeconds: .real(200)])
}

/// A copy the account stores of the test audio ("a"*64), on ABBA's record with the given name.
func stored(_ rpmId: String, album: String = "Arrival", track: Int = 1, sha256: String = String(repeating: "a", count: 64),
            seconds: Double = 200, title: String = "Song") -> CloudTrack {
    var tags = CloudTrackTags()
    tags.albumArtist = "ABBA"
    tags.trackNumber = track
    tags.durationSeconds = seconds
    return CloudTrack(rpmId: rpmId, sha256: sha256, title: title, artist: "ABBA", album: album, tags: tags)
}

struct TimedOut: Error {}

/// Polls until the engine's snapshot meets the condition, for up to five seconds.
@discardableResult
func until(_ engine: UploadEngine, _ condition: @Sendable (UploadSnapshot) -> Bool) async throws -> UploadSnapshot {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        let snapshot = await engine.snapshot()
        if condition(snapshot) { return snapshot }
        try await Task.sleep(for: .milliseconds(2))
    }
    throw TimedOut()
}

/// Polls until the value is there, for up to five seconds.
func value<T: Sendable>(_ read: @Sendable () -> T?) async throws -> T {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if let value = read() { return value }
        try await Task.sleep(for: .milliseconds(2))
    }
    throw TimedOut()
}
