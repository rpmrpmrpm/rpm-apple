import SwiftUI
import UniformTypeIdentifiers
import RPMKit
import RPMUpload

/// Add music, from the collection's + key and its empty wall: the music library of the phone, which
/// opens the picker, and other audio files, which open the system's file picker. Below them, a line
/// about rpm on a computer, and the rpm cloud storage.
///
/// The picker is a page of this sheet, so its back key returns here.
public struct AddMusicSheet: View {
    private let music: PhoneMusic
    private let quota: CloudQuota?
    private let held: HeldAlbums?
    private let uploadPicked: @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void
    private let uploadFiles: @MainActor ([QueuedTrack]) async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var picking = false
    @State private var detent: PresentationDetent = .medium
    @State private var importing = false
    @State private var readingFiles = false
    /// Why the last file pick uploaded nothing.
    @State private var filesProblem: String?

    /// - Parameters:
    ///   - held: the albums of the own collection, for the picker; nil while the collection is not read.
    ///   - uploadPicked: Upload in the picker, with the tracks and playlists picked. The sheet closes after.
    ///   - uploadFiles: the tracks of the files picked. The sheet closes after.
    public init(music: PhoneMusic, quota: CloudQuota?, held: HeldAlbums?,
                uploadPicked: @escaping @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void,
                uploadFiles: @escaping @MainActor ([QueuedTrack]) async -> Void) {
        self.music = music
        self.quota = quota
        self.held = held
        self.uploadPicked = uploadPicked
        self.uploadFiles = uploadFiles
    }

    public var body: some View {
        ZStack {
            if picking {
                PhonePicker(music: music, held: held, mode: .add, leave: { picking = false },
                            upload: { tracks, playlists in
                                await uploadPicked(tracks, playlists)
                                dismiss()
                            })
                .transition(.move(edge: .trailing))
            } else {
                menu
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeOut(duration: 0.25), value: picking)
        .presentationDetents([.medium, .large], selection: $detent)
        .uploadSheetFace()
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes,
                      allowsMultipleSelection: true) { picked($0) }
    }

    // ── the menu ──

    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                tiles

                computer
                    .padding(.top, 14)
                    .padding(.horizontal, 4)

                if let quota {
                    storage(quota)
                        .padding(.top, 22)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) { header }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 40, height: 40)

            Text(Loc.get("Upload_AddMusic"))
                .font(RPMFont.displayBold(17))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)

            Button { dismiss() } label: {
                Text(Glyph.close)
                    .font(RPMFont.icon(14))
                    .foregroundStyle(.white)
            }
            .buttonStyle(RPMGlassKey())
            .accessibilityLabel(Loc.get("About_Close"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var tiles: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return VStack(spacing: 0) {
            tile(Glyph.library, Loc.get("Upload_LibraryTile"), libraryLine, busy: false, action: openLibrary)

            Rectangle().fill(RPMInk.white(0.10)).frame(height: 1)

            tile(Glyph.folder, Loc.get("Upload_FilesTile"), filesProblem ?? Loc.get("Upload_FilesTileLine"),
                 busy: readingFiles) { importing = true }
        }
        .background(RPMInk.white(0.08), in: shape)
        .overlay { shape.strokeBorder(RPMInk.white(0.13), lineWidth: 1) }
    }

    /// "1,284 tracks can be uploaded", or what keeps the library from being read.
    private var libraryLine: String {
        if music.access == .granted, music.items == nil, music.unreadable {
            return Loc.get("Upload_LibraryUnreadable")
        }
        return SetupText.libraryLines(count: music.count, bytes: music.bytes, access: music.access).first
            ?? Loc.get("Upload_LibraryTileLine")
    }

    private func tile(_ glyph: String, _ title: String, _ line: String, busy: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(glyph)
                    .font(RPMFont.icon(22))
                    .foregroundStyle(RPMInk.cyan)
                    .frame(width: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(RPMFont.displayBold(16))
                        .foregroundStyle(.white)
                    Text(line)
                        .font(RPMFont.display(12.5))
                        .foregroundStyle(RPMInk.white(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if busy {
                    ProgressView().tint(.white)
                } else {
                    Text(Glyph.into)
                        .font(RPMFont.icon(13))
                        .foregroundStyle(RPMInk.white(0.53))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    /// The line about rpm on a computer, with the link to the download page.
    private var computer: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(Glyph.desktop)
                .font(RPMFont.icon(15))
                .foregroundStyle(RPMInk.white(0.53))
                .frame(width: 20)
                .padding(.top, 2)

            Text(computerText)
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0.70))
                .tint(RPMInk.cyan)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var computerText: AttributedString {
        var text = AttributedString(Loc.get("Upload_ComputerLine") + " ")
        var link = AttributedString(Loc.get("Upload_GetForComputer"))
        link.link = Self.downloadPage
        link.font = RPMFont.displayBold(13)
        link.foregroundColor = RPMInk.cyan
        text.append(link)
        return text
    }

    /// The download page of the rpm website.
    private static let downloadPage = URL(string: "https://rpmrpmrpm.com/download")

    private func storage(_ quota: CloudQuota) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            UploadSheet.kicker(Loc.get("CloudChip_Title"))
            if let full = CloudUsage.full(quota) {
                UploadSheet.bar(full, color: full > 0.9 ? RPMInk.red : RPMInk.cyan, glows: false)
            }
            Text(CloudUsage.said(quota))
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0.70))
        }
    }

    // ── the two sources ──

    /// Opens the picker, after asking for access when iOS still may. After a refusal the key opens the
    /// app's page in Settings, and the tile is pressed again on return.
    private func openLibrary() {
        guard music.access == .granted else {
            Task {
                await music.allowAccess()
                if music.access == .granted { showPicker() }
            }
            return
        }
        showPicker()
    }

    private func showPicker() {
        detent = .large
        picking = true
    }

    /// The files and folders picked are uploaded at once. Files picked before, on the welcome step, are
    /// not part of this pick.
    private func picked(_ result: Result<[URL], any Error>) {
        let urls: [URL]
        switch result {
        case .success(let picked): urls = picked
        case .failure:
            filesProblem = Loc.get("Upload_FilesUnreadable")
            return
        }
        guard !urls.isEmpty else { return }
        readingFiles = true
        Task {
            music.forgetFiles()
            await music.pickFiles(urls)
            readingFiles = false
            guard !music.filesUnreadable else {
                filesProblem = Loc.get("Upload_FilesUnreadable")
                return
            }
            let tracks = music.files?.tracks ?? []
            music.forgetFiles()
            guard !tracks.isEmpty else {
                filesProblem = Loc.get("Upload_FilesNone")
                return
            }
            filesProblem = nil
            await uploadFiles(tracks)
            dismiss()
        }
    }

    /// Audio files and folders, with the extensions rpm can read that the system does not call audio.
    private static let fileTypes: [UTType] = {
        var types: [UTType] = [.audio, .folder]
        for ext in FilePick.audioExtensions.sorted() {
            guard let type = UTType(filenameExtension: String(ext.dropFirst())), !types.contains(type) else { continue }
            types.append(type)
        }
        return types
    }()
}
