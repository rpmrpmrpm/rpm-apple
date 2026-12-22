import Foundation
import os
import RPMKit

/// The upload queue of one account, kept in its own file: `<folder>/uploads/<account>.json`.
///
/// Reading follows `StoreFile`: a file that does not parse, or that belongs to another account, is moved
/// aside and the queue starts empty; a file that cannot be read, or cannot be moved aside, is not written
/// over this session.
public struct UploadStore: Sendable {
    private let file: URL
    private let account: String
    private let mayWrite = OSAllocatedUnfairLock(initialState: true)

    private struct OtherAccount: Error {}

    public init(folder: URL, account: String) {
        self.file = Self.file(account: account, in: folder)
        self.account = account
    }

    /// The account's queue, or an empty one when there is none.
    public func load() -> UploadQueue {
        let read = StoreFile.load(file) { data in
            let queue = try RPMJSON.decoder.decode(UploadQueue.self, from: data)
            guard queue.account == account else { throw OtherAccount() }
            return queue
        }
        let allowed = read.mayWrite
        mayWrite.withLock { $0 = allowed }
        return read.value ?? UploadQueue(account: account)
    }

    /// Writes the queue in one step: to a `.part` file, which then takes the file's place. An empty queue
    /// is not written when there is no file yet, so a file is there only once something was queued.
    public func save(_ queue: UploadQueue) {
        guard mayWrite.withLock({ $0 }), queue.account == account else { return }
        let manager = FileManager.default
        let there = manager.fileExists(atPath: file.path)
        guard there || !queue.tracks.isEmpty || !queue.playlists.isEmpty else { return }

        let partial = file.appendingPathExtension("part")
        do {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try RPMJSON.encoder.encode(queue).write(to: partial, options: .atomic)
            if there {
                _ = try manager.replaceItemAt(file, withItemAt: partial)
            } else {
                try manager.moveItem(at: partial, to: file)
            }
        } catch {
            // Kept in memory and written with the next change.
            try? manager.removeItem(at: partial)
        }
    }

    /// Whether this phone has made an upload queue for the account: queued, running, paused or finished.
    /// The file stays when its tracks are cleared, so this stays true.
    public static func exists(account: String, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(account: account, in: folder).path)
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
