import Foundation

/// rpm's own record of the radio: the logo the API has chosen for each station, the card picture the
/// admin chose for some, and what the admin has decided about stations. This is the phone's version of the desktop's `RadioLogoApi` and `RadioState`.
///
/// **Requests go through ``Transport``, like every other API call.** Each request therefore carries the
/// app key (both endpoints are public reads, and they refuse a caller without it), waits for a network,
/// and is retried on a transient failure by ``Gated``.
///
/// **Why the logo comes from here first.** Radio Browser has no usable picture for about 38% of the stations it
/// lists, and a dead one for another 19%. The `tools/StationLogos` script visited each station's own website
/// and chose a 512px mark for 42,750 of the 59,654 stations. So the API's answer is usually better than what the directory has.
public struct RadioRepositoryClient: Sendable {
    private let transport: Transport

    public init(transport: Transport) {
        self.transport = transport
    }

    /// What the admin has decided. See `RadioStateController` in the API.
    public struct State: Decodable, Sendable, Equatable {
        /// Changes whenever a logo is set by hand. Empty if that has never happened.
        public let logos: String

        /// Stations not to show, by uuid.
        public let hidden: [String]

        /// Stations shown with a different title, tags or description, or marked for ads, by uuid
        /// (the admin's station edit page). Empty from an API that sends no edits.
        public let edits: [String: Edit]

        /// The stations with a card picture: a 16:9 picture the admin chose for the station's card, served
        /// at `radio/card/{uuid}` (see ``card(station:stamp:)``). Listed under every row of a station, as
        /// edits are. Empty from an API that sends none.
        public let cards: [String]

        /// Changes whenever a card picture changes. It goes in the picture's address, as ``logos`` does
        /// for a logo. Empty if no card picture was ever set.
        public let cardStamp: String

        /// One station's edit as the API sends it; a nil value is the directory's own.
        public struct Edit: Decodable, Sendable, Equatable {
            public let name: String?
            public let tags: [String]?
            public let description: String?
            /// True for a station that carries advertising, false for one that does not. Nil leaves
            /// it to the app's own rule (`RadioAds`). Not sent when the admin did not set it.
            public let ads: Bool?

            public init(name: String?, tags: [String]?, description: String?, ads: Bool? = nil) {
                self.name = name; self.tags = tags; self.description = description; self.ads = ads
            }
        }

        /// The groups of stations the admin made, such as every stream of one broadcaster, in the
        /// admin's order. Empty from an API that sends none.
        public let groups: [Group]

        /// Changes whenever a group's banner or logo picture changes. It goes in the pictures'
        /// addresses (``groupPicture(id:logo:stamp:)``), as ``cardStamp`` does for a card picture.
        public let groupStamp: String

        /// One group of stations as the API sends it. Every value is optional on the wire: a missing
        /// value reads as empty, false or nil. The app's `StationGroup` checks what is usable.
        public struct Group: Decodable, Sendable, Equatable {
            public let id: String
            public let name: String

            /// The directory uuids of the group's stations, in the admin's order.
            public let stations: [String]

            /// Whether the admin suggests the group on the radio home.
            public let suggested: Bool

            /// Whether the group has a banner picture.
            public let banner: Bool

            /// One line about the group, such as its slogan.
            public let description: String?

            /// A few paragraphs about the broadcaster, separated by a blank line.
            public let bio: String?

            /// The broadcaster's own pages, in the admin's order.
            public let links: [Link]

            /// Whether the group has a logo picture of its own.
            public let logo: Bool

            /// The uuid of the station whose logo stands for the group when it has no logo picture.
            public let logoStation: String?

            /// One link: the address, and the name the admin gave it, if any.
            public struct Link: Decodable, Sendable, Equatable {
                public let url: String
                public let name: String?

                public init(url: String, name: String? = nil) {
                    self.url = url
                    self.name = name
                }

                public init(from decoder: any Decoder) throws {
                    let c = try decoder.container(keyedBy: CodingKeys.self)
                    url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
                    name = try? c.decodeIfPresent(String.self, forKey: .name)
                }

                private enum CodingKeys: String, CodingKey { case url, name }
            }

            public init(id: String, name: String, stations: [String], suggested: Bool = false,
                        banner: Bool = false, description: String? = nil, bio: String? = nil,
                        links: [Link] = [], logo: Bool = false, logoStation: String? = nil) {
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

            public init(from decoder: any Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
                name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
                stations = (try? c.decodeIfPresent([String].self, forKey: .stations)) ?? []
                suggested = (try? c.decodeIfPresent(Bool.self, forKey: .suggested)) ?? false
                banner = (try? c.decodeIfPresent(Bool.self, forKey: .banner)) ?? false
                description = try? c.decodeIfPresent(String.self, forKey: .description)
                bio = try? c.decodeIfPresent(String.self, forKey: .bio)
                links = (try? c.decodeIfPresent([Link].self, forKey: .links)) ?? []
                logo = (try? c.decodeIfPresent(Bool.self, forKey: .logo)) ?? false
                logoStation = try? c.decodeIfPresent(String.self, forKey: .logoStation)
            }

            private enum CodingKeys: String, CodingKey {
                case id, name, stations, suggested, banner, description, bio, links, logo, logoStation
            }
        }

        public init(logos: String, hidden: [String], edits: [String: Edit] = [:],
                    cards: [String] = [], cardStamp: String = "",
                    groups: [Group] = [], groupStamp: String = "") {
            self.logos = logos
            self.hidden = hidden
            self.edits = edits
            self.cards = cards
            self.cardStamp = cardStamp
            self.groups = groups
            self.groupStamp = groupStamp
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            logos = try c.decodeIfPresent(String.self, forKey: .logos) ?? ""
            hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
            // A malformed edits object is no edits, not a failed answer: the hidden list must still land.
            edits = (try? c.decodeIfPresent([String: Edit].self, forKey: .edits)) ?? [:]
            // The same for the card pictures: without them the cards are drawn as before.
            cards = (try? c.decodeIfPresent([String].self, forKey: .cards)) ?? []
            cardStamp = (try? c.decodeIfPresent(String.self, forKey: .cardStamp)) ?? ""
            // The same for the groups: without them the radio home has no staff suggestions.
            groups = (try? c.decodeIfPresent([Group].self, forKey: .groups)) ?? []
            groupStamp = (try? c.decodeIfPresent(String.self, forKey: .groupStamp)) ?? ""
        }

        private enum CodingKeys: String, CodingKey {
            case logos, hidden, edits, cards, cardStamp, groups, groupStamp
        }
    }

    /// Whether a stored answer may be used instead of asking the server.
    public enum Reading: Sendable {
        /// The first read after launch. The URL cache keeps an answer for an hour. Without this, a
        /// restart would show the state from before a change made in the admin.
        case pastTheStore

        /// Any later read. An answer less than an hour old is used.
        case stored
    }

    public func state(_ reading: Reading) async throws -> State {
        let (status, data) = try await transport.raw(
            "GET", "radio/state",
            cache: reading == .pastTheStore ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy)

        guard (200..<300).contains(status) else { throw RPMError.status(status) }

        do { return try RPMJSON.decoder.decode(State.self, from: data) }
        catch { throw RPMError.decoding(error) }
    }

    /// A station's logo as the API holds it.
    public enum Logo: Sendable, Equatable {
        /// The picture's bytes: WebP for a raster image, and a PNG drawn from it by the server for a
        /// drawing (see ``RadioRepositoryClient/rasterEdge``).
        case found(Data)

        /// The crawl found no logo for this station. This is an answer, and the server lets it be
        /// cached for a day.
        case none
    }

    /// - Parameter stamp: The ``State/logos`` stamp currently held, or empty before the first answer.
    ///   It goes in the address, not in a header. The URL cache keeps a logo for thirty days, and a new
    ///   address is the one change it cannot miss. See `RadioLogoApi.For`.
    /// - Throws: When the server gave no answer about this station (offline, or a 5xx after the retries).
    ///   This is not the same as ``Logo/none``, and a caller must not store it as if it were.
    public func logo(station uuid: String, stamp: String) async throws -> Logo {
        // The uuid is about to become part of a path, so it is checked, as the desktop does. A value
        // that is not a uuid has no logo here.
        guard let id = UUID(uuidString: uuid) else { return .none }

        var path = "radio/logo/\(id.uuidString.lowercased())?raster=\(Self.rasterEdge)"
        if !stamp.isEmpty {
            path += "&v=" + (stamp.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }

        let (status, data) = try await transport.raw("GET", path, cache: .useProtocolCachePolicy)

        switch status {
        case 200..<300 where !data.isEmpty: return .found(data)
        case 404: return .none
        default: throw RPMError.status(status)
        }
    }

    /// The long side, in pixels, of a logo the server draws for this app.
    ///
    /// Some logos are stored as SVG drawings, and `UIImage` cannot open an SVG. Without this the app
    /// skipped rpm's logo for those stations and showed the directory's, often a 32 pixel favicon or
    /// nothing, while the desktop and the admin showed rpm's. With `raster` in the address the server
    /// sends a PNG of the drawing instead. A raster logo is sent as it is. 512 is the size the desktop
    /// draws a drawing at for its largest surface.
    public static let rasterEdge = 512

    /// A station's card picture as the API holds it: the bytes as the admin uploaded them, or nil where
    /// the station has none (404). Ask only for a station that ``State/cards`` lists.
    ///
    /// - Parameter stamp: The ``State/cardStamp`` currently held. It goes in the address, as a logo's
    ///   stamp does, so a changed picture is a new address that the url cache has not kept.
    /// - Throws: When the server gave no answer about this station (offline, or a 5xx after the retries).
    public func card(station uuid: String, stamp: String) async throws -> Data? {
        // The uuid is about to become part of a path, so it is checked, as for a logo.
        guard let id = UUID(uuidString: uuid) else { return nil }

        var path = "radio/card/\(id.uuidString.lowercased())"
        if !stamp.isEmpty {
            path += "?v=" + (stamp.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }

        let (status, data) = try await transport.raw("GET", path, cache: .useProtocolCachePolicy)

        switch status {
        case 200..<300 where !data.isEmpty: return data
        case 404: return nil
        default: throw RPMError.status(status)
        }
    }

    /// The address of a station group's banner picture (`radio/group/{id}`), or of its logo picture
    /// with `logo` (`radio/group/{id}/logo`). Nil for an id that cannot be part of a path.
    ///
    /// It is an address and not a read, because the pictures are drawn by views that load an
    /// address with the app key (`RemotePicture` in the app). The API is the host, so the key is
    /// sent (``AppKey/owns(_:)``).
    ///
    /// - Parameter stamp: The ``State/groupStamp`` currently held. It goes in the address, so a
    ///   changed picture is a new address that no cache has kept.
    public func groupPicture(id: String, logo: Bool, stamp: String) -> URL? {
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let escaped = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }

        var path = "radio/group/\(escaped)" + (logo ? "/logo" : "")
        if !stamp.isEmpty {
            path += "?v=" + (stamp.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }
        return URL(string: path, relativeTo: transport.base)?.absoluteURL
    }
}
