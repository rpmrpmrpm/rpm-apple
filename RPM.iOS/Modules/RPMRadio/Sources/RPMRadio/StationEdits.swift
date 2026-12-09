import Foundation

/// How the admin changed the way one station is shown (rpm.Admin's station edit page, published in
/// `radio/state`): its title, its tags, the line on its banner card, and whether it carries
/// advertising. Each value is nil where the station's own is used. `tags` replace the directory's
/// for genres only; the ads rule reads the directory's own, and `ads` overrides that rule
/// (``RadioStation/carriesAds``). The desktop's `StationEdit` and the Android `StationEdit`.
public struct StationEdit: Equatable, Hashable, Sendable {
    public let name: String?
    public let tags: [String]?
    public let description: String?
    /// True for a station the admin knows carries advertising, false for one that does not.
    public let ads: Bool?

    public init(name: String?, tags: [String]?, description: String?, ads: Bool? = nil) {
        self.name = name
        self.tags = tags
        self.description = description
        self.ads = ads
    }

    /// The edit with blank values as nil and tags read as the directory's are (trimmed, lower case,
    /// each once), or nil where nothing is left of it.
    public static func of(name: String?, tags: [String]?, description: String?,
                          ads: Bool? = nil) -> StationEdit? {
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let tagged = tags?.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        let line = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let edit = StationEdit(name: title?.isEmpty == false ? title : nil,
                               tags: tagged?.isEmpty == false ? tagged : nil,
                               description: line?.isEmpty == false ? line : nil,
                               ads: ads)
        return edit.name == nil && edit.tags == nil && edit.description == nil && edit.ads == nil
            ? nil : edit
    }
}

/// What the rpm API says about stations: the ones the admin hid, the ones shown with a different
/// title, tags or description, by lower-case uuid, the ones with a card picture, and the groups of
/// stations the admin made. The Android
/// `StationRules`. Applied when a list is
/// drawn, never when an answer is stored: the rules can land after the answer.
public struct StationRules: Equatable, Sendable {
    /// Lower-case uuids.
    public let hidden: Set<String>
    /// By lower-case uuid.
    public let edits: [String: StationEdit]
    /// The stations with a card picture.
    public let cards: StationCards
    /// The groups of stations the admin made, in the admin's order (``StationGroup``). A station
    /// of a group is still drawn through ``shown(_:)``, so a station the admin hid is left out of
    /// its group.
    public let groups: [StationGroup]

    public init(hidden: Set<String>, edits: [String: StationEdit], cards: StationCards = .none,
                groups: [StationGroup] = []) {
        self.hidden = hidden
        self.edits = edits
        self.cards = cards
        self.groups = groups
    }

    /// Nothing hidden, nothing edited and no card pictures: the app before the first answer.
    public static let none = StationRules(hidden: [], edits: [:])

    /// Whether the admin hid this one directory row, by its uuid in any case.
    ///
    /// Asked of each row, not of a station as the list shows it: a station is several rows folded
    /// into one, and the admin can hide some of them and keep the others. Use
    /// ``RadioResults/withoutHidden(_:_:)`` to apply this to a list, as ``shown(_:)`` does.
    public func isHidden(_ uuid: String) -> Bool {
        !hidden.isEmpty && hidden.contains(uuid.lowercased())
    }

    /// The admin's edit for `station`: its own entry's, else the first folded entry's that has one
    /// (the admin saves an edit under every entry of a station, so the folded entries are the fallback
    /// for a fold the admin's index grouped differently).
    public func edit(of station: RadioStation) -> StationEdit? {
        guard !edits.isEmpty else { return nil }
        if let own = edits[station.uuid.lowercased()] { return own }
        return station.alsoFiledAs.lazy.compactMap { self.edits[$0.lowercased()] }.first
    }

    /// `station` carrying its edit as the rules stand now, in place of any edit it already carried.
    public func edited(_ station: RadioStation) -> RadioStation {
        let edit = edit(of: station)
        guard edit != station.edit else { return station }
        var drawn = station
        drawn.edit = edit
        return drawn
    }

    /// `stations` without the hidden streams (``RadioResults/withoutHidden(_:_:)``), carrying their
    /// edits, with the full name given where two would print the same.
    public func shown(_ stations: [RadioStation]) -> [RadioStation] {
        RadioNames.distinguish(RadioResults.withoutHidden(stations, isHidden).map(edited))
    }

    /// The uuids of the stations the admin filed under `genre` by their tags, in a stable order. A
    /// genre search adds them to the directory's answer, which is asked by the directory's own tags and
    /// never returns them (``RadioResults/withRetagged(_:_:_:)``).
    public func retagged(into genre: String) -> [String] {
        edits.filter { _, edit in
            guard let tags = edit.tags else { return false }
            return RadioGenres.is(RadioNames.genres(tags), genre)
        }
        .keys.sorted()
    }
}
