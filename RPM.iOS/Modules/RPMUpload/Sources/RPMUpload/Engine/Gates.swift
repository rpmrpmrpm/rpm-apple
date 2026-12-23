import Foundation
import os

// The gates every network call of a run passes. The person (pause, stop, the mobile-data switch,
// sign-out), the system (the network, background time) and the app (foreground or not) all arrive on
// their own schedule. The run does not react to each of them as it arrives: it reads the current state
// at a checkpoint before each call. A change only wakes a run that waits, so it reaches its next
// checkpoint.

/// What the person, the system and the app have asked the run to do.
enum Wanted: Equatable {
    case run
    case paused(UploadSnapshot.PauseReason)
    /// The run drops what has not started and ends.
    case stopped
    /// The account signed out. Nothing more is sent.
    case ended
}

/// The run must stop here, because `wanted` is no longer `.run`.
struct Halted: Error {}

/// The engine cancelled this PUT itself (pause, stop, sign-out, a network the PUT may not use), so it
/// says nothing about the track and uses no try. A cancellation the engine did not ask for is a
/// `CancellationError` and uses a try.
struct CancelledByEngine: Error {}

/// Which lane of the run a call belongs to. The track lane sends one track at a time and shows what it
/// does in `phase`. The tail lane sends what follows a track's `complete` while the next track sends
/// (``UploadEngine/handOff(_:)``), and leaves `phase` alone.
enum Lane {
    case track
    case tail
}

/// A PUT in flight. `cancelled` is set by the engine before it cancels the task.
struct Put {
    let task: Task<Void, any Error>
    var cancelled = false
}

extension UploadEngine {
    /// Runs before every network call. Throws `Halted` when the run must stop. Waits, with the phase
    /// set, while the phone is offline or on mobile data with the switch off. Between tracks it also
    /// waits for the permit, so a track that has started finishes while the app is in the background.
    func checkpoint(betweenTracks: Bool) async throws {
        var replaced: UploadSnapshot.Phase?
        defer {
            if let replaced, wanted == .run { phase = replaced }
        }
        while true {
            try haltIfWanted()
            guard let wait = blocker(betweenTracks: betweenTracks) else { return }
            if replaced == nil { replaced = phase }
            phase = .waiting(wait)
            // The permit changes only through `setPermit`, which wakes the wait. The network can change
            // with no report (a report iOS left out, a doubt that ran out), so a wait for it looks again.
            await waitForChange(upTo: wait == .foreground ? nil : Self.networkRecheck)
        }
    }

    func haltIfWanted() throws {
        if wanted != .run { throw Halted() }
    }

    /// How often a wait for the network reads the network again without a report.
    static let networkRecheck: Duration = .seconds(10)

    /// What the next call must wait for, or nil when it may go.
    func blocker(betweenTracks: Bool) -> UploadSnapshot.Wait? {
        let reach = network.now
        if !reach.isOnline { return .network }
        if reach.costsData && !queue.overMobileData { return .wifi }
        if betweenTracks && !permit { return .foreground }
        return nil
    }

    /// Returns at the next change (`poke`), or when `limit` has passed.
    func waitForChange(upTo limit: Duration?) async {
        let id = UUID()
        let timer = limit.map { limit in
            Task { [sleep] in
                try? await sleep(limit)
                self.poke(id)
            }
        }
        // Added on the actor before it suspends, so a change that arrives next cannot be missed.
        await withCheckedContinuation { wakers[id] = $0 }
        timer?.cancel()
    }

    /// Wakes every wait.
    func poke() {
        let all = wakers
        wakers = [:]
        for waker in all.values { waker.resume() }
    }

    private func poke(_ id: UUID) {
        wakers.removeValue(forKey: id)?.resume()
    }

    /// The checkpoint of the tail lane: as `checkpoint(betweenTracks: false)`, without the phase.
    ///
    /// **It does not touch `phase`.** `checkpoint` sets the phase to its wait and puts the earlier phase
    /// back when the wait ends. Two lanes that both did that, waiting at the same time, would each put
    /// back the other's wait, and the phase would stay on a wait that has ended.
    func tailCheckpoint() async throws {
        while true {
            try haltIfWanted()
            guard blocker(betweenTracks: false) != nil else { return }
            await waitForChange(upTo: Self.networkRecheck)
        }
    }

    /// Cancels every PUT in flight and wakes a run that waits, so the run reaches a checkpoint. A JSON
    /// call already sent is not cancelled: it finishes, and a `complete` that answered is kept. S3 keeps
    /// nothing of a PUT that did not finish, and `init` asks for it again.
    func halt() {
        cancelPuts()
        poke()
    }

    /// Cancels every PUT in flight, the track's and the tail's, and marks each as cancelled by the
    /// engine.
    func cancelPuts() {
        for id in puts.keys {
            puts[id]?.cancelled = true
            puts[id]?.task.cancel()
        }
    }

    /// A network change. A PUT the network no longer allows is cancelled: a background session keeps such
    /// a request waiting for the line instead of failing it, and when the line comes back its address may
    /// have expired. The track waits at its next checkpoint and uses no try.
    func networkChanged() {
        if blocker(betweenTracks: false) != nil { cancelPuts() }
        poke()
    }

    /// A PUT that pause, stop, sign-out and a network that no longer allows it can cancel; such a
    /// cancellation throws `CancelledByEngine`. `usableUntil` is when the address stops being usable, or
    /// nil for a best-effort send that may fail: it is checked after the checkpoint, because the
    /// checkpoint can wait for Wi-Fi longer than the address lives.
    func transfer(_ file: URL, to address: URL, contentType: String, checksum: String?, usableUntil: Date?,
                  lane: Lane, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        switch lane {
        case .track: try await checkpoint(betweenTracks: false)
        case .tail: try await tailCheckpoint()
        }
        if let usableUntil, now() >= usableUntil { throw AddressExpired() }
        let (transfers, overMobileData) = (transfers, queue.overMobileData)
        let id = UUID()
        let task = Task {
            try await transfers.put(file, to: address, contentType: contentType, checksum: checksum,
                                    overMobileData: overMobileData, progress: progress)
        }
        puts[id] = Put(task: task)
        defer { puts[id] = nil }
        do {
            try await task.value
        } catch is CancellationError where puts[id]?.cancelled == true {
            throw CancelledByEngine()
        }
    }
}
