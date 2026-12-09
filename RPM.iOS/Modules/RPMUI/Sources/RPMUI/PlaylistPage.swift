import SwiftUI
import RPMSharedUI
import QuartzCore
import RPMKit
import RPMLibrary
import RPMAudio
import RPMArt
import RPMStages
import RPMDesign

/// What the menu at the top right of a playlist page offers.
///
/// **The caller states it, and there is no default.** Which items a list may have depends on whose
/// list it is and who made it, and a default would put Delete on a list that cannot be deleted.
public enum PlaylistMenu {
    /// No menu: the queue, the favourite songs, and another account's playlist, where none of the
    /// items could be used.
    case none

    /// A playlist on this account. Add songs and Rearrange follow the page's own `adding` and
    /// `canReorder`, which can be off for a list that holds songs this phone cannot see.
    ///
    /// - onRename: gives the list another name. Answers why it failed, or nil.
    /// - onDelete: deletes the list. Answers why it failed, or nil.
    case own(onRename: (String) async -> String?, onDelete: () async -> String?)

    /// A list rpm made from the collection. Its songs and its name are rpm's, so adding,
    /// rearranging, editing and deleting are shown greyed. `onNewList` shows another selection of
    /// the same list, and is nil when the computer sent no other selection.
    case generated(onNewList: (() -> Void)?)
}

/// One list of songs: a stored playlist, the favourite songs, or the queue.
///
/// The layout is the same as ``AlbumPage``: the list's picture large and centred, the name, how
/// much is in the list, the line about it, and the round keys. All of these scroll away with the
/// songs. The back key floats over the page at the top left, and the list's menu
/// (``PlaylistMenu``) at the top right, where a record has its heart.
///
/// A playlist has Play in the middle and Shuffle beside it, as a record does. **The queue has no
/// Play**, because what is in it is already playing, or there is nothing to play. Its row has
/// Shuffle and Rearrange.
public struct PlaylistPage: View {
    private let title: String
    private let tracks: [CloudTrack]
    private let missing: Int
    private let covers: any CoverStore

    /// Whether this is the queue. The queue is the only list that this phone owns, so it is the
    /// only list whose rows can be removed.
    private let isQueue: Bool

    /// Which part of the list is on the screen, and which rows may be dragged where.
    ///
    /// **The caller states it. There is no default.** The queue is shown from the point where the
    /// current listening session began. If a record was started at track ten, the nine tracks
    /// above it were never played, and showing them would suggest that they were. The played part
    /// of the queue is not rearranged. A stored playlist is `.whole`: all of it is shown, and
    /// every row may be moved anywhere. See ``QueueLook``.
    private let look: QueueLook

    /// Whether the user can reorder the rows by dragging.
    ///
    /// True for the queue, and true for a stored playlist **when the phone can see all of its
    /// tracks**. A write sends the whole order, so a list with songs that this phone cannot
    /// identify would become shorter every time the user dragged a row. It is never true for
    /// another user's playlist, because the new order is written to the account that owns the
    /// list.
    private let canReorder: Bool

    /// The playlist that songs can be added to, or nil when songs cannot be added. The queue is
    /// filled by playing music, and the favourite songs are all songs that the user marked, so
    /// users do not add songs to either of them, and a plus key on them would have no meaning.
    /// It is also nil for another user's playlist, because adding a song would write to their
    /// account.
    private let adding: PlaylistSet?

    /// The library to pick from, for the panel that the plus key opens.
    private let albums: [CloudAlbum]

    private let onPlay: (Int, Tapped) -> Void
    private let onShuffle: () -> Void
    private let onRemove: (IndexSet) -> Void

    /// Both positions are indices in `tracks`, and the target position is counted **after** the
    /// dragged row has been removed. The screen's own indices and the framework's insertion
    /// point stay in this file: ``QueueRows/drop(_:_:from:to:count:)`` translates them, and it
    /// has tests.
    private let onMove: (Int, Int) -> Void
    private let onBack: () -> Void

    /// The menu at the top right. See ``PlaylistMenu``.
    ///
    /// A generated list's new selection is in it. **Only a list that the computer generated has
    /// one**, and only while the run that the computer sent has more songs than are on the
    /// screen. This code does not cut the list. The computer sends enough songs for several
    /// lists, and the closure steps to the next slice, so it answers in the same frame and works
    /// without a network signal.
    private let menu: PlaylistMenu

    /// Adds songs to the playlist. Returns an error message when it failed, and nil when done.
    private let onAdd: (PlaylistSet, [CloudTrack]) async -> String?

    /// The list's own picture, if it has one: the id that the store keeps it under and the shelf
    /// it is on. Nil for the queue and the favourite songs, which have no cover, and then the
    /// header shows the cover of the first record in the list.
    private let picture: ListPicture?

    /// The list that this page shows, when the cloud holds a track order for it. Nil for the
    /// queue and the favourite songs.
    ///
    /// **It is held next to ``picture`` and does not replace it**, because the two answer
    /// different questions: where the cover is fetched from, and what the list IS. Only the frame
    /// of a generated list needs the second, and only the header reads it.
    private let showing: PlaylistSet?

    private let isTrackMarked: (CloudTrack) -> Bool

    /// Whether a song is on this account's own shelf.
    ///
    /// **There is no default, unlike `isTrackMarked`.** A borrowed song can be neither marked nor
    /// added to a playlist. The mark would be stored against an id that this account does not
    /// own, and a playlist names songs by id, so a song from another user's collection cannot be
    /// found here. This one answer decides whether those actions are offered, and a default
    /// would allow a page to be built without it.
    private let isTrackMine: (CloudTrack) -> Bool
    private let onMarkTrack: (CloudTrack, Bool) -> Void
    private let onFile: (CloudTrack) -> Void

    /// What "play after this song" means on these rows. **There is no default**, unlike the two
    /// parameters before it: this page shows the running order as well as stored lists, and the
    /// two cases need different answers. See ``TrackActions/UpNext``.
    private let upNext: TrackActions.UpNext

    /// The download key beside Play, or nil where there is none to offer: the queue, the
    /// favourite songs, the songs played lately, and another account's playlist. See
    /// ``DownloadKey``.
    private let download: DownloadKey?

    public init(title: String, tracks: [CloudTrack], missing: Int,
                covers: any CoverStore, isQueue: Bool, look: QueueLook,
                canReorder: Bool = false,
                adding: PlaylistSet? = nil, albums: [CloudAlbum] = [],
                onPlay: @escaping (Int, Tapped) -> Void,
                onShuffle: @escaping () -> Void,
                onRemove: @escaping (IndexSet) -> Void,
                onMove: @escaping (Int, Int) -> Void,
                onBack: @escaping () -> Void,
                menu: PlaylistMenu,
                onAdd: @escaping (PlaylistSet, [CloudTrack]) async -> String? = { _, _ in nil },
                picture: ListPicture? = nil,
                showing: PlaylistSet? = nil,
                isTrackMarked: @escaping (CloudTrack) -> Bool = { _ in false },
                isTrackMine: @escaping (CloudTrack) -> Bool,
                onMarkTrack: @escaping (CloudTrack, Bool) -> Void = { _, _ in },
                onFile: @escaping (CloudTrack) -> Void = { _ in },
                upNext: TrackActions.UpNext,
                download: DownloadKey? = nil) {
        self.title = title
        self.tracks = tracks
        self.missing = missing
        self.covers = covers
        self.isQueue = isQueue
        self.look = look
        self.canReorder = canReorder
        self.adding = adding
        self.albums = albums
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onRemove = onRemove
        self.onMove = onMove
        self.onBack = onBack
        self.menu = menu
        self.onAdd = onAdd
        self.picture = picture
        self.showing = showing
        self.isTrackMarked = isTrackMarked
        self.isTrackMine = isTrackMine
        self.onMarkTrack = onMarkTrack
        self.onFile = onFile
        self.upNext = upNext
        self.download = download
    }

    /// Whether the panel that picks songs is shown.
    @State private var picking = false

    /// The width of the header's column, for a decade list's article, which is cut to it on its first
    /// layout (see ``CentredAboutText``).
    @State private var aboutColumn: CGFloat = 0

    /// Whether the list is in rearranging mode. On this platform rearranging is a mode and not a
    /// handle on every row.
    ///
    /// The Uno phone app draws a grip on every queue row and implements the drag itself, because
    /// Uno has no swipe actions and no reorder. iOS has both. The framework's reorder shows the
    /// grips only when the user turns rearranging on. That is acceptable, because the
    /// framework's gesture handling is better than a custom drag inside a scrolling list.
    @State private var rearranging = false

    /// Whether the sheet that changes the list's name is shown.
    @State private var naming = false

    /// Whether the question before a delete is shown.
    @State private var askingDelete = false

    /// Why the last change from the menu failed, shown in an alert until it is closed.
    @State private var trouble: String?

    /// The picture used for the whole page background: **this list's own cover and nothing
    /// else.**
    ///
    /// Nil when the list has no cover, and then the app's own background is used. A record from
    /// inside the list is not the list's picture. The square in the header falls back to a
    /// record because a square must show something, but the page background does not need to.
    /// The desktop app also removes its wash when the list has no cover, and does not borrow a
    /// record's cover: see `PlaylistView.ShowWashAsync`, and `PlaylistView.Lend`, which gives the
    /// same picture to the whole window.
    @State private var wash: Cover?

    /// The colours of the room behind the page, stored as a transition and not as a single
    /// value. The colours arrive a moment after the page, and the dissolve makes the change
    /// gradual. The app's own blue is used until they arrive. See ``RPMStages/RoomDissolve``.
    @State private var paint = RoomDissolve.still

    /// Whether the app is in the foreground. The square of a generated list moves only then,
    /// because a shader that keeps running in the background only heats the phone.
    @Environment(\.scenePhase) private var phase

    /// The rows on the screen: the whole list, or the part of the queue that the current
    /// listening session has reached. Every callback receives `row.at`, the position in
    /// `tracks`, and never the row's position on the screen.
    private var rows: [QueueRow] { QueueRows.of(tracks, look) }

    private var empty: Bool { rows.isEmpty }

    /// The width of the page, used for the size of the square at the top. It is measured from
    /// the background, where it does not affect the layout, for the reason that ``AlbumPage``
    /// gives.
    private struct PageWidth: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }

    @State private var width: CGFloat = 0

    /// Whether the page is laid out for a phone on its side: the picture beside its name and keys,
    /// the songs beside them, as on the record page (``Beside``).
    @Environment(\.sideLayout) private var sideways

    /// The page's size on its side, for where its header stands. See ``SideBand``.
    @State private var besideRoom = BesideRoom()

    /// This page, among the pages that colour the glass. See ``PageColour``.
    @State private var colourPage = UUID()

    /// Back, letting go of the page's colour first, so the glass changes as the page slides away
    /// and not after it has gone.
    private func goBack() {
        PageColour.shared.release(colourPage)
        onBack()
    }

    /// **The layout is the same as the album page**: one `List` holds the top of the page and the
    /// songs, so the square, the name and the keys scroll away with the list, and the back key
    /// floats over it. It is a `List` because its rows can be removed and rearranged, and the
    /// framework's swipe and reorder work only inside a `List`.
    public var body: some View {
        page
        .background { backdrop }
        .rpmFloatingBack(RPMBackKey(label: Loc.get("AddMusic_Back"), action: goBack))
        // The menu, across from the back key and in the same glass, where a record has its heart.
        .overlay(alignment: .topTrailing) {
            corner
                .frame(height: RPMLayout.backRow)
                .padding(.trailing, RPMLayout.margin)
        }
        .environment(\.editMode, .constant(rearranging ? .active : .inactive))
        .overlay {
            if picking, let set = adding {
                NewPlaylistSheet(
                    errand: .add(to: set), albums: albums, covers: covers,
                    commit: { _, tracks in await onAdd(set, tracks) },
                    onClose: { picking = false })
                    .transition(.opacity)
            } else if naming, case .own(let onRename, _) = menu {
                PlaylistNameSheet(errand: .rename(title), onSave: onRename,
                                  onSaved: { naming = false }, onCancel: { naming = false })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: picking)
        .animation(.easeOut(duration: 0.18), value: naming)
        .confirmationDialog(Loc.get("Rpm_PlaylistDelete_Title", title), isPresented: $askingDelete,
                            titleVisibility: .visible) {
            Button(Loc.get("Rpm_PlaylistMenu_Delete"), role: .destructive) { delete() }
            Button(Loc.get("Common_Cancel"), role: .cancel) {}
        } message: {
            Text(Loc.get("Rpm_PlaylistDelete_Body"))
        }
        .alert(trouble ?? "", isPresented: Binding(get: { trouble != nil },
                                                   set: { if !$0 { trouble = nil } })) {
            Button(Loc.get("Common_OK"), role: .cancel) {}
        }
        .task(id: title) { await dress() }
        // The glass takes the list's colour while it is on screen.
        .coloursGlass(glass, page: colourPage)
    }

    /// The page for the way the phone is held: the picture over the name and the songs under them,
    /// or on its side the picture beside its name and keys and the songs beside them.
    @ViewBuilder
    private var page: some View {
        if sideways { besidePage } else { tallPage }
    }

    /// The upright page: one list, the header first.
    private var tallPage: some View {
        songList { header.scrollProbe() }
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: PageWidth.self, value: geometry.size.width)
                }
            }
            .onPreferenceChange(PageWidth.self) { width = $0 }
    }

    /// The page on its side: the list's column on the left and the songs on the right, as on the
    /// record page. Each scrolls on its own, and both start level under the back key.
    private var besidePage: some View {
        let left = Beside.column(besideRoom.width)
        return HStack(spacing: 0) {
            DissolvingScroll(under: RPMSafeArea.top + RPMLayout.backRow) {
                besideHeader(side: SideBand.of(besideRoom), left: left)
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .frame(width: left)

            songList { Color.clear.frame(height: RPMSafeArea.top + RPMLayout.backRow).scrollProbe() }
        }
        .measuresBeside(into: $besideRoom)
    }

    /// The songs in one `List`, after `head`: the header upright, and on its side the room for the
    /// back key.
    private func songList<Head: View>(@ViewBuilder head: () -> Head) -> some View {
        List {
            head().plainRow()

            if empty {
                nothing.plainRow()
            } else {
                songs
            }

            // The space at the bottom belongs to whatever is last on the page.
            Color.clear.frame(height: 40).plainRow()
        }
        .listStyle(.plain)
        // The rows are laid out at the width of the list and not the width of the cell, so a
        // swipe moves them and does not squeeze them. See ``View/rowsKeepTheirWidth()``.
        .rowsKeepTheirWidth()
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollIndicators(.hidden)
        // The list extends behind the status bar, and content that scrolls up behind the clock
        // and the back key fades into the page background there, as on the home page. This comes
        // before the backdrop and the back key, so the mask applies to the list and not to
        // anything placed over it, and the back key keeps the safe area.
        .ignoresSafeArea(edges: .top)
        .dissolvesAtTop(under: RPMSafeArea.top + RPMLayout.backRow)
    }

    /// The colour the list gives the glass: a generated list's own middle colour, as its frame and
    /// room have, else the main colour of its cover. Nil for a list with neither.
    private var glass: Color? {
        if let framed = FramedList.of(showing) { return framed.look.trio.mid.color }
        return wash?.colours.glass
    }

    // ── the menu ──

    /// The key at the top right: Done while the rows are being rearranged, so the way out of
    /// that mode is where the way in was, and the menu otherwise. Nothing for a list with no menu.
    @ViewBuilder
    private var corner: some View {
        if rearranging && !isQueue {
            Button {
                Haptics.pick()
                withAnimation { rearranging = false }
            } label: {
                Text(Glyph.check).font(RPMFont.icon(15)).foregroundStyle(RPMInk.white(0xE6 / 255))
            }
            .buttonStyle(RPMGlassKey(edge: 40))
            .accessibilityLabel(Loc.get("CloudChip_StageDone"))
        } else if hasMenu {
            Menu {
                menuItems
            } label: {
                Text(Glyph.menu)
                    .font(RPMFont.icon(15))
                    .foregroundStyle(RPMInk.white(0xE6 / 255))
                    // The glass that ``RPMGlassKey`` draws, on the label: a menu is not a button
                    // and takes no button style.
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                    .rpmGlass(Circle())
            }
            .accessibilityLabel(Loc.get("Common_MoreOptions"))
        }
    }

    private var hasMenu: Bool {
        if case .none = menu { return false }
        return true
    }

    /// The items. A playlist on this account has the four that change it; a generated list has
    /// its new selection first, and the four greyed, so the menu has the same shape on every list.
    @ViewBuilder
    private var menuItems: some View {
        switch menu {
        case .none:
            EmptyView()

        case .own:
            changes(open: true)

        case .generated(let onNewList):
            Button {
                Haptics.pick()
                onNewList?()
            } label: {
                Label(Loc.get("Playlists_GenerateNew"), systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(onNewList == nil)

            changes(open: false)
        }
    }

    /// Add songs, Rearrange, Edit and Delete. `open` is false on a list rpm made, where all four
    /// are greyed.
    @ViewBuilder
    private func changes(open: Bool) -> some View {
        Button { picking = true } label: {
            Label(Loc.get("Rpm_Playlist_AddSongs"), systemImage: "plus")
        }
        .disabled(!open || adding == nil)

        Button {
            Haptics.pick()
            withAnimation { rearranging = true }
        } label: {
            Label(Loc.get("Rpm_Queue_Rearrange"), systemImage: "arrow.up.arrow.down")
        }
        .disabled(!open || !canReorder || rows.count < 2)

        Button { naming = true } label: {
            Label(Loc.get("Rpm_PlaylistMenu_Edit"), systemImage: "pencil")
        }
        .disabled(!open)

        Button(role: .destructive) { askingDelete = true } label: {
            Label(Loc.get("Rpm_PlaylistMenu_Delete"), systemImage: "trash")
        }
        .disabled(!open)
    }

    /// Deletes the list, then leaves the page. On a failure the page stays and says why.
    private func delete() {
        guard case .own(_, let onDelete) = menu else { return }

        Task {
            if let failed = await onDelete() {
                trouble = failed
            } else {
                Haptics.commit()
                onBack()
            }
        }
    }

    /// The page background: **the list's room, moving**. It fills the whole page, as the album
    /// page's blurred cover does. A dark gradient over it keeps the rows readable whatever the
    /// room does. Where the room cannot be drawn, the list's own cover is used, blurred.
    @ViewBuilder
    private var backdrop: some View {
        if RoomView.works {
            // Inside a `Color.clear` and clipped: ``RoomView`` takes the size that it is offered,
            // and this keeps it at the size of the page.
            Color.clear
                .overlay {
                    RoomView(colours: paint, sound: .still, foot: 1,
                             running: phase == .active, breathes: true, zero: .whenShown,
                             seed: showing?.id ?? title)
                }
                .clipped()
                .overlay {
                    // Lighter at the top, where the square and the name are, and darker further
                    // down, where the rows are.
                    LinearGradient(
                        stops: [.init(color: .black.opacity(0x22 / 255), location: 0),
                                .init(color: .black.opacity(0x77 / 255), location: 0.45),
                                .init(color: .black.opacity(0x99 / 255), location: 1)],
                        startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
        } else {
            ArtGround(picture: wash?.image, accent: wash?.accent, showing: title,
                      colours: lit)
        }
    }

    /// The size of the cover, as on the album page: about six tenths of the page width, so the
    /// name, the count and the keys are visible without scrolling on the smallest phone that the
    /// app supports.
    private var coverEdge: CGFloat {
        min(max((width > 0 ? width : 390) * 0.62, 160), 360).rounded()
    }

    // ── the top of the page ──

    /// Loads the page's appearance: this list's own cover, and the colours of the room behind
    /// the page.
    ///
    /// **One read for both**, because they depend on each other: the colours are taken from the
    /// cover, as in the desktop app. A generated list has its own three colours, taken from what
    /// the list IS and not from any picture, and its frame uses the same three colours.
    private func dress() async {
        // This list's own cover, which is the only picture used for the page background. A
        // generated list is asked for it too: its photograph that is shipped with the app, or the
        // store's image, is the picture that its frame is cut around. The frame is drawn over
        // that picture and does not replace it.
        let own: Cover? = if let picture {
            await covers.picture(of: picture, edge: Self.washEdge)
        } else {
            nil
        }

        wash = own

        if let framed = FramedList.of(showing) {
            paint = framed.room
            return
        }

        // Use the colours of the list's own cover and nothing else: a record inside a list is not
        // the list's artwork. The desktop app takes the colours of its room from the list's cover
        // in the same way; see PlaylistView.OpenRoom. A list with no cover keeps the app's own
        // blue.
        guard let read = own?.colours else { return }

        paint = paint.toward(.from(tint: read.dominant?.asFloats,
                                   glow: read.highlight?.asFloats,
                                   shade: read.shade?.asFloats),
                             at: CACurrentMediaTime())
    }

    /// The colours of the page when the list has no cover at all: a generated list that has a
    /// room instead of a cover.
    ///
    /// These are the list's own three colours, which its frame also uses, so the square at the
    /// top of the page and the page background look like one list. It is empty for every other
    /// list, which uses its cover or the app's own background.
    private var lit: [Color] {
        guard let framed = FramedList.of(showing), framed.look.roomed else { return [] }
        return [framed.look.trio.hot.color, framed.look.trio.mid.color, framed.look.trio.deep.color]
    }

    /// The size at which the page's picture is loaded. It is small on purpose: the picture is
    /// blurred to a radius of sixty before it is shown, so a full-size decode would waste pixels.
    /// It is also the same size that is used to take the colours, so the background needs no
    /// second read.
    private static let washEdge: Double = 72

    /// The square, the name, how much is in the list, and the keys. This is the album page's top
    /// section, with the list's own picture where the album page has a cover.
    private var header: some View {
        VStack(spacing: 12) {
            // Space for the status bar and the back key, which floats and does not scroll with
            // the page. The list starts at the top of the screen.
            Color.clear.frame(height: RPMSafeArea.top + RPMLayout.backRow)

            sleeve(edge: coverEdge)

            nameLine
                .padding(.top, 10)

            holdingChip

            aboutLine(top: 4)

            keys
        }
        .frame(maxWidth: .infinity)
        // Inside the margins: the width a decade list's article is laid out in.
        .measuresWidth(into: $aboutColumn)
        .padding(.horizontal, RPMLayout.margin)
        .padding(.bottom, 14)
    }

    /// The header on a phone on its side, laid out as the record page's is there
    /// (``BesideColumn``): the picture beside the back key with the name and the chip under it,
    /// the keys one above the other at the end of the column, and the line about the list under
    /// them all.
    private func besideHeader(side: SideBand, left: CGFloat) -> some View {
        let edge = Beside.sleeve(left)
        return BesideColumn(side: side, edge: edge) {
            sleeve(edge: edge)
            nameLine
            holdingChip
        } keys: {
            keyFaces
        } under: {
            aboutLine(top: 12)
                .frame(maxWidth: .infinity)
                .measuresWidth(into: $aboutColumn)
        }
    }

    /// The list's name.
    private var nameLine: some View {
        Text(title)
            .font(RPMFont.displayBold(24))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(3)
    }

    /// How much is in the list, shown as a chip, like the album page shows the length of the
    /// record.
    private var holdingChip: some View {
        Text(PlaylistWords.holding(rows.count, length, missing: missing))
            .font(RPMFont.display(12))
            .foregroundStyle(RPMInk.white(0xE6 / 255))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(RPMInk.white(0x1F / 255)))
    }

    /// What the list is and who is on it: the line under the name in the desktop app. It is placed
    /// where the album page puts its description, above the keys, in the same font. Centred, as
    /// the album page centres the text about a record. `top` is the space above it, kept only while
    /// there is a line.
    ///
    /// A decade list has an article of its own: its lead under the name, with Read more to unfold
    /// the rest. It stands where the album page puts Wikipedia's text, in the same look.
    @ViewBuilder
    private func aboutLine(top: CGFloat) -> some View {
        if let decadeArticle {
            CentredAboutText(article: EncyclopediaArticle(language: "", title: title,
                                                          extract: decadeArticle, url: ""),
                             column: aboutColumn, whole: true)
                .padding(.top, top)
        } else if let about {
            Text(about)
                .font(AboutText.font)
                .foregroundStyle(AboutText.ink)
                .lineSpacing(AboutText.lineSpacing)
                .multilineTextAlignment(.center)
                // One more line than the desktop app allows, because the column is narrower: a
                // mood list's sentence and its names need about three lines on a phone.
                .lineLimit(blurb == nil ? 2 : 3)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, top)
        }
    }

    /// The article of a decade list, or nil for any other list. See ``DecadeArticle``.
    private var decadeArticle: String? {
        guard let showing, showing.origin == .generated, let cut = showing.cut else { return nil }
        return DecadeArticle.text(kind: cut.kind, genre: cut.genre, decade: cut.decade)
    }

    /// The line under the name: a mood list's sentence, then "Featuring" and the artists. Nil for
    /// the queue, which is not a playlist, and for a list with nothing to show. See
    /// ``PlaylistFeatures/line(blurb:credits:)``. It is taken from the songs that this page
    /// shows, as the desktop app does with its rows, so it always agrees with them.
    private var about: String? {
        guard !isQueue else { return nil }
        return PlaylistFeatures.line(blurb: blurb, credits: tracks.map(\.artist))
    }

    /// The sentence for a generated mood list, or nil for any other list. See ``MoodBlurb``.
    private var blurb: String? {
        guard let showing, showing.origin == .generated, let cut = showing.cut else { return nil }
        return MoodBlurb.sentence(kind: cut.kind, genres: tracks.map { $0.tags?.genre })
    }

    /// The list's picture, square and centred, filling the whole square, like the album page's
    /// cover. The queue and the favourite songs have no cover, so they show the cover of the
    /// first record.
    private func sleeve(edge: CGFloat) -> some View {
        PlaylistSleeve(list: picture, track: rows.first?.track, glyph: Glyph.record,
                       edge: edge, mark: 52, covers: covers,
                       framed: FramedList.of(showing), roomDrifts: phase == .active)
    }

    /// The round keys, as on the album page: Shuffle, then Play in the middle in a glass circle,
    /// then the download key (``DownloadButton``). A list with no download key keeps its place
    /// empty, so Play stays in the middle of the page.
    ///
    /// **The queue has no Play**, because what is in it is already playing, or there is nothing
    /// to play. It has Shuffle and Rearrange; a playlist has Rearrange in its menu.
    ///
    /// The desktop app has one more key: it sends the whole set to the DJ and plays it as one run.
    /// It is not here because the mixer is not available in this app, and a key that does nothing
    /// is worse than no key.
    private var keys: some View {
        HStack(spacing: 12) { keyFaces }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
    }

    /// The keys, for a row upright and for a column on a phone on its side.
    @ViewBuilder
    private var keyFaces: some View {
        roundKey(Glyph.shuffle, Loc.get("AlbumMenu_Shuffle"), action: onShuffle)
            .disabled(empty)
            .opacity(empty ? 0.4 : 1)

        if isQueue {
            // Shown only when there is something to rearrange. While rearranging, the key
            // shows a tick to leave the mode.
            if canReorder && rows.count > 1 {
                roundKey(rearranging ? Glyph.check : Glyph.grip,
                         rearranging ? Loc.get("CloudChip_StageDone")
                                     : Loc.get("Rpm_Queue_Rearrange")) {
                    Haptics.pick()
                    withAnimation { rearranging.toggle() }
                }
            }
        } else {
            Button { onPlay(rows.first?.at ?? 0, .list) } label: {
                // The triangle's weight is left of its middle, so it is moved right a little
                // to look centred in the circle.
                Text(Glyph.play)
                    .font(RPMFont.icon(18))
                    .foregroundStyle(RPMInk.white(0xF5 / 255))
                    .offset(x: 2)
            }
            .buttonStyle(RPMGlassKey(edge: 50))
            .accessibilityLabel(Loc.get("Rpm_Playlist_PlayList"))
            .disabled(empty)
            .opacity(empty ? 0.4 : 1)

            if let download {
                DownloadButton(key: download, bare: true)
            } else {
                Color.clear.frame(width: 56, height: 50)
            }
        }
    }

    /// A key beside Play: the glyph alone, as the album page draws Shuffle.
    private func roundKey(_ glyph: String, _ said: String,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(glyph)
                .font(RPMFont.icon(17))
                .foregroundStyle(RPMInk.white(0xF0 / 255))
                .frame(width: 56, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(said)
    }

    /// The total duration of the rows on the screen.
    private var length: Duration {
        .seconds(rows.reduce(0.0) { $0 + ($1.track.tags?.durationSeconds ?? 0) })
    }

    // ── the songs ──

    /// The songs, as rows of the page's list.
    @ViewBuilder
    private var songs: some View {
        // **Identity, position and place on the screen are three different things**, and
        // ``QueueRows`` keeps them apart. If a row is identified by its position, it keeps that
        // identity through a reorder but gets the contents of a different song. While the list
        // animates this, it draws two rows in one place and a gap where the third was.
        ForEach(rows) { row in
            Button { onPlay(row.at, .song) } label: { self.row(row.track) }
                .buttonStyle(RowPress())
                .trackActions(row.track, marked: isTrackMarked(row.track),
                              mine: isTrackMine(row.track), upNext: upNext,
                              swipes: .onItsRow, onMark: onMarkTrack, onFile: onFile)
                .plainRow()
                // A running order is changed only after the current position: songs that were
                // already played are not rearranged, and neither is the song that is playing. A
                // stored playlist has no current position, so every row can move.
                .moveDisabled(!canReorder || row.state != .coming)
                // **Both of these are only for the queue, and neither is attached anywhere else.**
                // An empty `swipeActions` is not the same as no `swipeActions`: the edge is still
                // claimed, and the row opens a little with nothing behind it and closes again. A
                // stored playlist has no swipe keys, so it must not claim the edges either.
                .modifier(QueueRowKeys(
                    on: isQueue, playing: look.playing, at: row.at,
                    remove: { onRemove(IndexSet(integer: row.at)) },
                    move: onMove))
        }
        .onMove { from, to in
            // Positions within this `ForEach`, not within the whole list: the top section of the
            // page above it is not counted.
            guard let plan = QueueRows.drop(rows, look, from: from, to: to,
                                            count: tracks.count) else { return }
            Haptics.tick()
            onMove(plan.from, plan.to)
        }
    }

    /// The album page's row, with the record's own cover where the album page has a track number.
    /// The songs of a playlist come from many records, and the cover shows which record a song
    /// is from.
    private func row(_ track: CloudTrack) -> some View {
        HStack(spacing: 14) {
            // The playing bars in a dark circle on the cover while the song plays. They read
            // which song plays by themselves, so a change of track does not draw the page again.
            // See ``SongCoverMarks``.
            PlaylistSleeve(track: track, glyph: Glyph.record, edge: 40,
                           mark: 16, covers: covers)
                .overlay { SongCoverMarks(rpmId: track.rpmId, edge: 40, badge: false) }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(track.title ?? "")
                        .font(RPMFont.display(16))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    // The E (explicit) mark after the title, inside the layout, so a long title is
                    // shortened to leave room for it and does not run under it.
                    if track.isExplicit { ExplicitMark() }
                }

                Text(said(track))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0x77 / 255))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // The song's download mark just before its length; on a list with no key (the
            // favourite songs, the songs played lately), the tick on a song that is on the phone.
            // The queue has no download marks. See ``SongEnd``.
            SongEnd(rpmId: track.rpmId, length: AlbumPage.length(track.duration),
                    download: download, loose: !isQueue)
        }
        .padding(.leading, RPMLayout.margin)
        .padding(.trailing, 20)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        // A swipe makes the cell narrower, but this row keeps its width. See
        // ``View/keepsItsWidth()``.
        .keepsItsWidth()
    }

    /// Artist and album on one line, as in the mini player.
    private func said(_ track: CloudTrack) -> String {
        let artist = track.artist ?? ""
        let album = track.album ?? ""

        switch (artist.isEmpty, album.isEmpty) {
        case (false, false): return "\(artist) · \(album)"
        case (false, true): return artist
        case (true, false): return album
        case (true, true): return ""
        }
    }

    // ── nothing to list ──

    /// **It shows why the list is empty, not only that it is empty.** There are three different
    /// cases, and each needs a different message: a playlist whose tracks have not finished
    /// uploading, a playlist that has no songs yet, and the queue, which is not a playlist.
    private var nothing: some View {
        Text(isQueue
             ? Loc.get("Rpm_Queue_Empty")
             : missing > 0
               ? PlaylistWords.waitingOn(missing)
               : adding != nil
                 ? Loc.get("Rpm_Playlist_Empty")
                 : Loc.get("Rpm_Playlist_EmptyPlain"))
            .font(RPMFont.display(15))
            .foregroundStyle(RPMInk.white(0xCC / 255))
            .multilineTextAlignment(.center)
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PlaylistWords {
    /// The message for tracks that are in a playlist but not in the store yet. This can happen:
    /// the cloud names tracks by id, and the computer uploads the running order before the audio
    /// has finished uploading.
    public static func waitingOn(_ missing: Int) -> String {
        missing == 1
            ? Loc.get("Rpm_Playlist_MissingOne")
            : Loc.get("Rpm_Playlist_Missing", missing)
    }
}

/// The two swipe keys of a row in the **running order**. A row that is not in a running order
/// gets no swipe edges at all.
///
/// They are the same two keys as in the queue panel over the player, in the same places with the
/// same words: swipe the row right to play it after the current song, and left to remove it.
/// See ``QueueOverlay``, which is the other list that shows the same queue. The same action
/// must look the same in both places, or the user would see two different actions.
private struct QueueRowKeys: ViewModifier {
    let on: Bool

    /// The index of the song that is playing, which both keys are measured from.
    let playing: Int?

    /// This row's position in the queue itself, never its position on the screen.
    let at: Int

    let remove: () -> Void
    let move: (Int, Int) -> Void

    /// Whether moving this row up to just after the playing song would change anything. The
    /// playing song cannot be put after itself, and the song that is already next is already
    /// there. In both cases the key would promise an action and then do nothing.
    private var canMoveUp: Bool { at != playing && at != (playing ?? -1) + 1 }

    @ViewBuilder
    func body(content: Content) -> some View {
        if on {
            // The trailing key is on every row of a running order. The leading key is not, and
            // where it is missing, the edge is left out and not left empty.
            let row = content.swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    Haptics.commit()
                    remove()
                } label: {
                    Label(Loc.get("Details_RemoveArt"), systemImage: "trash")
                }
            }

            if canMoveUp {
                row.swipeActions(edge: .leading) {
                    Button {
                        Haptics.commit()
                        move(at, (playing ?? -1) + 1)
                    } label: {
                        Label(Loc.get("AlbumMenu_PlayNext"),
                              systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    .tint(RPMInk.white(0x33 / 255))
                }
            } else {
                row
            }
        } else {
            content
        }
    }
}
