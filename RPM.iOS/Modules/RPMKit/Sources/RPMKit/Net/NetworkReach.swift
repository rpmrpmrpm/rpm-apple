import Foundation
import Network

/// Supplies network path readings. This is a protocol so that a test can supply readings without a
/// real network. The one type that touches `Network` is `NWPathWatcher`, below.
public protocol PathWatcher: Sendable {
    /// Every reading the system reports, for as long as the stream is kept.
    func readings() -> AsyncStream<Reach>
}

/// The real watcher, backed by `NWPathMonitor`.
public struct NWPathWatcher: PathWatcher {
    public init() {}

    public func readings() -> AsyncStream<Reach> {
        AsyncStream { continuation in
            let held = Held()

            held.monitor.pathUpdateHandler = { path in
                continuation.yield(Reach.reading(satisfied: path.status == .satisfied,
                                                 expensive: path.isExpensive,
                                                 constrained: path.isConstrained))
            }

            // Ending the stream stops the monitor. Otherwise each subscriber leaks a monitor. A phone
            // that wakes up twenty times a day would end up with twenty monitors all reporting.
            continuation.onTermination = { _ in held.monitor.cancel() }

            held.monitor.start(queue: DispatchQueue(label: "rpm.reach"))
        }
    }

    /// `NWPathMonitor` is not `Sendable`, but the closures above are. The monitor is used only in this
    /// construction and in the termination handler. The termination handler cannot run before this
    /// construction does. The box records that, because the compiler cannot check it.
    private final class Held: @unchecked Sendable {
        let monitor = NWPathMonitor()
    }
}

/// The one place the app asks how far it can reach. It is also the gate that requests check before
/// they open a socket.
///
/// This is not an actor, on purpose. `Transport` asks it before every request, from whatever isolation
/// the caller is on. An `await` there would add a suspension point in front of a check that exists to
/// be cheaper than the request it guards. So the reading is kept under a lock, and ``now`` can be read
/// from any thread.
///
/// **Online is believed at once. Offline has to last.** A Wi-Fi to cellular handoff, a lift, or a phone
/// waking up can each cause a short `.unsatisfied` reading that recovers by itself. Publishing those would
/// show a banner and refuse a request that would have worked. So an offline reading waits ``settling``, and
/// it is published only if the reading at the end of the wait is still offline. The check uses what is true
/// at the end of the wait, not a note made at the start. So two overlapping waits agree and do not race.
public final class NetworkReach: @unchecked Sendable {
    /// How long the line must look gone before the app reports it.
    public static let settling = Duration.milliseconds(1200)

    /// How long a probe that found nobody outside keeps the gate closed.
    ///
    /// This matches the ten seconds that the desktop holds a "not online" answer, for the same reason.
    /// Someone is waiting to see the screen change, so the period must be short. An answer from
    /// outside, or a path update, opens the gate before then.
    public static let holdingAway = Duration.seconds(10)

    private let lock = NSLock()
    private let watcher: any PathWatcher
    private let settling: Duration
    private let probe: any OutsideProbe

    /// The most recent path reading, whether or not it has been published.
    private var latest = Reach.unknown

    /// The settled reading that is published to everyone else.
    private var told = Reach.unknown

    private var listeners: [UUID: AsyncStream<Reach>.Continuation] = [:]
    private var watching: Task<Void, Never>?
    private var started = false

    /// What the last probe found, or nil when a path update came after it. See ``measure()``.
    private var sighting: Sighting?

    /// The probe that is out now. Everybody who asks meanwhile waits for this one.
    private var flight: Task<Sighting, Never>?

    /// Counts path updates. A probe stores its answer only if no path update came while it was out:
    /// otherwise it measured a network the phone has since left.
    private var epoch = 0

    private let clock = ContinuousClock()

    public init(watching watcher: any PathWatcher = NWPathWatcher(),
                settling: Duration = NetworkReach.settling,
                probe: any OutsideProbe) {
        self.watcher = watcher
        self.settling = settling
        self.probe = probe
    }



    /// **The gate's answer**: the path's own reading, combined with what the last probe found.
    ///
    /// This decides whether a socket is opened. It is not the same question as ``changes``. `NWPath` can
    /// report `.satisfied` for hotel Wi-Fi that drops every packet, for a router whose internet line is
    /// down, or for a phone with weak mobile reception. When a probe has just shown that nobody outside
    /// answers, this reports offline for ``holdingAway`` and ``changes`` does not. The check is cheap,
    /// synchronous and safe from any thread.
    public var now: Reach {
        lock.withLock {
            guard told.isOnline, let seen = sighting, !seen.answered,
                  clock.now < seen.at.advanced(by: Self.holdingAway)
            else { return told }
            return Reach(isOnline: false, costsData: told.costsData,
                         isConstrained: told.isConstrained)
        }
    }

    /// **The path's reading**, which is what the person sees and what sets the audio rate. It emits only
    /// when the value changes. To read both the stream and ``path``, subscribe to this stream first and
    /// then read ``path``. A reading that arrives between the two is then buffered, not lost.
    ///
    /// What the probe finds is deliberately not published here. A banner that says "no internet
    /// connection" is a claim about the phone, and screens whose reads failed say "couldn't reach your
    /// library", which is accurate and narrower. A probe that found nobody closes the gate. It does not
    /// show a sign.
    public var changes: AsyncStream<Reach> {
        AsyncStream { continuation in
            let id = UUID()
            lock.withLock { listeners[id] = continuation }

            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock { self.listeners[id] = nil }
            }
        }
    }

    /// The settled path reading, regardless of what the last request found out. The banner and the audio
    /// rate ladder use this.
    public var path: Reach { lock.withLock { told } }

    /// **A request found the line dead while the path reported it as up.**
    ///
    /// **One failed request is not a verdict**, as in the desktop's `NetworkReach.Doubt`. A server that is
    /// briefly unwell, or one dropped connection, does not mean the phone is offline. So this does not
    /// close the gate. It asks the outside probe (``measure()``), and the probe's answer decides. Requests
    /// that arrive while the probe is out wait for it (``settled()``), so a fluke costs one round trip and a
    /// dead network is refused without each screen paying its own timeout.
    ///
    /// **What the probe found expires on its own.** A captive portal that starts working sends no path
    /// update, so a gate held closed until the path changes would never open again. After
    /// ``holdingAway``, the next request goes out and either works or doubts again.
    public func doubt() {
        Task { [weak self] in _ = await self?.measure() }
    }

    /// Asks the outside probe whether the internet works, and keeps the answer for the gate.
    ///
    /// **One probe at a time.** A caller that asks while one is out gets that probe's answer, so forty
    /// requests failing together are one question.
    ///
    /// The answer is kept only if no path update came while the probe was out. A path update is the
    /// system's own news, and an answer about the network the phone was on before it is not evidence
    /// about the one it is on now. The caller still gets that answer.
    public func measure() async -> Sighting {
        let task = lock.withLock { () -> Task<Sighting, Never> in
            if let flight { return flight }

            let started = epoch
            let task = Task { [weak self, probe, clock] () -> Sighting in
                let answered = await probe.anyoneAnswers()
                let seen = Sighting(at: clock.now, answered: answered)
                // Stored before the task returns, so everybody who awaits it reads the gate with
                // this answer in it.
                self?.keep(seen, startedIn: started)
                return seen
            }
            flight = task
            return task
        }
        return await task.value
    }

    /// Ends the probe that is out and keeps its answer, unless a path update came while it was out.
    ///
    /// Only the probe in ``flight`` calls this, and no second probe can start while one is out, so the
    /// flight that ends here is always this probe's own.
    private func keep(_ seen: Sighting, startedIn started: Int) {
        lock.withLock {
            flight = nil
            if epoch == started { sighting = seen }
        }
    }

    /// The gate's answer after any probe that is out now has come back.
    ///
    /// Requests ask this rather than ``now`` (see `Gated`). With no probe out it returns at once.
    public func settled() async -> Reach {
        if let flight = lock.withLock({ flight }) { _ = await flight.value }
        return now
    }

    /// Starts watching the path. This is safe to call more than once: a second watcher would give a
    /// second answer, so a call while one watches does nothing. The app calls it once at launch;
    /// ``refresh()`` starts the watch again each time the app comes to the screen.
    public func begin() {
        let claimed = lock.withLock { () -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard claimed else { return }

        let task = Task { [weak self] in
            guard let self else { return }
            for await reading in self.watcher.readings() {
                if Task.isCancelled { return }
                self.take(reading)
            }
        }

        lock.withLock { watching = task }
    }

    /// Starts the watch again, so the path is read as it is now. iOS can leave out a path report while
    /// the app is in the background, and the old watch then holds a reading that is no longer true. A
    /// new watch is handed the current path at once. The app calls this each time it comes to the
    /// screen.
    public func refresh() {
        stop()
        begin()
    }

    public func stop() {
        let task = lock.withLock { () -> Task<Void, Never>? in
            let running = watching
            watching = nil
            started = false
            return running
        }
        task?.cancel()
    }

    // The settling rule

    private func take(_ reading: Reach) {
        let now: Reach? = lock.withLock {
            // A path update is news from the system, which is better evidence than anything a probe
            // worked out. What the last probe found is cleared by it, and a probe still out is not
            // stored when it comes back.
            sighting = nil
            epoch += 1
            latest = reading
            guard reading != told else { return nil }

            // Published at once: any reading that says there is a line, and any change made while the app
            // already believes there is no line. Only a change from online to offline has to wait.
            if reading.isOnline || !told.isOnline {
                told = reading
                return reading
            }
            return nil
        }

        if let now { announce(now); return }

        Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.settling)
            self.settleIfStillAway()
        }
    }

    /// Publishes the raw reading if the line is still gone. This is checked against the reading that holds
    /// now, not the one that was current when the wait began.
    private func settleIfStillAway() {
        let now: Reach? = lock.withLock {
            guard !latest.isOnline, latest != told else { return nil }
            told = latest
            return latest
        }
        if let now { announce(now) }
    }

    /// Sends the reading to the listeners. This runs outside the lock. A listener's `yield` runs whatever
    /// code is on the other end of the stream, and holding a lock during that call can deadlock two of these.
    private func announce(_ reading: Reach) {
        let waiting = lock.withLock { Array(listeners.values) }
        for listener in waiting { listener.yield(reading) }
    }
}
