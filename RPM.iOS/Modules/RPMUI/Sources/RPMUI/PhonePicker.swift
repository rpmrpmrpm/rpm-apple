import SwiftUI
import UIKit
import Observation
import RPMKit
import RPMSharedUI
import RPMUpload

/// The picker of the music library: its albums, playlists and songs, each with a tick, and a footer that
/// says what is picked, with the Upload key.
///
/// It opens from the Add music sheet, where every album the collection does not hold starts ticked,
/// and from "Choose what to upload" when rpm cloud is full, where the tracks that wait start ticked.
public struct PhonePicker: View {
    public enum Mode: Sendable, Equatable {
        /// Add music: every album the collection does not hold starts ticked.
        case add
        /// Choose what to upload when rpm cloud is full: these queued-track ids, the tracks that wait,
        /// start ticked. Upload makes the ticked tracks the ones that wait.
        case replaceWaiting(Set<String>)
    }

    private let music: PhoneMusic
    private let held: HeldMusic?
    private let mode: Mode
    private let leave: () -> Void
    private let upload: @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void

    @State private var book = PickerBook()
    @State private var tab: Tab = .albums
    @State private var sending = false

    private enum Tab: Hashable { case albums, playlists, songs }

    /// - Parameters:
    ///   - held: the albums of the own collection, to mark them; nil while the collection is not read.
    ///   - leave: the back key (Add music) or the close key (Choose what to upload).
    ///   - upload: Upload was pressed with these tracks and playlists. The caller closes the picker.
    public init(music: PhoneMusic, held: HeldMusic?, mode: Mode, leave: @escaping () -> Void,
                upload: @escaping @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void) {
        self.music = music
        self.held = held
        self.mode = mode
        self.leave = leave
        self.upload = upload
    }

    public var body: some View {
        VStack(spacing: 0) {
            header

            Picker("", selection: $tab) {
                Text(Loc.get("Upload_TabAlbums")).tag(Tab.albums)
                Text(Loc.get("Upload_TabPlaylists")).tag(Tab.playlists)
                Text(Loc.get("Upload_TabSongs")).tag(Tab.songs)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 14)
            // The list scrolls under this edge, so the space keeps the rows clear of the tabs.
            .padding(.bottom, 10)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if music.access == .granted, let list = book.list { footer(list) }
        }
        // A new listing (the library changed) builds the list again; the ticks stay.
        .task(id: music.listing) { await book.follow(music, held: held, mode: mode) }
    }

    // ── the header ──

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: leave) {
                Text(isAdding ? Glyph.back : Glyph.close)
                    .font(RPMFont.icon(14))
                    .foregroundStyle(.white)
            }
            .buttonStyle(RPMGlassKey())
            .accessibilityLabel(Loc.get(isAdding ? "Rpm_Profile_Back" : "About_Close"))

            Text(Loc.get("Upload_LibraryTile"))
                .font(RPMFont.displayBold(17))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)

            Button(Loc.get("Upload_PickAll")) {
                guard let list = book.list else { return }
                pickAll(list)
            }
            .buttonStyle(.plain)
            .font(RPMFont.displayBold(15))
            .foregroundStyle(RPMInk.white(0.85))
            .frame(width: 64, height: 40, alignment: .trailing)
            .disabled(book.list == nil || music.access != .granted)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var isAdding: Bool {
        if case .add = mode { return true }
        return false
    }

    /// Ticks everything in the tab shown that the collection does not hold, as when the picker opens.
    /// An album, song or playlist that is held is ticked by tapping it.
    private func pickAll(_ list: PickerList) {
        switch tab {
        case .albums: book.tracks.formUnion(list.startTicks())
        case .playlists: book.lists.formUnion(list.playlists.map(\.sourceId).filter { !list.heldPlaylists.contains($0) })
        case .songs: book.tracks.formUnion(list.songs.filter { !list.heldSongs.contains($0.persistentID) }.map { Self.id(of: $0) })
        }
        Haptics.pick()
    }

    // ── the list ──

    @ViewBuilder
    private var content: some View {
        if music.access != .granted {
            Self.message(Loc.get("Upload_LibraryAccess")) {
                Button(Loc.get("Upload_AllowAccess")) { Task { await music.allowAccess() } }
                    .buttonStyle(RPMGlassButton(.ghost, stretches: false))
            }
        } else if let list = book.list {
            rows(list)
        } else if music.unreadable {
            Self.message(Loc.get("Upload_LibraryUnreadable")) {
                Button(Loc.get("Rpm_Library_Retry")) { Task { await music.read() } }
                    .buttonStyle(RPMGlassButton(.ghost, stretches: false))
            }
        } else {
            RecordSpinner(diameter: 96)
        }
    }

    private func rows(_ list: PickerList) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                switch tab {
                case .albums:
                    ForEach(list.albums) { albumRow($0) }
                    songsFooter(list, empty: list.albums.isEmpty)
                case .playlists:
                    playlistRows(list)
                case .songs:
                    ForEach(list.songs, id: \.persistentID) { songRow($0, held: list.heldSongs.contains($0.persistentID)) }
                    songsFooter(list, empty: list.songs.isEmpty)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
        // Each tab opens at its top.
        .id(tab)
    }

    private func albumRow(_ album: PickerAlbum) -> some View {
        let ids = album.trackIds
        let ticked = !ids.isEmpty && ids.allSatisfy(book.tracks.contains)
        let line = album.alreadyHeld ? Loc.get("Web_ImportAlreadyThere") : Self.nameCount(album.artist, album.tracks.count)

        return row(cover: ids.first, glyph: Glyph.record, title: album.title, line: line, ticked: ticked) {
            if ticked { book.tracks.subtract(ids) } else { book.tracks.formUnion(ids) }
        }
        .opacity(Self.dims(held: album.alreadyHeld, ticked: ticked))
    }

    private func songRow(_ song: RPMUpload.LibraryItem, held: Bool) -> some View {
        let id = Self.id(of: song)
        let ticked = book.tracks.contains(id)
        return row(cover: id, glyph: Glyph.song, title: song.facts.title ?? "", line: song.facts.artist ?? "",
                   ticked: ticked) {
            if ticked { book.tracks.remove(id) } else { book.tracks.insert(id) }
        }
        .opacity(Self.dims(held: held, ticked: ticked))
    }

    /// An album, song or playlist the collection holds is dimmed while it is not picked.
    private static func dims(held: Bool, ticked: Bool) -> Double {
        held && !ticked ? 0.55 : 1
    }

    @ViewBuilder
    private func playlistRows(_ list: PickerList) -> some View {
        switch book.playlistsRead {
        case .reading:
            EmptyView()
        case .failed:
            Self.line(Loc.get("Upload_PlaylistsUnreadable"))
        case .read where list.playlists.isEmpty:
            Self.line(Loc.get("Upload_NoPlaylists"))
        case .read:
            ForEach(list.playlists, id: \.sourceId) { playlist in
                let ticked = book.lists.contains(playlist.sourceId)
                let count = playlist.items.count
                row(cover: nil, glyph: Glyph.playlists, title: playlist.name,
                    line: count == 1 ? Loc.get("Rpm_Profile_TracksOne") : Loc.get("Rpm_Queue_Count", count.formatted()),
                    ticked: ticked) {
                    if ticked { book.lists.remove(playlist.sourceId) } else { book.lists.insert(playlist.sourceId) }
                }
                .opacity(Self.dims(held: list.heldPlaylists.contains(playlist.sourceId), ticked: ticked))
            }
        }
    }

    /// Under the albums and the songs: why some songs are not listed, or that the library has none.
    @ViewBuilder
    private func songsFooter(_ list: PickerList, empty: Bool) -> some View {
        if let cannot = list.cannotLine {
            HStack(alignment: .top, spacing: 12) {
                Text(Glyph.about)
                    .font(RPMFont.icon(15))
                    .foregroundStyle(RPMInk.white(0.53))
                    .padding(.top, 1)
                Text(cannot)
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0.70))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RPMInk.white(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 10)
        } else if empty {
            Self.line(Loc.get("Upload_LibraryNoSongs"))
        }
    }

    private func row(cover trackId: String?, glyph: String, title: String, line: String, ticked: Bool,
                     toggle: @escaping () -> Void) -> some View {
        Button {
            toggle()
            Haptics.pick()
        } label: {
            HStack(spacing: 12) {
                PickerCover(trackId: trackId, glyph: glyph)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(RPMFont.display(15))
                        .foregroundStyle(.white)
                    Text(line)
                        .font(RPMFont.display(12))
                        .foregroundStyle(RPMInk.white(0.53))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

                PickTick(on: ticked)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }

    // ── the footer ──

    private func footer(_ list: PickerList) -> some View {
        let said = list.footer(tracks: book.tracks, playlists: book.lists)

        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(said.tracks)
                    .font(RPMFont.displayBold(15))
                    .foregroundStyle(.white)
                Text(said.albums)
                    .font(RPMFont.display(12))
                    .foregroundStyle(RPMInk.white(0.53))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                send(list.queued(tracks: book.tracks, playlists: book.lists), playlists: list.queuedPlaylists(book.lists))
            } label: {
                Label { Text(Loc.get("Upload_Upload")) } icon: { Text(Glyph.cloudUpload).font(RPMFont.icon(12)) }
            }
            .buttonStyle(RPMGlassButton(.primary, stretches: false, inset: 22))
            // Dimmed with no tick. The tracks are put together only when it is pressed: a large pick
            // is thousands of them, and the footer is drawn again on every tick.
            .disabled((book.tracks.isEmpty && book.lists.isEmpty) || sending)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background {
            ZStack(alignment: .top) {
                Rectangle().fill(.ultraThinMaterial)
                Color(red: 14 / 255, green: 19 / 255, blue: 28 / 255).opacity(0.86)
                Rectangle().fill(RPMInk.white(0.12)).frame(height: 1)
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private func send(_ tracks: [QueuedTrack], playlists: [QueuedPlaylist]) {
        sending = true
        Task {
            await upload(tracks, playlists)
            sending = false
        }
    }

    // ── shared pieces ──

    private static func id(of song: RPMUpload.LibraryItem) -> String {
        QueuedTrack.id(for: .library(persistentID: song.persistentID))
    }

    /// "Kate Bush, 10 tracks".
    private static func nameCount(_ name: String, _ count: Int) -> String {
        count == 1 ? Loc.get("Upload_NameCountOne", name) : Loc.get("Upload_NameCount", name, count.formatted())
    }

    private static func line(_ text: String) -> some View {
        Text(text)
            .font(RPMFont.display(14))
            .foregroundStyle(RPMInk.white(0x88 / 255))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            .padding(.top, 40)
    }

    private static func message<Key: View>(_ text: String, @ViewBuilder key: () -> Key) -> some View {
        VStack(spacing: 14) {
            Text(text)
                .font(RPMFont.display(14))
                .foregroundStyle(RPMInk.white(0x88 / 255))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            key()
        }
    }
}

/// What the picker shows and what is ticked. The list is built from the library with the sizes
/// measured so far, away from the main thread, and built again once a second while the sizes are
/// measured, so the footer's size grows to the real one.
@MainActor @Observable final class PickerBook {
    enum PlaylistsRead { case reading, read, failed }

    private(set) var list: PickerList?
    private(set) var playlistsRead = PlaylistsRead.reading
    /// The queued-track ids ticked: songs, and the songs of albums.
    var tracks: Set<String> = []
    /// The source ids of the playlists ticked.
    var lists: Set<String> = []

    @ObservationIgnored private var playlists: [LibraryPlaylist] = []
    /// Counts the builds that started. Only the newest one applies, so a slow build cannot put an older
    /// list over a newer one.
    @ObservationIgnored private var builds = 0

    /// Builds the list for the library's current listing and keeps it up to date while the sizes are
    /// measured. Runs from the view's task, so it ends when the picker closes.
    func follow(_ music: PhoneMusic, held: HeldMusic?, mode: PhonePicker.Mode) async {
        guard music.items != nil else { return }
        do {
            playlists = try await music.libraryPlaylists()
            playlistsRead = .read
        } catch {
            playlists = []
            playlistsRead = .failed
        }
        await build(music, held: held, mode: mode)

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await music.measure() }
            group.addTask { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    await self?.build(music, held: held, mode: mode)
                }
            }
            // The first child to end is the measuring: the other one only ends when cancelled.
            _ = await group.next()
            group.cancelAll()
        }
        guard !Task.isCancelled else { return }
        await build(music, held: held, mode: mode)
    }

    private func build(_ music: PhoneMusic, held: HeldMusic?, mode: PhonePicker.Mode) async {
        guard let items = music.items else { return }
        builds += 1
        let asked = builds
        let sized = await music.sized(items)
        let playlists = playlists
        let built = await Task.detached(priority: .userInitiated) {
            PickerList(items: sized, playlists: playlists, held: held)
        }.value
        guard asked == builds else { return }
        // The first list sets the ticks. Later lists keep what the person ticked.
        if list == nil {
            switch mode {
            case .add: tracks = built.startTicks()
            case .replaceWaiting(let waiting): tracks = waiting
            }
        }
        list = built
    }
}

/// The round tick of a picker row: cyan with a check when picked, a ring when not.
struct PickTick: View {
    let on: Bool

    var body: some View {
        ZStack {
            if on {
                Circle().fill(RPMInk.cyan)
                Text(Glyph.check)
                    .font(RPMFont.icon(12))
                    .foregroundStyle(Color(red: 14 / 255, green: 21 / 255, blue: 32 / 255))
            } else {
                Circle().strokeBorder(RPMInk.white(0.30), lineWidth: 2)
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

/// A picker row's 48 point cover: the artwork of a library song, else a glyph on the empty sleeve.
private struct PickerCover: View {
    let trackId: String?
    let glyph: String

    @State private var cover: UIImage?

    private static let edge: CGFloat = 48

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoverCorner.radius(Self.edge), style: .continuous)

        ZStack {
            shape.fill(Color.black.opacity(0x22 / 255))
            if let cover {
                Sleeve(image: Image(uiImage: cover))
                    .frame(width: Self.edge, height: Self.edge)
                    .clipShape(shape)
            } else {
                Text(glyph)
                    .font(RPMFont.icon(16))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
        .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
        .frame(width: Self.edge, height: Self.edge)
        .accessibilityHidden(true)
        .task(id: trackId) {
            cover = nil
            guard let trackId else { return }
            cover = await UploadCovers.shared.image(for: trackId, edge: Self.edge)
        }
    }
}
