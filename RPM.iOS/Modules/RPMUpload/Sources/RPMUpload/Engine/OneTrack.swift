import CryptoKit
import Foundation
import os
import RPMKit
import RPMMedia

// One track, in the order of the desktop's CloudSyncService.Upload and the web's importRow: the
// canonical copy, the check for a copy the account holds, init, the sidecar, the blob or the proof,
// complete, and then the parts that are best effort. A track counts as uploaded when complete has
// answered, and not before.

/// An answer from the server that lacks a part the sequence needs.
/// An upload address that has expired, or would before the transfer starts. `init` is asked again.
struct AddressExpired: Error {}

struct IncompleteAnswer: Error, CustomStringConvertible {
    let description: String
}

extension UploadEngine {
    static let tries = 3
    /// The waits before the second and the third try.
    static let pausesBeforeTry: [Duration] = [.seconds(5), .seconds(15)]
    static let headKilobits = 96
    static let headSeconds = 3.0
    static let headRate = -1
    static let freeKilobits = 128
    static let maxCoverBytes = 12 * 1024 * 1024
    static let reportBatch = 8
    /// About a minute of fingerprint. The store files nothing shorter: it would match too much.
    static let minReportFrames = 420
    /// An upload address is not used in its last minute, so a PUT does not start just before it expires.
    static let addressMargin: TimeInterval = 60
    /// How many times init is asked again for addresses that expired before they were used.
    static let addressAsks = 3

    /// Uploads one track, with up to three tries, 5 and then 15 seconds apart. A failure the same bytes
    /// would meet again fails the track at once. A failure while the network does not allow uploads uses
    /// no try: the next checkpoint waits. When the last try met a failure of the service, the service is
    /// asked whether it answers at all: if it does not, the run waits for it and the track gets new tries,
    /// so an outage or a refused token does not fail track after track. If it answers at once, the
    /// failure was the track's. Throws `StorageFull` or `Halted`; every other failure is written to the
    /// track.
    func uploadWithTries(_ id: String) async throws {
        var attempt = 1
        while true {
            try haltIfWanted()
            do {
                try await uploadOne(id)
                return
            } catch let halted as Halted {
                throw halted
            } catch is CancellationError where putCancelled {
                // The engine cancelled the PUT. A pause taken back before the run saw it costs no try.
                try haltIfWanted()
            } catch let full as StorageFull {
                throw full
            } catch let failure where Self.meansStorageFull(failure) {
                throw StorageFull(needed: sizeInProgress ?? 0)
            } catch let failure where Self.isNetwork(failure) && blocker(betweenTracks: false) != nil {
                // Says nothing about the track.
            } catch {
                // A cancelled run (only `end()` cancels it) fails no track: the client's cancellation
                // error is not a `CancellationError`.
                if Task.isCancelled { try haltIfWanted() }
                let (key, permanent) = Failure.classify(Self.words(of: error))
                if !permanent, attempt < Self.tries {
                    await waitForChange(upTo: Self.pausesBeforeTry[attempt - 1])
                    attempt += 1
                    continue
                }
                if !permanent, Self.isService(error), try await serviceWasDown() {
                    attempt = 1
                    continue
                }
                change(id) { $0.state = .failed(reason: key, permanent: permanent) }
                return
            }
        }
    }

    /// Asks the service for the quota until it answers: 5, 10, 20 and then every 60 seconds, or sooner
    /// when something changes. True when it did not answer at the first ask.
    private func serviceWasDown() async throws -> Bool {
        var failures = 0
        while true {
            try await checkpoint(betweenTracks: false)
            do {
                quota = try await cloud.quota()
                break
            } catch {
                if Task.isCancelled { try haltIfWanted() }
                phase = .waiting(.service)
                await waitForChange(upTo: Self.listingDelay(after: failures))
                failures += 1
            }
        }
        if failures > 0 { phase = .uploading }
        return failures > 0
    }

    private func uploadOne(_ id: String) async throws {
        guard let queued = track(id) else { return }
        let files = FileManager.default
        let folder = work.appendingPathComponent(Self.folderName(id), isDirectory: true)
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }

        sizeInProgress = nil
        let prepared = try await reader.prepare(queued, in: folder, media: media)
        let made: (copy: CanonicalCopy, extension: String)
        do {
            defer { prepared.close() }
            made = try await canonicalCopy(of: prepared.audio, in: folder)
        }
        let canonical = made.copy
        let ext = made.extension
        sizeInProgress = canonical.size

        let tags = prepared.tags
        current = UploadSnapshot.Current(trackId: id, title: Self.filled(tags.text(.title)) ?? current?.title,
                                         artist: Self.filled(tags.text(.artist)) ?? current?.artist,
                                         stage: .preparing, fraction: 0)
        let release = Release.of(albumArtist: tags.text(.albumArtist), artist: tags.text(.artist), album: tags.text(.album))
        let position = (track: max(0, tags.whole(.trackNumber)), disc: max(0, tags.whole(.discNumber)))
        let song = Self.songKey(tags)

        // The account may already hold this track, from a desktop, an earlier run or earlier in this one.
        // The same audio on another record is another track: it is uploaded as itself, and the store
        // asks for proof instead of the bytes.
        let candidate = StoredCopy(rpmId: "", release: release, track: position.track, disc: position.disc)
        if let known = Release.sameReleaseCopy(holdings.copies(of: canonical.sha256), track: candidate,
                                               ownId: queued.rpmId ?? tags.text(.rpmId))
            ?? holdings.sameSong(title: tags.text(.title), artist: tags.text(.artist), album: tags.text(.album),
                                 duration: tags.real(.durationSeconds), track: position.track, disc: position.disc),
            try await verified(known) {
            // Held under the id this queue chose for the track: its complete answered and the app ended
            // before the track was saved as done. It is this phone's upload, and its tail is sent now.
            let own = known == queued.rpmId
            let copy = StoredCopy(rpmId: known, release: release, track: position.track, disc: position.disc)
            change(id) { $0.state = .done(DoneTrack(rpmId: known, sha256: canonical.sha256, known: !own, copy: copy,
                                                    song: song, playsSent: false)) }
            if !holdings.copies(of: canonical.sha256).contains(where: { $0.rpmId == known }) {
                holdings.add(rpmId: known, sha256: canonical.sha256, copy: copy, song: own ? song : nil)
            }
            if own { await sendTail(of: prepared, canonical: canonical.url, rpmId: known, folder: folder) }
            return
        }

        // After the check above: a track the account holds takes no room, so a full account still finds it.
        if let quota, !quota.unlimited, quota.usedBytes + canonical.size > quota.quotaBytes {
            throw StorageFull(needed: canonical.size)
        }

        // Kept before init, so a track stopped between init and complete is sent again under the same id.
        let rpmId = queued.rpmId ?? TrackIds.idFor(fileId: tags.text(.rpmId), mint: mint)
        if queued.rpmId == nil { change(id) { $0.rpmId = rpmId } }

        let path = Filing.relativePath(tags, fileName: queued.name, extension: ext)
        let sidecar = folder.appendingPathComponent("sidecar.json")
        try Sidecar.json(tags: tags, rpmId: rpmId, path: path, extension: ext, art: prepared.cover).write(to: sidecar)
        let request = UploadInit(rpmId: rpmId, sha256: canonical.sha256, canonicalSize: canonical.size,
                                 originalSize: prepared.originalSize, extension: ext, title: tags.text(.title),
                                 artist: tags.text(.artist), album: tags.text(.album), relativePath: path)
        try await send(request, sidecar: sidecar, canonical: canonical)

        try await checkpoint(betweenTracks: false)
        let nowSeconds = Int64(now().timeIntervalSince1970)
        let fromLibrary = queued.facts?.addedAt ?? 0
        let addedAt = fromLibrary > 0 && fromLibrary <= nowSeconds ? fromLibrary : nowSeconds
        let answer = try await cloud.completeUpload(UploadComplete(
            rpmId: rpmId, sha256: canonical.sha256, relativePath: path, title: tags.text(.title),
            artist: tags.text(.artist), album: tags.text(.album), tags: CatalogueTags(tags: tags, extension: ext),
            addedAt: addedAt))

        // From here the track is in rpm cloud, and nothing below can undo that.
        let copy = StoredCopy(rpmId: rpmId, release: release, track: position.track, disc: position.disc)
        change(id) { $0.state = .done(DoneTrack(rpmId: rpmId, sha256: canonical.sha256, known: false, copy: copy,
                                                song: song, playsSent: false)) }
        quota = answer
        holdings.add(rpmId: rpmId, sha256: canonical.sha256, copy: copy, song: song)
        await sendTail(of: prepared, canonical: canonical.url, rpmId: rpmId, folder: folder)
    }

    /// What follows complete: the cover, the renditions, the loudness and the fingerprint report.
    private func sendTail(of prepared: PreparedTrack, canonical: URL, rpmId: String, folder: URL) async {
        await sendCover(prepared.cover, tags: prepared.tags, folder: folder)
        await sendRenditions(of: canonical, rpmId: rpmId, folder: folder)
        await sendLoudness(of: canonical, rpmId: rpmId)
        await addReport(of: canonical, tags: prepared.tags)
    }

    private func verified(_ rpmId: String) async throws -> Bool {
        try await checkpoint(betweenTracks: false)
        return try await cloud.verify([rpmId])[rpmId] == true
    }

    /// The canonical copy. For MP3 frames both copies are made, without and with the encoder trims, and
    /// `CopyChoice` picks the one to send.
    private func canonicalCopy(of audio: PreparedAudio, in folder: URL) async throws -> (CanonicalCopy, String) {
        switch audio {
        case .file(let file, let ext):
            return (try await media.canonical(of: file, to: folder.appendingPathComponent("canonical" + ext)), ext)
        case .rawMP3(let file, let trims):
            let plain = try await media.canonical(of: file, to: folder.appendingPathComponent("canonical.mp3"))
            var trimmed: CanonicalCopy?
            if trims.start > 0 || trims.end > 0 {
                trimmed = try await media.canonical(ofRawMP3: file, to: folder.appendingPathComponent("trimmed.mp3"),
                                                    trims: trims)
            }
            return (CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: trims.start, holdings: holdings), ".mp3")
        }
    }

    /// init, the sidecar, then the blob or the proof. Addresses that are in their last minute are not
    /// used: init is asked again, and the sidecar goes to the new address too.
    private func send(_ request: UploadInit, sidecar: URL, canonical: CanonicalCopy) async throws {
        for _ in 0..<Self.addressAsks {
            // Counted from the moment init is sent, which is no later than the moment the server signs.
            try await checkpoint(betweenTracks: false)
            let asked = now()
            let slot = try await cloud.beginUpload(request)
            let usableUntil = asked.addingTimeInterval(TimeInterval(slot.expiresInSeconds) - Self.addressMargin)
            do {
                try await transfer(sidecar, to: slot.sidecarUrl, contentType: "application/json", checksum: nil,
                                   usableUntil: usableUntil)
            } catch is AddressExpired {
                continue
            }

            switch slot.status {
            case .challenge:
                guard let challengeId = slot.challengeId, let nonceText = slot.nonce,
                      let nonce = Data(base64Encoded: nonceText), let ranges = slot.ranges
                else { throw IncompleteAnswer(description: "The upload challenge arrived incomplete.") }
                let answers = try Challenge.answers(file: canonical.url, nonce: nonce, ranges: ranges)
                try await checkpoint(betweenTracks: false)
                try await cloud.prove(challengeId: challengeId, answers: answers)
                return
            case .upload:
                guard let blob = slot.blobUrl else {
                    throw IncompleteAnswer(description: "The upload answer has no address for the audio.")
                }
                do {
                    try await sendAudio(canonical, to: blob, checksum: slot.checksumSha256, usableUntil: usableUntil)
                } catch is AddressExpired {
                    continue
                }
                return
            }
        }
        throw IncompleteAnswer(description: "The upload addresses expired before they could be used.")
    }

    /// The blob PUT, with its progress in the snapshot.
    private func sendAudio(_ canonical: CanonicalCopy, to address: URL, checksum: String?,
                           usableUntil: Date) async throws {
        let (id, size) = (current?.trackId, canonical.size)
        if let current {
            self.current = UploadSnapshot.Current(trackId: current.trackId, title: current.title, artist: current.artist,
                                                  stage: .uploading, fraction: 0)
        }
        blobSize = size
        defer {
            blobSize = nil
            inFlight = 0
        }
        // Progress arrives on URLSession's queue. A step of less than 1% is not passed on.
        let last = OSAllocatedUnfairLock(initialState: -1.0)
        try await transfer(canonical.url, to: address, contentType: "application/octet-stream", checksum: checksum,
                           usableUntil: usableUntil) {
            [weak self] fraction in
            let due = last.withLock { shown in
                guard fraction - shown >= 0.01 || fraction >= 1 else { return false }
                shown = fraction
                return true
            }
            if due, let id { Task { await self?.progressed(id, fraction: fraction) } }
        }
        sentDone += size
    }

    private func progressed(_ id: String, fraction: Double) {
        guard let size = blobSize, let current, current.trackId == id, fraction > current.fraction else { return }
        self.current = UploadSnapshot.Current(trackId: id, title: current.title, artist: current.artist,
                                              stage: .uploading, fraction: min(1, fraction))
        inFlight = Int64(Double(size) * min(1, fraction))
    }

    // ── best effort: none of these fails a track that is in the cloud. A halt skips what is left. ──

    /// The record's cover, once per cover key per run. A cover that was not sent is tried again with the
    /// record's next track.
    private func sendCover(_ cover: Picture?, tags: TrackTags, folder: URL) async {
        guard let cover = cover.flatMap(TrackIds.signableCover), cover.data.count <= Self.maxCoverBytes else { return }
        let key = AlbumArtKey.forTrack(.cover, albumArtist: tags.text(.albumArtist), artist: tags.text(.artist),
                                       album: tags.text(.album))
        guard !coversDone.contains(key) else { return }
        do {
            try await checkpoint(betweenTracks: false)
            let address = try await cloud.artSlot(key: key, contentType: cover.mime)
            let file = folder.appendingPathComponent("cover")
            try cover.data.write(to: file)
            try await transfer(file, to: address, contentType: cover.mime, checksum: nil, usableUntil: nil)
            coversDone.insert(key)
        } catch {
            // Best effort.
        }
    }

    /// The head clip and the 128 kbit/s rendition, which the server would otherwise make itself.
    private func sendRenditions(of canonical: URL, rpmId: String, folder: URL) async {
        do {
            let head = folder.appendingPathComponent("head.m4a")
            try haltIfWanted()
            try await media.rendition(of: canonical, to: head, kilobits: Self.headKilobits, seconds: Self.headSeconds)
            try await sendRendition(head, rpmId: rpmId, rate: Self.headRate)
            let whole = folder.appendingPathComponent("rendition.m4a")
            try haltIfWanted()
            try await media.rendition(of: canonical, to: whole, kilobits: Self.freeKilobits, seconds: 0)
            try await sendRendition(whole, rpmId: rpmId, rate: Self.freeKilobits)
        } catch {
            // Best effort: the server's own list of missing renditions covers the track.
        }
    }

    private func sendRendition(_ file: URL, rpmId: String, rate: Int) async throws {
        try await checkpoint(betweenTracks: false)
        let address = try await cloud.renditionSlot(rpmId: rpmId, rate: rate)
        try await transfer(file, to: address, contentType: "audio/mp4", checksum: nil, usableUntil: nil)
        try await checkpoint(betweenTracks: false)
        try await cloud.renditionStored(rpmId: rpmId, rate: rate)
    }

    /// The loudness, so every app plays the track at the same level.
    private func sendLoudness(of canonical: URL, rpmId: String) async {
        do {
            try haltIfWanted()
            if let reading = try await media.loudness(of: canonical) {
                try await checkpoint(betweenTracks: false)
                try await cloud.sendLoudness(rpmId: rpmId, lufs: reading.lufs, truePeak: reading.truePeak)
            }
        } catch {
            // Best effort: the track plays unlevelled until something measures it.
        }
    }

    /// A report to rpm's recognition database that this audio is this song, sent in batches.
    private func addReport(of canonical: URL, tags: TrackTags) async {
        guard wanted == .run, let title = Self.filled(tags.text(.title)), let artist = Self.filled(tags.text(.artist))
        else { return }
        do {
            let print = try await media.fingerprint(of: canonical)
            guard print.raw.count >= Self.minReportFrames, print.seconds > 0 else { return }
            reports.append(FingerprintReport(title: title, artist: artist, album: Self.filled(tags.text(.album)),
                                             year: tags.whole(.year), durationSeconds: print.seconds,
                                             rawFingerprint: print.raw))
        } catch {
            return
        }
        if reports.count >= Self.reportBatch { await sendReports() }
    }

    /// Sends every waiting report, a batch at a time. A batch that fails is dropped, not the tracks. It
    /// does not wait: while the network does not allow it, or after sign-out, the reports stay for later.
    func sendReports() async {
        while !reports.isEmpty, wanted != .ended, blocker(betweenTracks: false) == nil {
            let batch = Array(reports.prefix(Self.reportBatch))
            reports.removeFirst(batch.count)
            try? await cloud.reportFingerprints(batch)
        }
    }

    // ── rules ──

    static func meansStorageFull(_ error: any Error) -> Bool {
        switch error as? RPMError {
        case .quotaExceeded: true
        case .refused(let status, _): status == 402
        default: false
        }
    }

    /// A failure that says nothing about the track when the phone is offline.
    static func isNetwork(_ error: any Error) -> Bool {
        switch error {
        case is URLError: return true
        case TransferError.interrupted: return true
        case let error as RPMError:
            switch error {
            case .offline: return true
            case .transport(let inner): return inner is URLError
            default: return false
            }
        default: return false
        }
    }

    /// A failure of the service rather than of the track: no answer, a 5xx, too many requests, a refused
    /// token, an answer that cannot be read, or a transfer the system ended.
    static func isService(_ error: any Error) -> Bool {
        if isNetwork(error) || error is CancellationError { return true }
        switch error {
        case let error as RPMError:
            switch error {
            case .status, .unauthorized, .decoding: return true
            case .refused(let status, _): return status == 429
            default: return false
            }
        case TransferError.refused(let status):
            return status >= 500 || status == 429
        default:
            return false
        }
    }

    /// The words `Failure.classify` reads: FFmpeg's message, or the error described.
    static func words(of error: any Error) -> String {
        (error as? MediaError)?.message ?? String(describing: error)
    }

    static func songKey(_ tags: TrackTags) -> SongKey? {
        guard let title = filled(tags.text(.title)), let artist = filled(tags.text(.artist)),
              let album = filled(tags.text(.album)), tags.real(.durationSeconds) > 0 else { return nil }
        return SongKey(title: title, artist: artist, album: album, duration: tags.real(.durationSeconds))
    }

    static func filled(_ text: String?) -> String? {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func folderName(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
