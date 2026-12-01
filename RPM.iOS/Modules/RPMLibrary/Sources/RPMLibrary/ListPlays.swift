import Foundation
import RPMKit

/// How often each list has been started, on this device and on the listener's other devices.
///
/// A play of a list is a start of the whole list: its Play key, Shuffle, or a song tapped on the
/// list's own page. Opening the page, adding to the queue, a song moving on, or a skip within the
/// list is not a play. Song plays are kept apart in ``PlayLog``.
///
/// **The same design as ``PlayLog``.** This device's own totals and the other devices' totals are
/// kept apart, keyed by device. A list's total is their sum, worked out when it is read. This
/// device's own totals are what it sends (`cloud/list-plays`), so it must always be able to say
/// what they are. What travels is a total, so a row sent twice changes nothing.
///
/// Every list is counted under one key, the same on every app (``key(of:)``). Only the lists of the
/// listener's own collection are counted.
///
/// Written like ``PlayLog``: zlib, a temporary name that is then moved into place, Application
/// Support, and a file that cannot be read is never overwritten.
public actor ListPlays {
    /// The longest key the store takes. A longer key is not counted.
    public static let longestKey = 300

    /// The key a list is counted under, or nil for a list that is not counted.
    ///
    /// - A list the computer cut: `generated:<kind>|<genre>|<decade>`, from its ``GeneratedCut``.
    ///   The genre is empty for the whole collection, and the decade is 0 for all decades.
    /// - A playlist the listener made: `playlist:<cloud playlist id>`.
    ///
    /// Nil for a list on another account's shelf, for a generated list without a cut, and for a
    /// key longer than ``longestKey``. The length is counted in UTF-16 units, as the store counts it.
    public static func key(of set: PlaylistSet) -> String? {
        guard set.shelf.isOwn else { return nil }

        let key: String
        switch set.origin {
        case .generated:
            guard let cut = set.cut, !cut.kind.isEmpty else { return nil }
            key = "generated:" + cut.kind + "|" + (cut.genre ?? "") + "|" + String(cut.decade)
        case .stored:
            guard !set.id.isEmpty else { return nil }
            key = "playlist:" + set.id
        }

        return key.utf16.count <= longestKey ? key : nil
    }

    /// This device's own count for one list, and how much of it the store has taken.
    private struct Own: Codable, Sendable {
        var plays: Int64 = 0
        var lastPlayedAt: Int64 = 0
        var sent: Int64 = 0
    }

    /// One other device's count for one list, as it was last reported.
    private struct Foreign: Codable, Sendable {
        var plays: Int64 = 0
        var lastPlayedAt: Int64 = 0
    }

    private struct Saved: Codable, Sendable {
        var own: [String: Own] = [:]
        /// Key, then device.
        var foreign: [String: [String: Foreign]] = [:]
        var cursor: Int64 = 0
    }

    private let path: URL?
    private var held = Saved()

    /// One sync pass's hold on the log, taken before the pass's first await. See ``PlayLog/Pass``:
    /// a pass that was running when the user signed out must not take in, send or mark anything
    /// after it.
    public struct Pass: Sendable {
        fileprivate let era: Int
    }

    /// Moved on by ``forget()`` before it clears anything.
    private var era = 0

    public func pass() -> Pass { Pass(era: era) }

    /// False when the file is there but could not be read this session. See ``StoreFile``.
    private var mayWrite = true

    /// The newest store stamp taken in, unix seconds.
    public var cursor: Int64 { held.cursor }

    public init(at path: URL) {
        self.path = path
    }

    /// A log with no file behind it, for tests.
    public init(inMemory: Bool) {
        self.path = inMemory ? nil : Self.defaultPath
    }

    public init() {
        self.path = Self.defaultPath
    }

    private static var defaultPath: URL {
        let folder = KeptFiles.folder.appendingPathComponent("library", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("list-plays.json.z")
    }

    // ── counting ──

    /// Counts one start of a list on this device.
    ///
    /// - Parameter at: when it started, unix milliseconds.
    public func note(_ key: String, at: Int64) {
        guard !key.isEmpty, key.utf16.count <= Self.longestKey else { return }

        var mine = held.own[key] ?? Own()
        mine.plays += 1
        mine.lastPlayedAt = max(mine.lastPlayedAt, at)
        held.own[key] = mine

        // Written now, for the reason PlayLog.note gives: iOS may close a backgrounded app
        // without asking.
        save()
    }

    /// How often one list has been started on any of the listener's devices, and when last.
    public struct Played: Sendable, Equatable {
        public let plays: Int

        /// Unix milliseconds, or zero for never.
        public let lastPlayedAt: Int64

        public init(plays: Int, lastPlayedAt: Int64) {
            self.plays = plays; self.lastPlayedAt = lastPlayedAt
        }
    }

    /// Every list that has been started, by key, in one read. A total is this device's own count
    /// plus every other device's row. The last play is the newest of them.
    public func everythingPlayed() -> [String: Played] {
        var totals: [String: Played] = [:]

        for key in Set(held.own.keys).union(held.foreign.keys) {
            let mine = held.own[key]
            let theirs = Array((held.foreign[key] ?? [:]).values)

            totals[key] = Played(
                plays: Int((mine?.plays ?? 0) + theirs.reduce(Int64(0)) { $0 + $1.plays }),
                lastPlayedAt: max(mine?.lastPlayedAt ?? 0, theirs.map(\.lastPlayedAt).max() ?? 0))
        }

        return totals
    }

    // ── the cloud ──

    /// This device's rows that hold more plays than the store has taken, as totals. Empty for a
    /// pass from before a ``forget()``.
    public func unsent(limit: Int, in pass: Pass) -> [ListPlaysEntry] {
        guard pass.era == era else { return [] }

        return held.own
            .filter { $0.value.plays > $0.value.sent }
            .sorted { $0.key < $1.key }
            .prefix(max(0, limit))
            .map { ListPlaysEntry(key: $0.key, plays: $0.value.plays, lastPlayedAt: $0.value.lastPlayedAt) }
    }

    /// Records that the store has taken these rows. The value written down is the value that was
    /// SENT, so a play counted while the rows were on their way is still unsent.
    public func noteSent(_ sent: [ListPlaysEntry], in pass: Pass) {
        guard pass.era == era else { return }

        for row in sent {
            guard var mine = held.own[row.key] else { continue }
            mine.sent = row.plays
            held.own[row.key] = mine
        }

        save()
    }

    /// Takes in rows from the listener's OTHER devices.
    ///
    /// - Parameter mine: This device's own id. Its rows are skipped: they are already counted in
    ///   this device's own totals, and taking one in would count it twice.
    /// - Returns: How many rows changed anything.
    @discardableResult
    public func apply(_ rows: [CloudListPlays], mine: String, in pass: Pass) -> Int {
        guard pass.era == era else { return 0 }

        var applied = 0

        for row in rows where !row.key.isEmpty && !row.deviceId.isEmpty {
            if row.deviceId == mine { continue }

            var forKey = held.foreign[row.key] ?? [:]
            let had = forKey[row.deviceId]

            // A row that goes backwards is taken as it stands, as in PlayLog: a device that was
            // reinstalled reports fewer plays than before.
            if had?.plays == row.plays && (had?.lastPlayedAt ?? 0) >= row.lastPlayedAt { continue }

            forKey[row.deviceId] = Foreign(
                plays: max(0, row.plays),
                lastPlayedAt: max(had?.lastPlayedAt ?? 0, row.lastPlayedAt))
            held.foreign[row.key] = forKey
            held.cursor = max(held.cursor, row.updatedAt)
            applied += 1
        }

        if applied > 0 { save() }

        return applied
    }

    /// Moves the cursor on to the newest stamp that arrived. A pass calls this after every pull,
    /// for the reason ``PlayLog/noteCursor(_:in:)`` gives.
    public func noteCursor(_ stamp: Int64, in pass: Pass) {
        guard pass.era == era, stamp > held.cursor else { return }
        held.cursor = stamp
        save()
    }

    /// Clears everything, for signing out. The next account must not see the last account's
    /// plays, and must not send them as its own. Plays the store had not taken are lost with the
    /// account that made them, as song plays are.
    public func forget() {
        era += 1
        held = Saved()
        mayWrite = true

        guard let path else { return }
        try? FileManager.default.removeItem(at: path)
        try? FileManager.default.removeItem(at: path.appendingPathExtension("part"))
    }

    // ── the file ──

    /// Reads the file. See ``PlayLog/load()`` for why a file that could not be read is left alone.
    public func load() {
        guard let path else { return }

        let read = StoreFile.load(path) { zipped in
            let json = try (zipped as NSData).decompressed(using: .zlib) as Data
            return try RPMJSON.decoder.decode(Saved.self, from: json)
        }
        mayWrite = read.mayWrite
        if let saved = read.value { held = saved }
    }

    public func save() {
        guard let path, mayWrite else { return }

        let partial = path.appendingPathExtension("part")
        do {
            let json = try RPMJSON.encoder.encode(held)
            let zipped = try (json as NSData).compressed(using: .zlib) as Data
            try zipped.write(to: partial, options: .atomic)

            _ = try? FileManager.default.removeItem(at: path)
            try FileManager.default.moveItem(at: partial, to: path)
        } catch {
            // The totals stay in memory and are written with the next play. A total sent again is
            // the same total, so nothing is counted twice.
            try? FileManager.default.removeItem(at: partial)
        }
    }
}

/// One sync pass for the plays of lists: take in what the listener's other devices have played,
/// then send what this device has. The same pass as ``PlaysSync``, applied to ``ListPlays``.
///
/// Nothing retries. A pass that fails leaves everything as it was, and the next pass does the same
/// work again, which is safe because each row is a total.
public enum ListPlaysSync {
    /// Rows per request, the store's own limit.
    public static let perPass = 200

    /// - Parameter mine: the device id this device already sends its listens under.
    public static func run(log: ListPlays, client: RPMCloudClient, mine: String) async {
        // Taken before the first await. See ListPlays.Pass.
        let pass = await log.pass()

        // ── in ──
        do {
            let theirs = try await client.listPlays(since: await log.cursor)
            await log.apply(theirs, mine: mine, in: pass)

            // The cursor moves on what ARRIVED, not on what was applied. Most rows that arrive are
            // this device's own.
            if let newest = theirs.map(\.updatedAt).max() {
                await log.noteCursor(newest, in: pass)
            }
        } catch {
            // Offline, signed out, or a store that did not answer. The next pass asks again.
            return
        }

        // ── out ──
        let due = await log.unsent(limit: perPass, in: pass)
        guard !due.isEmpty else { return }

        do {
            _ = try await client.sendListPlays(deviceId: mine, rows: due)
            await log.noteSent(due, in: pass)
        } catch {
            // Not marked as sent, so the same totals go again on the next pass.
        }
    }
}
