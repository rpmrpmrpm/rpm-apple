import Foundation

/// Why a station stands on the radio home: the person pinned it, saved it, heard it often, it is
/// local, the staff suggest it, or it is suggested from the person's taste.
public enum StationWhy: Sendable, Equatable {
    case pinned, saved, heard, local, staff, forYou
}

/// One station on the radio home, with the reason it is there.
public struct StationPick: Sendable, Equatable, Identifiable {
    public let station: RadioStation
    public let why: StationWhy

    public var id: String { station.uuid }

    public init(station: RadioStation, why: StationWhy) {
        self.station = station
        self.why = why
    }
}

/// What the phone's radio home shows, worked out from the lists it already has. There is no
/// network here: the lists come from the directory (the local stations, the world's most played
/// stations, a genre's stations, a group's stations), from ``RadioListens`` (the stations heard),
/// from the saved stations, from the groups the staff suggest, and from the stations the person
/// pinned.
///
/// A station is listed once on each part of the page. Two entries count as the same station when
/// one's uuid is the other's, or is one of the entries folded into it
/// (``RadioStation/alsoFiledAs``).
///
/// The same rules are in the Android app's `RadioHomePicks.kt`. Change both files together.
public enum RadioHomePicks {
    /// The most cards on the banner.
    public static let bannerMost = 6

    /// The most cards on the banner for the stations heard most ("On repeat").
    public static let bannerHeard = 2

    /// The most cards on the banner for the stations the staff suggest.
    public static let bannerStaff = 2

    /// The most lines on the quick selection: four panels of four, as on home.
    public static let quickMost = 16

    /// How many lines one panel of the quick selection holds, read down, as on home.
    public static let tall = 4

    /// How many saved stations the quick selection shows, after the pinned ones.
    public static let quickSaved = 3

    /// The most suggestions from the person's taste, unless the caller asks for another number
    /// (``suggested(home:abroad:country:known:most:)``).
    public static let suggestedMost = 16

    /// In the suggestions, how many stations from the listener's own country come before each one
    /// from another country.
    public static let homeRun = 2

    /// How many of the stations heard most are read for the person's taste.
    public static let tasteFrom = 20

    /// How many genres the suggestions are asked for.
    public static let tasteGenres = 2

    /// The banner: up to ``bannerHeard`` of the stations `heard` most, up to ``bannerStaff`` of the
    /// stations the `staff` suggest, and `others` for the rest, one of each in turn: heard, staff,
    /// other. `others` are the stations suggested from the person's taste, or the local stations
    /// while there is no taste to go by; `othersWhy` says which. When one list runs short, the rest
    /// of the heard stations, then the rest of the staff's, fill the banner.
    ///
    /// `dressed` says how good a station's card looks, as a number: the higher, the better. From
    /// each list, the best dressed stations are taken first, from anywhere in it; stations that are
    /// dressed alike keep the list's order. The banner then puts its best dressed cards first, in
    /// the order above. The radio home gives 2 for a station with a card picture and a description
    /// from the admin, 1 for a card picture alone, and 0 for neither: a card with its own picture
    /// looks better than one on its station's room.
    public static func banner(heard: [RadioStation], staff: [RadioStation], others: [RadioStation],
                              othersWhy: StationWhy = .forYou, most: Int = bannerMost,
                              dressed: (RadioStation) -> Int = { _ in 0 }) -> [StationPick] {
        var seen = Seen()
        var out: [StationPick] = []
        var lanes = [
            Lane(list: dressedFirst(heard, dressed), why: .heard, room: bannerHeard),
            Lane(list: dressedFirst(staff, dressed), why: .staff, room: bannerStaff),
            Lane(list: dressedFirst(others, dressed), why: othersWhy, room: most),
        ]
        while out.count < most {
            var took = false
            for at in lanes.indices {
                if out.count >= most || lanes[at].room <= 0 { continue }
                guard let pick = lanes[at].next(&seen) else {
                    lanes[at].room = 0
                    continue
                }
                out.append(pick)
                lanes[at].room -= 1
                took = true
            }
            if !took { break }
        }
        for at in lanes.indices {
            while out.count < most, let pick = lanes[at].next(&seen) { out.append(pick) }
        }
        return stableByDressed(out.map { ($0, dressed($0.station)) }).map { $0.0 }
    }

    /// The stations the staff suggest, for the banner: one from each suggested group in turn, the
    /// groups in the admin's order. Each `day` starts each group at another of its stations, so the
    /// banner shows a group's stations in turn from one day to the next. `day` is any count of
    /// days, such as the days since 1970. The banner still takes the best dressed of them first
    /// (``banner(heard:staff:others:othersWhy:most:dressed:)``); among those dressed alike, this
    /// order decides.
    public static func staff(_ groups: [[RadioStation]], day: Int) -> [RadioStation] {
        let turned = groups.filter { !$0.isEmpty }.map { list -> [RadioStation] in
            let count = list.count
            let from = ((day % count) + count) % count
            return Array(list[from...] + list[..<from])
        }
        var seen = Seen()
        var out: [RadioStation] = []
        let longest = turned.map(\.count).max() ?? 0
        for at in 0..<longest {
            for list in turned where at < list.count {
                if seen.add(list[at]) { out.append(list[at]) }
            }
        }
        return out
    }

    /// The one suggested group the radio home shows on the `launch`th launch of the app, counted
    /// from 1. The groups take turns in the admin's order, one launch each, so a person who opens
    /// the app again sees the next one. Nil when there are none.
    public static func staffGroup<T>(_ groups: [T], launch: Int) -> T? {
        guard !groups.isEmpty else { return nil }
        let count = groups.count
        return groups[(((launch - 1) % count) + count) % count]
    }

    /// The quick selection: what the person pinned, in the order they pinned it, then `savedMost`
    /// of their saved stations, then the suggestions. Pass the saved stations in the order to take
    /// them (``mostHeard(_:heard:)``).
    public static func quick(pinned: [RadioStation], saved: [RadioStation],
                             suggested: [RadioStation], most: Int = quickMost,
                             savedMost: Int = quickSaved) -> [StationPick] {
        var picks = Picks(most: most)
        for station in pinned { picks.add(station, .pinned) }
        var room = savedMost
        for station in saved {
            if room <= 0 { break }
            if picks.add(station, .saved) { room -= 1 }
        }
        for station in suggested { picks.add(station, .forYou) }
        return picks.list
    }

    /// The saved stations for their row: the one saved or heard most recently first. `saved` is in
    /// the order the stations were saved, oldest first. `savedAt` gives when each was saved, in Unix
    /// milliseconds, by its uuid in lower case (``FavoriteLedger/savedAt``). `heard` gives when each
    /// was last heard. Stations with neither come last, the newest saved first.
    public static func savedRow(_ saved: [RadioStation], savedAt: [String: Int64],
                                heard: [RadioListens.Listen]) -> [RadioStation] {
        var lastHeard: [String: Int64] = [:]
        for row in heard { lastHeard[row.station.uuid.lowercased()] = row.lastHeardAt * 1000 }
        let newestFirst = Array(saved.reversed())
        let touched = newestFirst.map { station in
            idsOf(station).map { max(savedAt[$0] ?? 0, lastHeard[$0] ?? 0) }.max() ?? 0
        }
        // Sorted by time, and by place within one time, so stations that tie stay newest saved
        // first. The order is stated in full because the standard sort does not promise to keep
        // the order of equal elements.
        return newestFirst.indices
            .sorted { touched[$0] != touched[$1] ? touched[$0] > touched[$1] : $0 < $1 }
            .map { newestFirst[$0] }
    }

    /// `saved` with the ones heard most first, as `heard` lists them (most heard first). The ones
    /// never heard follow, the newest saved first. `saved` is in the order the stations were saved,
    /// oldest first.
    public static func mostHeard(_ saved: [RadioStation], heard: [RadioListens.Listen]) -> [RadioStation] {
        var rank: [String: Int] = [:]
        for (at, row) in heard.enumerated() where rank[row.station.uuid.lowercased()] == nil {
            rank[row.station.uuid.lowercased()] = at
        }
        let newestFirst = Array(saved.reversed())
        let ranks = newestFirst.map { station in
            idsOf(station).map { rank[$0] ?? .max }.min() ?? .max
        }
        return newestFirst.indices
            .sorted { ranks[$0] != ranks[$1] ? ranks[$0] < ranks[$1] : $0 < $1 }
            .map { newestFirst[$0] }
    }

    /// The genres that `stations` play most, most first, at most `most`. Each station counts once
    /// for each genre its tags name (``RadioGenres/names(_:)``).
    ///
    /// Two genres with the same count keep the order in which they were first met, so the stations
    /// given first decide: pass the pinned and saved stations before the ones heard.
    public static func taste(_ stations: [RadioStation], most: Int = tasteGenres) -> [String] {
        var counts: [String: Int] = [:]
        var met: [String] = []
        for station in stations {
            var named = Set<String>()
            for genre in station.shownTags.flatMap({ RadioGenres.names($0) }) {
                guard named.insert(genre).inserted else { continue }
                if counts[genre] == nil { met.append(genre) }
                counts[genre, default: 0] += 1
            }
        }
        // Sorted by count, and by first meeting within one count. The order is stated in full
        // because the standard sort does not promise to keep the order of equal elements.
        let ranked = met.enumerated().sorted { one, other in
            let a = counts[one.element] ?? 0, b = counts[other.element] ?? 0
            return a != b ? a > b : one.offset < other.offset
        }
        return ranked.prefix(max(0, most)).map(\.element)
    }

    /// Suggestions from the person's taste. `home` and `abroad` hold one list for each genre of
    /// their taste: `home` the directory's answers for the listener's own `country`, `abroad` its
    /// answers for the whole world. Each takes one station from each genre in turn.
    ///
    /// ``homeRun`` stations from home come before each station from another country, so a few
    /// from elsewhere are mixed in. Of the stations from abroad, one from a country not met yet
    /// among them is taken first, so they come from many countries. When either runs out, the
    /// other fills the list. The stations in `known` (those already pinned, saved or heard) are
    /// left out, and so are the stations of `country` in `abroad`. At most `most`.
    public static func suggested(home: [[RadioStation]], abroad: [[RadioStation]], country: String?,
                                 known: [RadioStation], most: Int = suggestedMost) -> [RadioStation] {
        var seen = Seen()
        for station in known { _ = seen.add(station) }
        var fromHome = turns(home)[...]
        let ownCountry = country?.uppercased()
        var fromAbroad = turns(abroad).filter { station in
            guard let ownCountry else { return true }
            return station.countryCode?.uppercased() != ownCountry
        }
        var countries = Set<String>()
        var out: [RadioStation] = []

        func nextHome() -> RadioStation? {
            while let station = fromHome.popFirst() {
                if seen.add(station) { return station }
            }
            return nil
        }

        func nextAbroad() -> RadioStation? {
            fromAbroad.removeAll { seen.holds($0) }
            let at = fromAbroad.firstIndex { !countries.contains(($0.countryCode ?? "").uppercased()) } ?? 0
            guard at < fromAbroad.count else { return nil }
            let station = fromAbroad.remove(at: at)
            _ = seen.add(station)
            countries.insert((station.countryCode ?? "").uppercased())
            return station
        }

        while out.count < most {
            var took = false
            for _ in 0..<homeRun where out.count < most {
                if let station = nextHome() {
                    out.append(station)
                    took = true
                }
            }
            if out.count < most, let station = nextAbroad() {
                out.append(station)
                took = true
            }
            if !took { break }
        }
        return out
    }

    /// The stations of `stations` that are not in `without`, each once.
    public static func without(_ stations: [RadioStation], _ without: [RadioStation]) -> [RadioStation] {
        var seen = Seen()
        for station in without { _ = seen.add(station) }
        return stations.filter { seen.add($0) }
    }

    /// The quick selection cut into the panels it is drawn in: each panel filled down, then the
    /// next panel across, as home's quick selection is. A last panel that is short is returned
    /// short. An empty selection gives no panels.
    public static func inPanels(_ picks: [StationPick], tall: Int = tall) -> [[StationPick]] {
        guard tall > 0, !picks.isEmpty else { return [] }
        return stride(from: 0, to: picks.count, by: tall).map {
            Array(picks[$0..<min($0 + tall, picks.count)])
        }
    }

    /// One station from each list in turn: the first of each, then the second of each, and so on.
    private static func turns(_ lists: [[RadioStation]]) -> [RadioStation] {
        var out: [RadioStation] = []
        let longest = lists.map(\.count).max() ?? 0
        for at in 0..<longest {
            for list in lists where at < list.count { out.append(list[at]) }
        }
        return out
    }

    /// A station's uuid and the uuids folded into it, in lower case.
    private static func idsOf(_ station: RadioStation) -> [String] {
        ([station.uuid] + station.alsoFiledAs).map { $0.lowercased() }
    }

    /// `list` with the best dressed stations first. Stations dressed alike keep their order.
    private static func dressedFirst(_ list: [RadioStation],
                                     _ dressed: (RadioStation) -> Int) -> [RadioStation] {
        stableByDressed(list.map { ($0, dressed($0)) }).map { $0.0 }
    }

    /// The items with the highest number first. Items with the same number keep their order: the
    /// order is stated in full, because the standard sort does not promise to keep it.
    private static func stableByDressed<T>(_ items: [(T, Int)]) -> [(T, Int)] {
        items.enumerated()
            .sorted { one, other in
                one.element.1 != other.element.1 ? one.element.1 > other.element.1 : one.offset < other.offset
            }
            .map { $0.element }
    }

    /// One list the banner takes from, at most `room` stations in the turns.
    private struct Lane {
        let list: [RadioStation]
        let why: StationWhy
        var room: Int
        private var at = 0

        init(list: [RadioStation], why: StationWhy, room: Int) {
            self.list = list
            self.why = why
            self.room = room
        }

        /// The next station of the list that is not taken yet, taken, or nil at the end.
        mutating func next(_ seen: inout Seen) -> StationPick? {
            while at < list.count {
                let station = list[at]
                at += 1
                if seen.add(station) { return StationPick(station: station, why: why) }
            }
            return nil
        }
    }

    /// The ids already taken: each station by its uuid and the uuids folded into it, all in lower
    /// case.
    private struct Seen {
        private var ids = Set<String>()

        /// Takes `station` and returns true, or returns false when it is a station already taken.
        mutating func add(_ station: RadioStation) -> Bool {
            let all = RadioHomePicks.idsOf(station)
            if all.contains(where: { ids.contains($0) }) { return false }
            ids.formUnion(all)
            return true
        }

        /// Whether `station` is one already taken.
        func holds(_ station: RadioStation) -> Bool {
            RadioHomePicks.idsOf(station).contains { ids.contains($0) }
        }
    }

    /// A list of picks with no station twice, at most `most` long.
    private struct Picks {
        let most: Int
        private var seen = Seen()
        private(set) var list: [StationPick] = []

        init(most: Int) { self.most = most }

        var full: Bool { list.count >= most }

        /// Adds `station` and returns true, or returns false when the list is full or holds it
        /// already.
        @discardableResult
        mutating func add(_ station: RadioStation, _ why: StationWhy) -> Bool {
            guard !full, seen.add(station) else { return false }
            list.append(StationPick(station: station, why: why))
            return true
        }
    }
}
