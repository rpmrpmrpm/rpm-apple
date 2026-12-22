import Foundation
import RPMKit
import RPMMedia

/// Whether the phone can reach the network, and when that changes. `NetworkReach` is the real one.
public protocol NetworkState: Sendable {
    var now: Reach { get }
    var changes: AsyncStream<Reach> { get }
}

extension NetworkReach: NetworkState {}

/// The store has no room for the track. The run stops; `needed` is the size of the track that met it.
struct StorageFull: Error {
    let needed: Int64
}

/// Uploads one account's queue from this phone into rpm cloud, track by track, as the web importer
/// does. It reaches the server only through `cloud`, which holds that account's token, and keeps the
/// queue in `store`.
public actor UploadEngine {
    let account: String
    let cloud: any UploadCloud
    let media: any UploadMedia
    let reader: any TrackReader
    let transfers: any Transfers
    let network: any NetworkState
    let store: UploadStore
    /// Where each track's working files go while it is in progress.
    let work: URL
    /// Added to a playlist's name when the name is taken.
    let playlistLabel: String
    let now: @Sendable () -> Date
    let sleep: @Sendable (Duration) async throws -> Void
    let mint: @Sendable () -> String

    var queue: UploadQueue
    /// What the account holds: the listing at the start of the run, and every track the run completes.
    var holdings = Holdings(tracks: [])
    /// Nil when it could not be read; the server then refuses a track that does not fit.
    var quota: CloudQuota?
    /// The covers sent in this run, by key.
    var coversDone: Set<String> = []
    /// Fingerprint reports waiting to be sent.
    var reports: [FingerprintReport] = []
    /// The canonical size of the track in progress, for a full store the server reports.
    var sizeInProgress: Int64?

    public init(account: String, cloud: any UploadCloud, media: any UploadMedia, reader: any TrackReader,
                transfers: any Transfers, network: any NetworkState, store: UploadStore, work: URL,
                playlistLabel: String, now: @escaping @Sendable () -> Date = { Date() },
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                mint: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }) {
        self.account = account
        self.cloud = cloud
        self.media = media
        self.reader = reader
        self.transfers = transfers
        self.network = network
        self.store = store
        self.work = work
        self.playlistLabel = playlistLabel
        self.now = now
        self.sleep = sleep
        self.mint = mint
        self.queue = store.load()
    }

    func track(_ id: String) -> QueuedTrack? {
        queue.tracks.first { $0.id == id }
    }

    /// Changes one track and writes the queue.
    func change(_ id: String, _ body: (inout QueuedTrack) -> Void) {
        guard let index = queue.tracks.firstIndex(where: { $0.id == id }) else { return }
        body(&queue.tracks[index])
        store.save(queue)
    }

    /// The tracks this queue has finished, so a second copy of their audio is found even when the listing
    /// was read before they were uploaded.
    func holdDoneTracks() {
        for case .done(let done) in queue.tracks.map(\.state)
        where !holdings.copies(of: done.sha256).contains(where: { $0.rpmId == done.rpmId }) {
            holdings.add(rpmId: done.rpmId, sha256: done.sha256, copy: done.copy, song: done.song)
        }
    }

    /// Works through the waiting tracks once, with no gates.
    func runForTesting() async {
        holdings = Holdings(tracks: (try? await cloud.ownTracks()) ?? [])
        holdDoneTracks()
        quota = try? await cloud.quota()
        coversDone = []
        for id in queue.tracks.filter({ $0.state == .waiting }).map(\.id) {
            do {
                try await uploadWithTries(id)
            } catch let full as StorageFull {
                queue.neededBytes = full.needed
                store.save(queue)
                break
            } catch {
                break
            }
        }
        await sendReports()
    }
}
