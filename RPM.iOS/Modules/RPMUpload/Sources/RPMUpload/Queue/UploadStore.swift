import CryptoKit
import Foundation
import os
import RPMKit

/// The upload queue of one account, kept in its own file: `<folder>/uploads/<account>.json`.
///
/// Reading follows `StoreFile`: a file that does not parse, or that belongs to another account, is moved
/// aside and the queue starts empty; a file that cannot be read, or cannot be moved aside, is not written
/// over this session.
///
/// A change to one track is added as one line to `<account>.changes` instead of writing the whole queue,
/// which holds every track and can be several megabytes. The change file starts with the SHA-256 of the
/// queue file it belongs to, and is read only over that file. Each whole write carries a new mark
/// (`UploadQueue.written`), so the hash names one write even when the tracks are the same as before.
/// Writing the whole queue removes the change file.
public struct UploadStore: Sendable {
    private let file: URL
    private let changes: URL
    private let account: String
    /// Changes kept in the change file before the whole queue is written again.
    private let changeLimit: Int
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var mayWrite = true
        /// The SHA-256 of the queue file as this store last read or wrote it. Nil when there is no file.
        var base: String?
        /// The lines in the change file after its first, which names `base`.
        var lines = 0
    }

    private struct OtherAccount: Error {}

    public init(folder: URL, account: String, changeLimit: Int = 1000) {
        self.file = Self.file(account: account, in: folder)
        self.changes = Self.file(account: account, in: folder, suffix: ".changes")
        self.account = account
        self.changeLimit = changeLimit
    }

    /// The account's queue with its changes, or an empty one when there is none.
    public func load() -> UploadQueue {
        let read = StoreFile.load(file) { data in
            let queue = try RPMJSON.decoder.decode(UploadQueue.self, from: data)
            guard queue.account == account else { throw OtherAccount() }
            return (queue: queue, base: Self.hash(data))
        }
        let mayWrite = read.mayWrite
        guard let value = read.value else {
            state.withLock { $0 = State(mayWrite: mayWrite) }
            return UploadQueue(account: account)
        }
        var queue = value.queue
        queue.written = nil
        let (base, lines) = (value.base, Self.apply(changes, over: &queue, base: value.base))
        state.withLock { $0 = State(mayWrite: mayWrite, base: base, lines: lines) }
        return queue
    }

    /// Writes the whole queue in one step: to a `.part` file, which then takes the file's place, and then
    /// removes the change file. An empty queue is not written when there is no file yet, so a file is there
    /// only once something was queued.
    public func save(_ queue: UploadQueue) {
        guard state.withLock({ $0.mayWrite }), queue.account == account else { return }
        let manager = FileManager.default
        let there = manager.fileExists(atPath: file.path)
        guard there || !queue.tracks.isEmpty || !queue.playlists.isEmpty else { return }

        let partial = file.appendingPathExtension("part")
        do {
            var marked = queue
            marked.written = UUID().uuidString
            let data = try RPMJSON.encoder.encode(marked)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: partial, options: .atomic)
            if there {
                _ = try manager.replaceItemAt(file, withItemAt: partial)
            } else {
                try manager.moveItem(at: partial, to: file)
            }
            state.withLock {
                $0.base = Self.hash(data)
                $0.lines = 0
            }
            // After the queue file: a change file that a crash leaves here names the earlier queue file,
            // and is not read.
            try? manager.removeItem(at: changes)
        } catch {
            // Kept in memory and written with the next change.
            try? manager.removeItem(at: partial)
        }
    }

    /// Keeps a change to one track: one line in the change file. The whole queue is written instead when
    /// there is no queue file yet, after `changeLimit` changes, or when the change file cannot be written.
    public func save(_ queue: UploadQueue, changed track: QueuedTrack) {
        guard queue.account == account else { return }
        let (mayWrite, base, lines) = state.withLock { ($0.mayWrite, $0.base, $0.lines) }
        guard mayWrite else { return }
        guard let base, lines < changeLimit, let line = try? RPMJSON.encoder.encode(track) else {
            save(queue)
            return
        }
        do {
            // Each line starts with a line break, so a line that a crash cut short ends there and the next
            // line is read whole.
            let entry = Data("\n".utf8) + line
            if lines == 0 {
                try (Data(base.utf8) + entry).write(to: changes, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: changes)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: entry)
            }
            state.withLock { $0.lines = lines + 1 }
        } catch {
            save(queue)
        }
    }

    /// Whether this phone has made an upload queue for the account: queued, running, paused or finished.
    /// The file stays when its tracks are cleared, so this stays true.
    public static func exists(account: String, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(account: account, in: folder).path)
    }

    /// Puts the tracks of the change file over the queue, in order, when the file names `base`. A line that
    /// does not parse is left out. Returns the number of lines after the first.
    private static func apply(_ changes: URL, over queue: inout UploadQueue, base: String) -> Int {
        guard let data = try? Data(contentsOf: changes) else { return 0 }
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        guard let first = lines.first, String(decoding: first, as: UTF8.self) == base else { return 0 }
        var index: [String: Int] = [:]
        for (at, track) in queue.tracks.enumerated() { index[track.id] = at }
        for line in lines.dropFirst() {
            guard let track = try? RPMJSON.decoder.decode(QueuedTrack.self, from: Data(line)),
                  let at = index[track.id] else { continue }
            queue.tracks[at] = track
        }
        return lines.count - 1
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func file(account: String, in folder: URL) -> URL {
        file(account: account, in: folder, suffix: ".json")
    }

    /// A file of the account's in `folder/uploads`. The account is percent-encoded, so any account id
    /// gives one plain file name.
    static func file(account: String, in folder: URL, suffix: String) -> URL {
        let name = account.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(.init(charactersIn: "-_"))) ?? account
        return folder.appendingPathComponent("uploads", isDirectory: true).appendingPathComponent(name + suffix)
    }
}
