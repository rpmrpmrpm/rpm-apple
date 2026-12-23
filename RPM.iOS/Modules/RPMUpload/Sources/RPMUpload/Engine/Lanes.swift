import Foundation
import RPMKit
import RPMMedia

// A run has three kinds of work that use different parts of the phone: reading and copying a track
// (the disk and the processor), sending it (the network), and what follows its `complete` (the
// processor for the renditions, the loudness and the fingerprint, then the network). Done one after
// another, the network waits while the processor works. So:
//
// - while a track sends, the next one is read and copied (`startAhead`);
// - what follows a track's `complete` is its tail, which runs in the tail lane while the next track
//   sends (`handOff`).
//
// A track is sent one at a time, in the queue's order, and counts as uploaded when its `complete`
// answers. The tails are best effort: a pause skips what is left of them.

/// A track read and copied, ready to send: everything of a track that needs no network.
struct ReadyTrack: Sendable {
    /// The track's work folder. It is removed when the track's tail ends, or when the track is not sent.
    let folder: URL
    let tags: TrackTags
    let cover: Picture?
    let originalSize: Int64
    let audio: ReadyAudio
}

/// The canonical copy of a ready track.
enum ReadyAudio: Sendable {
    case file(CanonicalCopy, extension: String)
    /// MP3 frames: the copy without and with the encoder trims. Which one is sent depends on what the
    /// account holds when the track is sent (`CopyChoice`), and a track read ahead is read before the
    /// track before it lands, so the choice is made in `copy(holdings:)` at the time of sending.
    case mp3(plain: CanonicalCopy, trimmed: CanonicalCopy?, startTrim: Int)

    func copy(holdings: Holdings) -> (copy: CanonicalCopy, extension: String) {
        switch self {
        case .file(let copy, let ext):
            return (copy, ext)
        case .mp3(let plain, let trimmed, let startTrim):
            return (CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: startTrim, holdings: holdings), ".mp3")
        }
    }
}

/// The next track, being read and copied while the current one sends.
struct Ahead {
    let id: String
    let task: Task<ReadyTrack, any Error>
}

/// What follows the `complete` of a track: its cover, its renditions, its loudness and its report.
struct Tail: Sendable {
    let ready: ReadyTrack
    let canonical: URL
    let rpmId: String
}

/// A tail in the tail lane.
struct TailJob {
    let id: UUID
    let task: Task<Void, Never>
}

extension UploadEngine {
    /// How many tails may run or wait at once. The track lane waits for room before it hands on another,
    /// so the work files of only a few tracks are on the disk.
    static let tailsKept = 2

    // ── reading and copying ──

    /// Reads the track and makes its canonical copy in a new work folder. Nothing here uses the network.
    ///
    /// The folder is new for each call, not named after the track: a track of an earlier pick can wait
    /// again while the tail of its earlier upload still uses that upload's folder.
    func makeReady(_ queued: QueuedTrack) async throws -> ReadyTrack {
        let files = FileManager.default
        let folder = work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let prepared = try await reader.prepare(queued, in: folder, media: media)
            let audio: ReadyAudio
            do {
                defer { prepared.close() }
                audio = try await canonicalCopies(of: prepared.audio, in: folder)
            }
            return ReadyTrack(folder: folder, tags: prepared.tags, cover: prepared.cover,
                              originalSize: prepared.originalSize, audio: audio)
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    /// The canonical copy. For MP3 frames both copies are made, without and with the encoder trims.
    private func canonicalCopies(of audio: PreparedAudio, in folder: URL) async throws -> ReadyAudio {
        switch audio {
        case .file(let file, let ext):
            return .file(try await media.canonical(of: file, to: folder.appendingPathComponent("canonical" + ext)),
                         extension: ext)
        case .rawMP3(let file, let trims):
            let plain = try await media.canonical(of: file, to: folder.appendingPathComponent("canonical.mp3"))
            var trimmed: CanonicalCopy?
            if trims.start > 0 || trims.end > 0 {
                trimmed = try await media.canonical(ofRawMP3: file, to: folder.appendingPathComponent("trimmed.mp3"),
                                                    trims: trims)
            }
            return .mp3(plain: plain, trimmed: trimmed, startTrim: trims.start)
        }
    }

    /// Starts reading and copying the waiting track after `id`, so it is ready when `id` is through.
    ///
    /// **Only with the permit.** Without it no new track starts, so the copy would wait on the disk for
    /// the app to come back. One track at a time: while one is read ahead, nothing else is.
    func startAhead(after id: String) {
        guard ahead == nil, permit, wanted == .run,
              let next = queue.tracks.first(where: { $0.state == .waiting && $0.id != id }) else { return }
        ahead = Ahead(id: next.id, task: Task { try await self.makeReady(next) })
    }

    /// The track read ahead, when it is `id`, or nil. A failure while it was read is the track's
    /// failure and is thrown here, in the track's try.
    func takeAhead(_ id: String) async throws -> ReadyTrack? {
        guard let ahead, ahead.id == id else { return nil }
        self.ahead = nil
        return try await ahead.task.value
    }

    /// Throws away the track read ahead when it no longer waits (Stop, or a new pick without it).
    func dropAheadUnlessWaiting() async {
        guard let ahead, track(ahead.id)?.state != .waiting else { return }
        await dropAhead()
    }

    /// Throws away the track read ahead and its work folder, after it is through.
    func dropAhead() async {
        guard let ahead else { return }
        self.ahead = nil
        if let ready = try? await ahead.task.value { try? FileManager.default.removeItem(at: ready.folder) }
    }

    // ── the tail lane ──

    /// Gives a track's tail to the tail lane and returns, so the next track can send. The lane runs
    /// the tails one after another, in the order they come. Waits while ``tailsKept`` tails run or
    /// wait. The tail removes the track's work folder when it ends.
    func handOff(_ tail: Tail) async {
        await waitForTails(fewerThan: Self.tailsKept)
        let previous = tails.last?.task
        let id = UUID()
        let task = Task {
            await previous?.value
            await self.sendTail(tail)
            try? FileManager.default.removeItem(at: tail.ready.folder)
            self.tailEnded(id)
        }
        tails.append(TailJob(id: id, task: task))
    }

    private func tailEnded(_ id: UUID) {
        tails.removeAll { $0.id == id }
        // Wakes ``waitForTails(fewerThan:)``.
        poke()
    }

    /// The track lane waits here until fewer than `limit` tails run or wait.
    ///
    /// **The wait shows in `phase`.** A tail does not set the phase (``tailCheckpoint()``). While the
    /// track lane waits here it does nothing else, so it runs its own checkpoint: when the tails wait
    /// for the network, the phase says so. A halt is not thrown here. The track before has landed, and
    /// the tails see the halt themselves and end.
    func waitForTails(fewerThan limit: Int) async {
        while tails.count >= limit {
            try? await checkpoint(betweenTracks: false)
            // The checkpoint can wait. A tail that ends during that wait wakes that wait, not the next
            // one, so the count is read again here.
            if tails.count < limit { return }
            // No time limit: a tail pokes when it ends, and a wait for the network is the checkpoint's,
            // which has its own.
            await waitForChange(upTo: nil)
        }
    }

    /// Returns when every tail has ended. Each tail waits for the one before it, so the last one ends
    /// last. It leaves the phase alone: the run has set its last phase.
    func drainTails() async {
        while let last = tails.last { await last.task.value }
    }

    /// Ends the lanes before the run ends: the tails, the track read ahead and the report sender. The
    /// next run's `clearWork()` is safe only because nothing of this run uses the work folder by then.
    func endLanes() async {
        await drainTails()
        await dropAhead()
        await reportSending?.value
    }

    // ── fingerprint reports ──

    /// Sends the full batches of reports in a task of its own, so a slow answer does not hold up a
    /// track or a tail. One sender at a time. What is left is sent when the run ends (`sendReports`).
    func sendFullReports() {
        guard reportSending == nil, reports.count >= Self.reportBatch else { return }
        reportSending = Task {
            while self.reports.count >= Self.reportBatch, self.wanted != .ended,
                  self.blocker(betweenTracks: false) == nil, !Task.isCancelled {
                let batch = Array(self.reports.prefix(Self.reportBatch))
                self.reports.removeFirst(batch.count)
                try? await self.cloud.reportFingerprints(batch)
            }
            self.reportSending = nil
        }
    }
}
