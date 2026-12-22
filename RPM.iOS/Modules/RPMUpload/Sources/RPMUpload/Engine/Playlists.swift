import Foundation
import RPMKit

// The music library's playlists, made again in rpm cloud with the tracks that are there, as the web's
// import does it. The first time, a playlist is created; a name the account already uses in that folder
// gets the label in brackets. A playlist another device made from the same list is linked instead of
// made a second time. Later, new tracks are put in their places while the playlist is still exactly
// what this queue wrote, and added to the end once the person has changed it. Nothing the person did is
// undone.

enum PlaylistRules {
    static let tries = 3

    /// The rpm ids of the members that are done, in the playlist's order, with repeats. A member that
    /// failed or still waits is left out.
    static func resolved(_ playlist: QueuedPlaylist, rpmIds: [String: String]) -> [String] {
        playlist.members.compactMap { rpmIds[$0] }
    }

    /// What `resolved` holds beyond `entries`, counted with repeats.
    static func fresh(_ resolved: [String], beyond entries: [String]) -> [String] {
        var left: [String: Int] = [:]
        for id in entries { left[id, default: 0] += 1 }
        return resolved.filter { id in
            let count = left[id] ?? 0
            if count > 0 { left[id] = count - 1 }
            return count == 0
        }
    }

    /// Whether the playlist step has anything to do for this playlist. A playlist is made once one of its
    /// tracks is in rpm cloud, so one whose tracks all failed is not made empty; a playlist that is empty
    /// in the library is made as it is.
    static func pending(_ playlist: QueuedPlaylist, rpmIds: [String: String]) -> Bool {
        let resolved = resolved(playlist, rpmIds: rpmIds)
        if playlist.playlistId == nil { return playlist.members.isEmpty || !resolved.isEmpty }
        return !fresh(resolved, beyond: playlist.entries).isEmpty
    }

    /// The account's playlist that another device made from this list: in the same folder, under this
    /// name or with the label in brackets, without regard to case, holding exactly these tracks in this
    /// order.
    static func twin(named name: String, folder: [String], ids: [String], label: String,
                     in existing: [CloudPlaylist]) -> CloudPlaylist? {
        guard !ids.isEmpty else { return nil }
        let names = [name.lowercased(), "\(name) (\(label))".lowercased()]
        return existing.first { playlist in
            path(playlist.folderChain) == path(folder) && names.contains(playlist.name.lowercased())
                && playlist.trackIds == ids
        }
    }

    static func isTaken(_ name: String, folder: [String], in existing: [CloudPlaylist]) -> Bool {
        existing.contains { $0.name.lowercased() == name.lowercased() && path($0.folderChain) == path(folder) }
    }

    /// Folders compare as the web compares them: joined with "/".
    private static func path(_ folder: [String]) -> String { folder.joined(separator: "/") }
}

extension UploadEngine {
    /// The rpm id of every done track, by queue id.
    var doneIds: [String: String] {
        var ids: [String: String] = [:]
        for track in queue.tracks {
            if case .done(let done) = track.state { ids[track.id] = done.rpmId }
        }
        return ids
    }

    var hasPendingPlaylist: Bool {
        let ids = doneIds
        return queue.playlists.contains { PlaylistRules.pending($0, rpmIds: ids) }
    }

    /// Creates, links or fills in each playlist. Best effort: a playlist that fails is tried again in
    /// the next run. Throws only `Halted`.
    func playlistStep() async throws {
        let rpmIds = doneIds
        guard queue.playlists.contains(where: { PlaylistRules.pending($0, rpmIds: rpmIds) }) else { return }
        try await checkpoint(betweenTracks: false)
        // Without the account's playlists a twin cannot be found, so nothing is made.
        guard let existing = try? await cloud.ownPlaylists() else { return }

        for sourceId in queue.playlists.map(\.sourceId) {
            // Read again each time: a stop may have dropped it during the call before.
            guard let playlist = queue.playlists.first(where: { $0.sourceId == sourceId }) else { continue }
            let resolved = PlaylistRules.resolved(playlist, rpmIds: rpmIds)
            do {
                if let made = playlist.playlistId {
                    guard let node = existing.first(where: { $0.playlistId == made }) else {
                        // The person removed it. There is nothing to fill in.
                        queue.playlists.removeAll { $0.sourceId == sourceId }
                        store.save(queue)
                        continue
                    }
                    let fresh = PlaylistRules.fresh(resolved, beyond: playlist.entries)
                    guard !fresh.isEmpty else { continue }
                    guard let whole = try await fillIn(node, made: playlist.entries, whole: resolved, fresh: fresh)
                    else { continue }
                    note(sourceId, playlistId: made, entries: whole ? resolved : playlist.entries + fresh)
                    continue
                }

                guard PlaylistRules.pending(playlist, rpmIds: rpmIds) else { continue }
                let name = Self.filled(playlist.name) ?? playlistLabel
                if let twin = PlaylistRules.twin(named: name, folder: playlist.folder, ids: resolved,
                                                 label: playlistLabel, in: existing) {
                    note(sourceId, playlistId: twin.playlistId, entries: resolved)
                    continue
                }
                let shown = PlaylistRules.isTaken(name, folder: playlist.folder, in: existing)
                    ? "\(name) (\(playlistLabel))" : name
                let id = mint()
                try await checkpoint(betweenTracks: false)
                // Zero says nothing may be stored under this id yet.
                _ = try await cloud.putPlaylist(CloudPlaylist(playlistId: id, name: shown, trackIds: resolved,
                                                          folder: playlist.folder),
                                            ifUnchangedSince: 0)
                note(sourceId, playlistId: id, entries: resolved)
            } catch let halted as Halted {
                throw halted
            } catch {
                continue
            }
        }
    }

    /// Puts the new tracks in: the whole list while the stored list is still `made`, else `fresh` on the
    /// end. The check runs on the list as it is when it is written, so a change made on another device
    /// meanwhile is kept. Returns whether it became the whole list, or nil when the playlist is gone.
    private func fillIn(_ node: CloudPlaylist, made: [String], whole: [String], fresh: [String]) async throws -> Bool? {
        var current = node
        for attempt in 1...PlaylistRules.tries {
            let untouched = current.trackIds == made
            let next = CloudPlaylist(playlistId: current.playlistId, name: current.name,
                                     trackIds: untouched ? whole : current.trackIds + fresh, folder: current.folder,
                                     updatedAt: current.updatedAt)
            do {
                try await checkpoint(betweenTracks: false)
                _ = try await cloud.putPlaylist(next, ifUnchangedSince: current.updatedAt)
                return untouched
            } catch let conflict as PlaylistConflict where attempt < PlaylistRules.tries {
                if let stored = conflict.stored {
                    current = stored
                } else {
                    try await checkpoint(betweenTracks: false)
                    guard let again = try await cloud.ownPlaylists().first(where: { $0.playlistId == node.playlistId })
                    else { return nil }
                    current = again
                }
            }
        }
        return nil
    }

    private func note(_ sourceId: String, playlistId: String, entries: [String]) {
        guard let index = queue.playlists.firstIndex(where: { $0.sourceId == sourceId }) else { return }
        queue.playlists[index].playlistId = playlistId
        queue.playlists[index].entries = entries
        store.save(queue)
    }
}
