import Foundation
import RPMKit

// The music library's play counts, sent as totals under one device id for the account, as the web's
// import stores another app's plays. The server keeps one row per track and device, so sending a row
// again replaces it and never adds to it.

enum Plays {
    static let deviceId = "import:music-app:library"
    static let batch = 200

    /// The rows not sent yet: done tracks whose facts have plays or a last-played date. A date outside
    /// (0, now] is sent as 0, because one date the server refuses makes it refuse the whole request.
    static func due(_ queue: UploadQueue, now: Int64) -> [(trackId: String, row: TrackPlaysEntry)] {
        queue.tracks.compactMap { track in
            guard case .done(let done) = track.state, !done.playsSent, let facts = track.facts,
                  facts.plays > 0 || facts.lastPlayedAt > 0 else { return nil }
            let lastPlayedAt = facts.lastPlayedAt > 0 && facts.lastPlayedAt <= now ? facts.lastPlayedAt : 0
            return (track.id, TrackPlaysEntry(rpmId: done.rpmId, plays: Int64(max(0, facts.plays)),
                                              lastPlayedAt: lastPlayedAt))
        }
    }
}

extension UploadEngine {
    /// After a track: the rows due are sent when the last waiting track of its record is through, or
    /// when a whole request of them is due.
    func sendPlaysWhenDue(after track: QueuedTrack) async throws {
        let due = Plays.due(queue, now: Int64(now().timeIntervalSince1970))
        guard !due.isEmpty else { return }
        let release = Self.release(of: track)
        let recordThrough = release == nil
            || !queue.tracks.contains { $0.state == .waiting && Self.release(of: $0) == release }
        if recordThrough || due.count >= Plays.batch {
            try await sendPlays(due, gated: true)
        }
    }

    /// Every row due, when the run stops. It does not wait: a row that cannot go now goes in the next run.
    func flushPlays() async {
        try? await sendPlays(Plays.due(queue, now: Int64(now().timeIntervalSince1970)), gated: false)
    }

    /// Sends the rows a request at a time and marks each row sent. Best effort: a request that fails
    /// leaves its rows for later. `gated` sends through the checkpoint; otherwise a request goes only
    /// when the network allows it now, and never after sign-out.
    private func sendPlays(_ rows: [(trackId: String, row: TrackPlaysEntry)], gated: Bool) async throws {
        for start in stride(from: 0, to: rows.count, by: Plays.batch) {
            let batch = rows[start..<min(start + Plays.batch, rows.count)]
            if gated {
                try await checkpoint(betweenTracks: false)
            } else if wanted == .ended || blocker(betweenTracks: false) != nil {
                return
            }
            do {
                try await cloud.sendPlays(deviceId: Plays.deviceId, rows: batch.map(\.row))
            } catch {
                return
            }
            let sent = Set(batch.map(\.trackId))
            var tracks = queue.tracks
            for index in tracks.indices where sent.contains(tracks[index].id) {
                if case .done(var done) = tracks[index].state {
                    done.playsSent = true
                    tracks[index].state = .done(done)
                }
            }
            queue.tracks = tracks
            store.save(queue)
        }
    }

    static func release(of track: QueuedTrack) -> String? {
        track.facts.flatMap { Release.of(albumArtist: $0.albumArtist, artist: $0.artist, album: $0.album) }
    }
}
