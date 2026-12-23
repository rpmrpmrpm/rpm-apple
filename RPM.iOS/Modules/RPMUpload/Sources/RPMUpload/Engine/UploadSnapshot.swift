import Foundation
import os
import RPMKit

/// What the upload is doing, for the screens. The engine makes a new one after every change.
public struct UploadSnapshot: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Nothing is queued, or the queue has not been started.
        case idle
        /// Reading what the account holds before the first track.
        case checking
        case uploading
        case paused(PauseReason)
        case waiting(Wait)
        /// The store has no room for the next track. The rest of the queue waits.
        case storageFull
        /// No track is waiting.
        case finished
    }

    public enum PauseReason: Sendable, Equatable {
        /// The person paused it. It does not start again by itself.
        case person
        /// The system ended the background time. It starts again when the app is in the foreground.
        case system
    }

    public enum Wait: Sendable, Equatable {
        /// The phone is on mobile data and uploads over mobile data are off.
        case wifi
        /// The phone is offline.
        case network
        /// The next track starts only while the app is in the foreground or a continued task runs.
        case foreground
        /// What the account holds could not be read. The engine asks again.
        case listing
        /// rpm cloud did not answer, or answered with a failure of its own, on every try of a track.
        /// The engine asks again, and the track gets new tries when the service answers.
        case service
    }

    public enum Stage: Sendable, Equatable {
        case preparing
        case uploading
    }

    /// The track in progress.
    public struct Current: Sendable, Equatable {
        public let trackId: String
        public let title: String?
        public let artist: String?
        public let stage: Stage
        /// How much of the audio has been sent, from 0 to 1.
        public let fraction: Double

        public init(trackId: String, title: String?, artist: String?, stage: Stage, fraction: Double) {
            self.trackId = trackId
            self.title = title
            self.artist = artist
            self.stage = stage
            self.fraction = fraction
        }
    }

    /// Where the tracks of the pick come from.
    public enum Source: Sendable, Equatable {
        case none
        case library
        case files
        case both
    }

    /// A track of the pick that is in rpm cloud.
    public struct Done: Sendable, Equatable {
        public let trackId: String
        public let title: String?
        public let artist: String?
        /// The account held it already, and nothing was uploaded.
        public let known: Bool

        public init(trackId: String, title: String?, artist: String?, known: Bool) {
            self.trackId = trackId
            self.title = title
            self.artist = artist
            self.known = known
        }
    }

    public struct Failed: Sendable, Equatable {
        public let trackId: String
        public let title: String?
        /// A strings key.
        public let reason: String
        /// The same file would fail again, so it is not offered to try again.
        public let permanent: Bool

        public init(trackId: String, title: String?, reason: String, permanent: Bool) {
            self.trackId = trackId
            self.title = title
            self.reason = reason
            self.permanent = permanent
        }
    }

    public let phase: Phase
    /// The tracks of the newest pick (`UploadQueue.pickStart`). The counts below are of the same tracks.
    public let total: Int
    /// Done tracks that were uploaded.
    public let uploaded: Int
    /// Done tracks the account held already.
    public let known: Int
    public let failed: [Failed]
    public let current: Current?
    /// The audio sent in this run, for the time-left estimate.
    public let sentBytes: Int64
    /// The audio of the pick sent so far, for the sizes the sheet shows: the estimated audio of the
    /// tracks that were uploaded, and the part of the current track already sent. Unlike `sentBytes` it
    /// does not start again at 0 with a new run.
    public let pickSentBytes: Int64
    /// An estimate of the audio still to send for the waiting tracks.
    public let bytesLeft: Int64
    public let quota: CloudQuota?
    /// The person allowed uploads over mobile data.
    public let overMobileData: Bool
    public let source: Source
    /// The work that follows the `complete` of a track in rpm cloud still runs: its cover, its
    /// renditions, its loudness. The background time is held for it as for a track in progress
    /// (``ProgressUnits/holdsBackgroundTime(_:)``).
    public let finishing: Bool

    /// No upload: what the screens show before the engine's first snapshot.
    public static let idle = UploadSnapshot(phase: .idle, total: 0, uploaded: 0, known: 0, failed: [], current: nil,
                                            sentBytes: 0, pickSentBytes: 0, bytesLeft: 0, quota: nil,
                                            overMobileData: false, source: .none, finishing: false)

    public init(phase: Phase, total: Int, uploaded: Int, known: Int, failed: [Failed], current: Current?,
                sentBytes: Int64, pickSentBytes: Int64, bytesLeft: Int64, quota: CloudQuota?, overMobileData: Bool,
                source: Source, finishing: Bool) {
        self.phase = phase
        self.total = total
        self.uploaded = uploaded
        self.known = known
        self.failed = failed
        self.current = current
        self.sentBytes = sentBytes
        self.pickSentBytes = pickSentBytes
        self.bytesLeft = bytesLeft
        self.quota = quota
        self.overMobileData = overMobileData
        self.source = source
        self.finishing = finishing
    }

    /// The counts of a queue's newest pick. The engine works them out when the queue changes, not for each
    /// snapshot, because progress makes a snapshot for every 1% of a file and the queue can hold thousands
    /// of tracks.
    struct Tally: Sendable {
        var total = 0
        var uploaded = 0
        var known = 0
        var failed: [Failed] = []
        /// The estimated audio of the waiting tracks.
        var waitingBytes: Int64 = 0
        /// The estimated audio of the tracks that were uploaded.
        var uploadedBytes: Int64 = 0
        var overMobileData = false
        var source = Source.none

        static func of(_ queue: UploadQueue) -> Tally {
            let pick = queue.tracks[UploadEngine.pickRange(queue)]
            var tally = Tally(total: pick.count, overMobileData: queue.overMobileData)
            var library = false
            var files = false
            for track in pick {
                switch track.origin {
                case .library: library = true
                case .file: files = true
                }
                switch track.state {
                case .done(let done):
                    if done.known {
                        tally.known += 1
                    } else {
                        tally.uploaded += 1
                        tally.uploadedBytes += max(0, track.facts?.estimatedBytes ?? 0)
                    }
                case .failed(let reason, let permanent):
                    tally.failed.append(Failed(trackId: track.id, title: track.facts?.title ?? track.name,
                                               reason: reason, permanent: permanent))
                case .waiting:
                    tally.waitingBytes += max(0, track.facts?.estimatedBytes ?? 0)
                }
            }
            tally.source = library ? (files ? .both : .library) : (files ? .files : .none)
            return tally
        }
    }

    /// The snapshot of a queue's counts. `inFlight` is the part of the current track's audio already sent;
    /// it is counted in `sentBytes` and taken off `bytesLeft`.
    static func of(_ tally: Tally, phase: Phase, current: Current?, sentBytes: Int64, inFlight: Int64,
                   quota: CloudQuota?, finishing: Bool) -> UploadSnapshot {
        UploadSnapshot(phase: phase, total: tally.total, uploaded: tally.uploaded, known: tally.known,
                       failed: tally.failed, current: current, sentBytes: sentBytes,
                       pickSentBytes: tally.uploadedBytes + inFlight, bytesLeft: max(0, tally.waitingBytes - inFlight), quota: quota,
                       overMobileData: tally.overMobileData, source: tally.source, finishing: finishing)
    }
}

/// Hands each snapshot to every screen that listens. A new listener gets the newest snapshot at once,
/// so a screen that appears later does not wait for the next change.
final class SnapshotFeed: Sendable {
    private struct State: Sendable {
        var latest: UploadSnapshot
        var listeners: [UUID: AsyncStream<UploadSnapshot>.Continuation] = [:]
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ first: UploadSnapshot) {
        state = OSAllocatedUnfairLock(initialState: State(latest: first))
    }

    func stream() -> AsyncStream<UploadSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            // Added and given the newest under one lock, so a snapshot sent meanwhile cannot arrive first
            // and then be replaced by an older one.
            state.withLock { state in
                state.listeners[id] = continuation
                continuation.yield(state.latest)
            }
            continuation.onTermination = { [weak self] _ in
                _ = self?.state.withLock { $0.listeners.removeValue(forKey: id) }
            }
        }
    }

    func send(_ snapshot: UploadSnapshot) {
        state.withLock { state in
            state.latest = snapshot
            for listener in state.listeners.values { listener.yield(snapshot) }
        }
    }
}
