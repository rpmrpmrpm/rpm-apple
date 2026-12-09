import Foundation
import RPMKit

/// Stations the admin put together as one group, such as every stream of one broadcaster.
/// `radio/state` lists the groups. The Android apps' `StationGroup`.
///
/// A group the admin marked as a suggestion (``suggested``) is shown on the phone's radio home under
/// its own heading: a glass card with the group's banner picture, and a row of the group's stations
/// over the foot of the card. The card opens the group's page: the banner, the ``description`` and
/// the ``bio``, the stations, and the ``links``.
public struct StationGroup: Equatable, Hashable, Sendable, Identifiable {
    /// The admin's id for the group. The pictures are served under it.
    public let id: String

    /// The group's name, as the admin wrote it. It is read out for the banner picture.
    public let name: String

    /// The directory uuids of the group's stations, in lower case, in the order the admin put them.
    public let stations: [String]

    public let suggested: Bool

    /// The address of the group's banner picture, or nil when the admin gave it none.
    public let banner: URL?

    /// One line about the group, such as its slogan, or nil.
    public let description: String?

    /// A few paragraphs about the broadcaster, or nil. Paragraphs are separated by a blank line.
    public let bio: String?

    /// The broadcaster's own pages: its website, its pages on social media, where to support it. In
    /// the admin's order.
    public let links: [StationLink]

    /// The address of the group's own logo picture, or nil when the admin gave it none. It stands
    /// for the group where one square picture does, such as the square on the group page's banner.
    public let logo: URL?

    /// The uuid of the station whose logo stands for the group when it has no logo picture of its
    /// own, or nil for its first station. Always one of ``stations``.
    public let logoStation: String?

    public init(id: String, name: String, stations: [String], suggested: Bool, banner: URL?,
                description: String? = nil, bio: String? = nil, links: [StationLink] = [],
                logo: URL? = nil, logoStation: String? = nil) {
        self.id = id
        self.name = name
        self.stations = stations
        self.suggested = suggested
        self.banner = banner
        self.description = description
        self.bio = bio
        self.links = links
        self.logo = logo
        self.logoStation = logoStation
    }

    /// The group as the API sent it, or nil when it has no id, no name or no station. A link that is
    /// not a web address is left out, and so is a `logoStation` that is not one of the group's
    /// stations.
    ///
    /// - Parameter address: the address of the group's banner picture, or of its logo picture when
    ///   the flag is true (``RadioRepositoryClient/groupPicture(id:logo:stamp:)``). Asked only for a
    ///   picture the API says the group has.
    public static func of(_ wire: RadioRepositoryClient.State.Group,
                          address: (_ id: String, _ logo: Bool) -> URL?) -> StationGroup? {
        let id = wire.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = wire.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let uuids = wire.stations
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !id.isEmpty, !name.isEmpty, !uuids.isEmpty else { return nil }

        let links = wire.links.compactMap { link -> StationLink? in
            let url = link.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = url.lowercased()
            guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else { return nil }
            return StationLink(url: url, name: filled(link.name))
        }
        let chosen = wire.logoStation?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return StationGroup(id: id, name: name, stations: uuids, suggested: wire.suggested,
                            banner: wire.banner ? address(id, false) : nil,
                            description: filled(wire.description), bio: filled(wire.bio),
                            links: links,
                            logo: wire.logo ? address(id, true) : nil,
                            logoStation: chosen.flatMap { uuids.contains($0) ? $0 : nil })
    }

    /// The station of `stations` whose logo stands for the group: the one the admin chose, else the
    /// first.
    public func logoStation(of stations: [RadioStation]) -> RadioStation? {
        if let logoStation,
           let chosen = stations.first(where: { $0.uuid.caseInsensitiveCompare(logoStation) == .orderedSame }) {
            return chosen
        }
        return stations.first
    }

    /// `value` trimmed, or nil when nothing is left of it.
    private static func filled(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// One of a group's links. `name` is what the admin called it, or nil: the app then names it by its
/// site (``site``). The Android apps' `StationLink`.
public struct StationLink: Equatable, Hashable, Sendable {
    public let url: String
    public let name: String?

    public init(url: String, name: String? = nil) {
        self.url = url
        self.name = name
    }

    /// The site the link goes to, known by its host.
    public var site: LinkSite { LinkSite.of(url) }

    /// The link's host without "www.": "pinguinradio.com". Empty for an address that cannot be read.
    public var host: String {
        guard let host = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased()
        else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The address as it is shown beside the name: without the scheme, "www." or a closing slash.
    public var shown: String {
        var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            break
        }
        if text.hasPrefix("www.") { text = String(text.dropFirst(4)) }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

/// The sites a group's link is known to go to, by host. A link to any other host is ``other``: the
/// broadcaster's own site, or a page the admin named. ``brand`` is the site's own name, which is not
/// translated. The Android apps' `LinkSite`.
public enum LinkSite: CaseIterable, Sendable {
    case facebook, instagram, x, youTube, tikTok, spotify, soundCloud, mixcloud, bandcamp, bluesky,
         threads, twitch, patreon, discord, other

    /// The site's own name, or nil for ``other``.
    public var brand: String? {
        switch self {
        case .facebook: "Facebook"
        case .instagram: "Instagram"
        case .x: "X"
        case .youTube: "YouTube"
        case .tikTok: "TikTok"
        case .spotify: "Spotify"
        case .soundCloud: "SoundCloud"
        case .mixcloud: "Mixcloud"
        case .bandcamp: "Bandcamp"
        case .bluesky: "Bluesky"
        case .threads: "Threads"
        case .twitch: "Twitch"
        case .patreon: "Patreon"
        case .discord: "Discord"
        case .other: nil
        }
    }

    /// The hosts that belong to the site.
    private var hosts: [String] {
        switch self {
        case .facebook: ["facebook.com", "fb.com"]
        case .instagram: ["instagram.com"]
        case .x: ["x.com", "twitter.com"]
        case .youTube: ["youtube.com", "youtu.be"]
        case .tikTok: ["tiktok.com"]
        case .spotify: ["spotify.com"]
        case .soundCloud: ["soundcloud.com"]
        case .mixcloud: ["mixcloud.com"]
        case .bandcamp: ["bandcamp.com"]
        case .bluesky: ["bsky.app"]
        case .threads: ["threads.net", "threads.com"]
        case .twitch: ["twitch.tv"]
        case .patreon: ["patreon.com"]
        case .discord: ["discord.gg", "discord.com"]
        case .other: []
        }
    }

    /// The site of `url`: the one whose host it is, or a sub-domain of. ``other`` for any other host.
    public static func of(_ url: String) -> LinkSite {
        let host = StationLink(url: url).host
        guard !host.isEmpty else { return .other }
        return allCases.first { site in
            site.hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        } ?? .other
    }
}

extension StationRules {
    /// The groups the admin marked as suggestions, in the admin's order. A group without a banner
    /// picture is left out: its card would be empty. The admin says so beside the group.
    public var suggestedGroups: [StationGroup] {
        groups.filter { $0.suggested && $0.banner != nil }
    }

    /// The group with `id`, or nil where the rules have none: a group the admin has since removed.
    public func group(_ id: String) -> StationGroup? {
        groups.first { $0.id == id }
    }

    /// The suggested groups to offer at the foot of `group`'s page: every suggested group but
    /// `group` itself.
    public func others(than group: StationGroup) -> [StationGroup] {
        suggestedGroups.filter { $0.id != group.id }
    }
}
