import SwiftUI
import RPMKit
import RPMLibrary
import RPMRadio

/// Recommending a song, a record or a station on the reader's page, in one sheet with two steps.
///
/// **The picker**, when nothing was chosen yet (the key on the own Recommendations tab): Songs, Albums and Stations,
/// a search over the reader's own collection and saved stations, and what is playing first. **The compose step**,
/// straight away from a menu's Recommend: the item as the card draws it, a note, and Recommend. The Android phone's
/// sheet has the same two steps. A playlist cannot be recommended yet, so there is no playlist segment.
public struct RecommendSheet: View {
    /// The segments of the picker.
    enum Segment: String, CaseIterable {
        case songs, albums, stations
    }

    private let albums: [CloudAlbum]
    private let stations: [RadioStation]
    private let playing: RPMRecommend?
    private let onSend: (RPMRecommend, String, Bool) async -> PostResult
    private let onClose: () -> Void

    /// Whether the sheet opened on the picker: the compose step then has a back key to it.
    private let picks: Bool

    @State private var item: RPMRecommend?
    @State private var note = ""
    @State private var sending = false
    @State private var failed = false
    @State private var sent = false
    @State private var offending = false
    @State private var segment = Segment.songs
    @State private var asked = ""
    @State private var found: [RPMRecommend] = []
    @FocusState private var typing: Bool

    /// - Parameters:
    ///   - item: what to recommend; nil opens the picker.
    ///   - albums: the reader's own collection, for the picker.
    ///   - stations: the reader's saved stations, for the picker.
    ///   - playing: the song or the station playing, the picker's first row; nil when nothing plays.
    ///   - onSend: sends the recommendation with its note. The flag asks the server to hold back a note that may
    ///     offend (``PostResult/mayOffend``); "Post anyway" sends it again without.
    public init(item: RPMRecommend?, albums: [CloudAlbum], stations: [RadioStation], playing: RPMRecommend?,
                onSend: @escaping (RPMRecommend, String, Bool) async -> PostResult, onClose: @escaping () -> Void) {
        _item = State(initialValue: item)
        self.picks = item == nil
        self.albums = albums
        self.stations = stations
        self.playing = playing
        self.onSend = onSend
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if picks && item != nil {
                    Button { item = nil } label: {
                        Text(Glyph.back)
                            .font(RPMFont.icon(15))
                            .foregroundStyle(RPMInk.white(0xCC / 255))
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Loc.get("Rpm_Profile_Back"))
                }
                Spacer()
                CloseKey(action: onClose)
            }
            .padding(.horizontal, 8)

            if let item {
                compose(item)
            } else {
                picker
            }
        }
        // On a phone on its side the content keeps to a column in the middle, and the ground still
        // fills the screen. See ``SwiftUI/View/sheetColumn()``.
        .sheetColumn()
        .background { PageGroundView(wire: "") }
        .confirmationDialog(Loc.get("Feed_MayOffendTitle"), isPresented: $offending, titleVisibility: .visible) {
            Button(Loc.get("Feed_PostAnyway"), role: .destructive) { send(ask: false) }
            // Back to the note, with the text kept.
            Button(Loc.get("Feed_EditPost"), role: .cancel) {}
        } message: {
            Text(Loc.get("Feed_MayOffendBody"))
        }
    }

    // ── the compose step ──

    private func compose(_ item: RPMRecommend) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RecommendBlock(item: item)
                    // In the sheet the row is what is being sent, not something to play.
                    .environment(\.recommendedTap, nil)

                TextField("", text: $note,
                          prompt: Text(Loc.get("Rpm_Profile_RecommendNote")).foregroundStyle(RPMInk.white(0x66 / 255)),
                          axis: .vertical)
                    .lineLimit(3...8)
                    .font(RPMFont.display(15))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .padding(12)
                    .rpmFieldFace(radius: 10)
                    // The server takes no more than this, so a long note is not refused after it was typed.
                    .onChange(of: note) { _, typed in
                        if typed.count > RPMCommunityClient.longestWallPost {
                            note = String(typed.prefix(RPMCommunityClient.longestWallPost))
                        }
                    }

                if failed {
                    ProfileQuiet(text: Loc.get("Rpm_Profile_RecommendFailed"))
                }

                if sent {
                    Text(Loc.get("Rpm_Profile_RecommendSent"))
                        .font(RPMFont.display(14))
                        .foregroundStyle(.white)
                } else {
                    Button { send(ask: true) } label: {
                        if sending {
                            ProgressView().tint(.white).scaleEffect(0.8)
                        } else {
                            Text(Loc.get("Rpm_Profile_RecommendSend"))
                        }
                    }
                    .buttonStyle(RPMGlassButton(.primary, radius: 16, height: 40, stretches: true, inset: 18, size: 14))
                    .disabled(sending)
                }
            }
            .padding(.horizontal, RPMLayout.margin)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    private func send(ask: Bool) {
        guard let item, !sending, !sent else { return }
        sending = true
        failed = false
        Task {
            let result = await onSend(item, note.trimmingCharacters(in: .whitespacesAndNewlines), ask)
            sending = false
            switch result {
            case .posted:
                Haptics.commit()
                sent = true
                // Long enough to read that it is on the page.
                try? await Task.sleep(for: .seconds(1.2))
                onClose()
            case .mayOffend:
                offending = true
            case .failed:
                failed = true
            case .nothing:
                break
            }
        }
    }

    // ── the picker ──

    private var picker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Loc.get("Rpm_Profile_RecommendPick"))
                .font(RPMFont.display(18))
                .foregroundStyle(.white)

            Picker(Loc.get("Rpm_Profile_RecommendPick"), selection: $segment) {
                Text(Loc.get("Rpm_Profile_FavoritesSongs")).tag(Segment.songs)
                Text(Loc.get("Rpm_Profile_FavoritesAlbums")).tag(Segment.albums)
                Text(Loc.get("Rpm_Profile_FavoritesStations")).tag(Segment.stations)
            }
            .pickerStyle(.segmented)

            RPMSearchBox(text: $asked, prompt: Loc.get("Rpm_Profile_RecommendSearch"), typing: $typing)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let playing {
                        Text(Loc.get("Rpm_Profile_RecommendPlaying")).rpmKicker()
                        pick(playing)
                    }
                    ForEach(Array(found.enumerated()), id: \.offset) { _, row in
                        pick(row)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, RPMLayout.margin)
        // Searched off the main thread, as the library's search is: a collection can hold tens of thousands of songs.
        .task(id: segment.rawValue + "\u{1F}" + asked) {
            let albums = self.albums
            let stations = self.stations
            let segment = self.segment
            let asked = self.asked
            let rows = await Task.detached(priority: .userInitiated) {
                RecommendSearch.find(segment, asked, albums: albums, stations: stations)
            }.value
            guard !Task.isCancelled else { return }
            found = rows
        }
    }

    /// One row of the picker: picking it opens the compose step.
    private func pick(_ row: RPMRecommend) -> some View {
        Button {
            typing = false
            item = row
        } label: {
            RecommendItemRow(item: row, edge: 44)
                .environment(\.recommendedTap, nil)
        }
        .buttonStyle(.plain)
    }
}

/// What the picker finds: the songs and the records of the collection that hold the words, as the library's search
/// finds them (``SongSearch``), or the saved stations whose name holds them, folded as the artists' search folds
/// names. With no words: no songs, every record, every saved station.
enum RecommendSearch {
    static func find(_ segment: RecommendSheet.Segment, _ asked: String, albums: [CloudAlbum],
                     stations: [RadioStation]) -> [RPMRecommend] {
        let words = asked.trimmingCharacters(in: .whitespaces)
        switch segment {
        case .songs:
            return SongSearch.through(albums, for: words).compactMap { RPMRecommend.of($0.track, on: $0.album) }
        case .albums:
            let records = words.isEmpty ? albums : SongSearch.records(albums, for: words)
            return records.compactMap { RPMRecommend.of($0) }
        case .stations:
            let wanted = ArtistWall.searchKey(words)
            let kept = wanted.isEmpty ? stations
                : stations.filter { ArtistWall.searchKey($0.name).contains(wanted) }
            return kept.map { RPMRecommend.of($0) }
        }
    }
}
