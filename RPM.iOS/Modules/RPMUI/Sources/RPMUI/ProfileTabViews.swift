import SwiftUI
import RPMKit
import RPMRadio

// The tabs of a profile page that are not a feed: the favourites and the replies. See ``ProfilePage``.

/// The Favourites tab: Songs, Albums and Stations, each hidden while it is empty, with Show all under a section that
/// has more. On the reader's own page the switch that shares them: alone while it is off, at the foot while it is on.
struct FavoritesTab: View {
    let shown: ProfileTabsShown
    let isOwn: Bool

    /// The owner's name, for "{name} hasn't shared their favourites."
    let name: String
    let onShare: (Bool) -> Void
    let onMore: (RPMFavoriteKind) -> Void

    /// The sections opened with Show all: they read their next pages as they are scrolled.
    @State private var opened: Set<RPMFavoriteKind> = []

    var body: some View {
        if let trouble = shown.favoritesTrouble {
            ProfileQuiet(text: trouble)
        } else if let favorites = shown.favorites {
            if !favorites.shown {
                if isOwn {
                    shareCard(on: false)
                } else {
                    ProfileQuiet(text: Loc.get("Rpm_Profile_FavoritesHidden", name))
                }
            } else {
                if favorites.isEmpty {
                    ProfileQuiet(text: Loc.get(isOwn ? "Rpm_Profile_FavoritesEmptyOwn" : "Rpm_Profile_FavoritesEmpty"))
                }
                section(.songs, title: Loc.get("Rpm_Profile_FavoritesSongs"), favorites.songs) { row($0.item) }
                section(.albums, title: Loc.get("Rpm_Profile_FavoritesAlbums"), favorites.albums, tiles: true) {
                    RecommendTile(item: $0.item)
                }
                section(.stations, title: Loc.get("Rpm_Profile_FavoritesStations"), favorites.stations) { row($0.item) }
                if isOwn { shareCard(on: true) }
            }
        } else if !shown.favoritesAnswered {
            ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }

    /// One section, with its heading, its entries, and Show all while it has more.
    @ViewBuilder
    private func section<Item: RPMFavoriteItem, Entry: View>(
        _ kind: RPMFavoriteKind, title: String, _ page: RPMFavoritePage<Item>, tiles: Bool = false,
        @ViewBuilder entry: @escaping (Item) -> Entry
    ) -> some View {
        if !page.items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).rpmKicker()

                if tiles {
                    // The records side by side, scrolled sideways, as the record rows elsewhere in the app.
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(page.items, id: \.key) { entry($0) }
                            if page.next != nil && opened.contains(kind) { more(kind, page.items.count) }
                        }
                    }
                    .scrollIndicators(.hidden)
                } else {
                    ForEach(page.items, id: \.key) { entry($0) }
                    if page.next != nil && opened.contains(kind) { more(kind, page.items.count) }
                }

                if page.next != nil && !opened.contains(kind) {
                    Button(Loc.get("Rpm_Profile_ShowAll")) {
                        opened.insert(kind)
                        onMore(kind)
                    }
                    .buttonStyle(RPMGlassButton(.ghost, radius: 16, height: 34, stretches: false, inset: 18, size: 13))
                }
            }
            .padding(.bottom, 6)
        }
    }

    /// The wheel at the end of an opened section, which reads the next page when it is shown. It takes a new identity
    /// with each page, so it asks again while there is more.
    private func more(_ kind: RPMFavoriteKind, _ count: Int) -> some View {
        ProgressView()
            .tint(.white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .id(count)
            .onAppear { onMore(kind) }
    }

    /// A song or a station. A station can be saved, pinned and recommended from its long press, as on the radio.
    @ViewBuilder
    private func row(_ item: RPMRecommend) -> some View {
        if case .station(let listened) = item, let station = RadioStation(listened: listened) {
            RecommendItemRow(item: item).stationHold(station)
        } else {
            RecommendItemRow(item: item)
        }
    }

    /// The own page's switch, with what it does.
    private func shareCard(on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { on }, set: { onShare($0) })) {
                Text(Loc.get("Rpm_Profile_FavoritesShare"))
                    .font(RPMFont.display(14))
                    .foregroundStyle(.white)
            }
            .rpmControlTint()
            .disabled(shown.switching)

            Text(Loc.get("Rpm_Profile_FavoritesShareHint"))
                .font(RPMFont.display(12))
                .foregroundStyle(RPMInk.white(0x99 / 255))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RPMInk.white(0x12 / 255)) }
    }
}

/// A reply on the Replies tab: who it answered, a short quote of the post, then the reply with its votes. A tap opens
/// the post's thread.
struct AuthoredReplyCard: View {
    let item: RPMAuthoredReply

    /// The author's name in gold: a supporter.
    let gold: Bool

    /// Whether the reader may vote: not on their own reply.
    let canVote: Bool
    let onVote: (Int) -> Void
    let onOpen: () -> Void

    var body: some View {
        let reply = item.reply

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(Glyph.reply).font(RPMFont.icon(10))
                Text(Loc.get("Rpm_Profile_RepliedTo", item.answering))
                    .font(RPMFont.display(12))
                    .lineLimit(1)
            }
            .foregroundStyle(RPMInk.white(0x99 / 255))

            HStack(spacing: 8) {
                Rectangle()
                    .fill(RPMInk.white(0x33 / 255))
                    .frame(width: 2)
                Text(quote)
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0xAA / 255))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)

            Byline(name: reply.authorShown, millis: reply.createdAt, gold: gold, developer: reply.authorDeveloper)
                .padding(.top, 4)

            PostText(reply.body, size: 14)
                .foregroundStyle(RPMInk.white(0xE6 / 255))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 0) {
                VoteKeys(ups: reply.ups, downs: reply.downs, mine: reply.myVote, enabled: canVote, onVote: onVote)
                Spacer(minLength: 0)
                ReplyKey(count: item.post.replyCount, action: onOpen)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RPMInk.white(0x12 / 255)) }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }

    /// The post the reply is under, in two lines at most: what it recommends or its song, then its words.
    private var quote: String {
        let post = item.post
        let attached = post.recommend?.title ?? post.song.map(songLine) ?? ""
        let words = post.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return [attached, words].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// A quiet line in place of a list: empty, not read, or not ready yet.
struct ProfileQuiet: View {
    let text: String

    var body: some View {
        Text(text)
            .font(RPMFont.display(13))
            .foregroundStyle(RPMInk.white(0x88 / 255))
            .fixedSize(horizontal: false, vertical: true)
    }
}
