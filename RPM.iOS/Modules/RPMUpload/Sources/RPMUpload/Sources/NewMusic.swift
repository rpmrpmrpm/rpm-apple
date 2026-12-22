import Foundation

/// Music that arrived on the phone since rpm last asked about it: a song bought or synced, or one
/// downloaded from the cloud library. rpm asks whether to upload it.
///
/// The songs rpm has asked about are kept per account in `folder/uploads/<account>.seen.json`. Only
/// readable songs are kept, so a song that was not downloaded when rpm asked counts as new once it is.
public struct NewMusic: Sendable {
    let file: URL

    public init(folder: URL, account: String) {
        file = UploadStore.file(account: account, in: folder, suffix: ".seen.json")
    }

    /// The readable songs that rpm has not asked about and that the account does not hold already. A
    /// song is held when `holdings` has the same song, or when `held` has its album with its title, the
    /// rule the picker uses for "Already in your collection". The second rule also covers copies in the
    /// cloud that have no duration to compare.
    public func fresh(in items: [LibraryItem], holdings: Holdings, held: HeldAlbums) -> [LibraryItem] {
        let seen = read()
        return items.filter { item in
            guard item.isReadable, !seen.contains(item.persistentID) else { return false }
            guard !held.holds(albumArtist: item.facts.albumArtist, artist: item.facts.artist,
                              album: item.facts.album, titles: [item.facts.title]) else { return false }
            let title = ExplicitMark.split(item.facts.title).title
            return holdings.sameSong(title: title, artist: item.facts.artist, album: item.facts.album,
                                     duration: item.facts.duration, track: item.facts.trackNumber,
                                     disc: item.facts.discNumber) == nil
        }
    }

    /// Called for "Not now" and for every upload, so these songs are not offered again.
    public func noteSeen(_ items: [LibraryItem]) {
        let readable = items.filter(\.isReadable).map(\.persistentID)
        guard !readable.isEmpty else { return }
        let all = read().union(readable)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(all.sorted()).write(to: file, options: .atomic)
        } catch {
            // Not kept: the same songs are offered again next time, which loses nothing.
        }
    }

    private func read() -> Set<UInt64> {
        guard let data = try? Data(contentsOf: file), let ids = try? JSONDecoder().decode([UInt64].self, from: data)
        else { return [] }
        return Set(ids)
    }
}
