import Foundation
import RPMLibrary

/// The order a queue is uploaded in. The most played song goes first, so the end of setup can play it;
/// then whole records, the most played first, so a record is complete in rpm cloud as soon as possible.
public enum UploadOrder {
    public static func arrange(_ tracks: [QueuedTrack]) -> [QueuedTrack] {
        var rest = Array(tracks.enumerated())

        // 1. The most played song that is long enough to play at the end of setup. The earlier one wins
        //    a tie.
        var first: QueuedTrack?
        if let best = rest.filter({ canOpen($0.element) })
            .max(by: { $0.element.facts!.plays < $1.element.facts!.plays || ($0.element.facts!.plays == $1.element.facts!.plays && $0.offset > $1.offset) }) {
            first = best.element
            rest.removeAll { $0.offset == best.offset }
        }

        // 2. Records. A track with no record, and a picked file, is a group of its own.
        var groups: [(key: String?, members: [(offset: Int, element: QueuedTrack)])] = []
        var index: [String: Int] = [:]
        for item in rest {
            let key = item.element.facts.flatMap { Release.of(albumArtist: $0.albumArtist, artist: $0.artist, album: $0.album) }
            if let key, let at = index[key] {
                groups[at].members.append(item)
            } else {
                if let key { index[key] = groups.count }
                groups.append((key, [item]))
            }
        }

        // 3. The records with the most plays first; equal totals keep their order.
        let ordered = groups.enumerated().sorted { a, b in
            let (pa, pb) = (plays(a.element.members), plays(b.element.members))
            return pa != pb ? pa > pb : a.offset < b.offset
        }

        // 4. Inside a record, by disc and then track. A 0 goes after the numbered ones.
        let arranged = ordered.flatMap { group in
            group.element.members.sorted { a, b in
                let (da, db) = (position(a.element.facts?.discNumber), position(b.element.facts?.discNumber))
                if da != db { return da < db }
                let (ta, tb) = (position(a.element.facts?.trackNumber), position(b.element.facts?.trackNumber))
                return ta != tb ? ta < tb : a.offset < b.offset
            }.map(\.element)
        }
        return (first.map { [$0] } ?? []) + arranged
    }

    private static func canOpen(_ track: QueuedTrack) -> Bool {
        guard let facts = track.facts, facts.plays > 0, facts.duration >= WelcomeSong.shortest,
              let title = facts.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        return true
    }

    private static func plays(_ members: [(offset: Int, element: QueuedTrack)]) -> Int {
        members.reduce(0) { $0 + max(0, $1.element.facts?.plays ?? 0) }
    }

    private static func position(_ value: Int?) -> Int {
        guard let value, value > 0 else { return Int.max }
        return value
    }
}
