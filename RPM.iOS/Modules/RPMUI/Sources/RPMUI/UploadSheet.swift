import SwiftUI
import RPMKit
import RPMUpload

/// The upload from this phone, in full: how far it is and the time left, Pause and Stop, the mobile
/// data switch, and the tracks (now, could not be uploaded, done). A full store shows what to do
/// about it, and a finished upload shows its counts and its problems by reason.
///
/// It opens from the upload strip and the ring key, and from the welcome's strip.
public struct UploadSheet: View {
    private let centre: UploadCentre
    private let quota: CloudQuota?
    private let getStorage: () -> Void
    private let choose: (() -> Void)?
    private let showCollection: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var askingStop = false
    /// The last snapshot that had tracks. A pick can end while the sheet is open: the strip ends a
    /// pick that finished without problems after a few seconds. The sheet then goes on showing the
    /// finished pick until it is closed.
    @State private var held: UploadSnapshot?

    /// - Parameters:
    ///   - quota: the account's storage, for the full store while the upload has no quota of its own.
    ///     See ``SheetText/storeQuota(_:account:)``.
    ///   - getStorage: opens the supporter sheet. The sheet closes first.
    ///   - choose: opens the picker, to choose what to upload when the store is full. Nil hides the key.
    ///   - showCollection: shows the collection. The sheet closes first.
    public init(centre: UploadCentre, quota: CloudQuota?, getStorage: @escaping () -> Void,
                choose: (() -> Void)?, showCollection: @escaping () -> Void) {
        self.centre = centre
        self.quota = quota
        self.getStorage = getStorage
        self.choose = choose
        self.showCollection = showCollection
    }

    private var s: UploadSnapshot {
        centre.snapshot.total > 0 ? centre.snapshot : (held ?? centre.snapshot)
    }

    public var body: some View {
        ScrollView {
            Group {
                switch s.phase {
                case .storageFull: storageFull
                case .finished: finished
                default: running
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if s.phase == .finished { finishedKeys }
        }
        // A pick that ended before it finished (Stop with nothing left) has nothing to show.
        .onChange(of: centre.snapshot, initial: true) { _, now in
            if now.total > 0 {
                held = now
            } else if held?.phase != .finished {
                dismiss()
            }
        }
        .confirmationDialog(Loc.get("Upload_StopAsk"), isPresented: $askingStop, titleVisibility: .visible) {
            Button(Loc.get("Upload_Stop"), role: .destructive) {
                let engine = centre.engine
                Task { await engine.stop() }
            }
            Button(Loc.get("Common_Cancel"), role: .cancel) {}
        } message: {
            Text(Loc.get("Upload_StopAskLine"))
        }
        .uploadSheetFace()
    }

    // ── the header ──

    private var header: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 40, height: 40)

            Text(Loc.get("CloudChip_Title"))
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

    // ── while it runs ──

    private var running: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(SheetText.progress(s))
                .font(RPMFont.displayBold(22))
                .foregroundStyle(.white)

            Text(SheetText.sizes(s, secondsLeft: centre.secondsLeft))
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0.70))
                .padding(.top, 4)

            if let status = SheetText.status(s) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                    Text(status)
                        .font(RPMFont.display(13))
                        .foregroundStyle(.white)
                }
                .padding(.top, 8)
            }

            Self.bar(centre.face?.fraction ?? 0, color: RPMInk.cyan, glows: true)
                .padding(.top, 12)

            HStack(spacing: 10) {
                if s.phase == .paused(.person) {
                    key(Glyph.play, Loc.get("CloudChip_Resume")) {
                        Task { await centre.resume() }
                    }
                } else {
                    key(Glyph.pause, Loc.get("CloudChip_Pause")) {
                        let engine = centre.engine
                        Task { await engine.pause() }
                    }
                }
                key(Glyph.stop, Loc.get("Upload_Stop")) { askingStop = true }
            }
            .padding(.top, 14)

            mobileData
                .padding(.top, 14)

            if let current = s.current {
                Self.kicker(Loc.get("Upload_Now"))
                    .padding(.top, 18)
                UploadTrackRow(trackId: current.trackId, title: current.title, artist: current.artist,
                               note: Loc.get(current.stage == .preparing ? "Web_ImportStagePreparing"
                                                                         : "CloudChip_StageUploading"),
                               noteInk: RPMInk.white(0.72), fraction: current.fraction)
            }

            if !s.failed.isEmpty {
                Self.kicker(Loc.get("Upload_CouldNot", s.failed.count.formatted()))
                    .padding(.top, 14)
                LazyVStack(spacing: 0) {
                    ForEach(Array(s.failed.enumerated()), id: \.offset) { index, failure in
                        UploadTrackRow(trackId: failure.trackId, title: failure.title, artist: nil,
                                       note: Loc.get(failure.reason), noteInk: RPMInk.red, fraction: nil)
                            .overlay(alignment: .top) { if index > 0 { Self.rule } }
                    }
                }
            }

            let waiting = centre.waiting.without(s.current?.trackId)
            if waiting.count > 0 {
                Self.kicker(Loc.get("Upload_WaitingHeading", waiting.count.formatted()))
                    .padding(.top, 14)
                LazyVStack(spacing: 0) {
                    ForEach(Array(waiting.rows.enumerated()), id: \.element.trackId) { index, row in
                        UploadTrackRow(trackId: row.trackId, title: row.title, artist: row.artist,
                                       note: SizeText.of(row.bytes), noteInk: RPMInk.white(0.53), fraction: nil)
                            .overlay(alignment: .top) { if index > 0 { Self.rule } }
                    }
                }
            }

            if !centre.done.isEmpty {
                Self.kicker(Loc.get("Upload_DoneCount", centre.done.count.formatted()))
                    .padding(.top, 14)
                LazyVStack(spacing: 0) {
                    ForEach(Array(centre.done.enumerated()), id: \.element.trackId) { index, done in
                        UploadTrackRow(trackId: done.trackId, title: done.title, artist: done.artist,
                                       note: Loc.get(done.known ? "Web_ImportAlreadyThere" : "Upload_Uploaded"),
                                       noteInk: RPMInk.white(0.53), fraction: nil)
                            .overlay(alignment: .top) { if index > 0 { Self.rule } }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var mobileData: some View {
        let engine = centre.engine
        return Toggle(isOn: Binding(get: { s.overMobileData },
                                    set: { on in Task { await engine.setOverMobileData(on) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Loc.get("Upload_MobileData"))
                    .font(RPMFont.displayBold(15))
                    .foregroundStyle(.white)
                if !s.overMobileData {
                    Text(Loc.get("Upload_MobileDataOff"))
                        .font(RPMFont.display(12))
                        .foregroundStyle(RPMInk.white(0.53))
                }
            }
        }
        .rpmControlTint()
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 10)
        .background(RPMInk.white(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // ── a full store ──

    private var storageFull: some View {
        let quota = SheetText.storeQuota(s, account: quota)
        let waiting = max(0, s.total - s.uploaded - s.known - s.failed.count)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(Glyph.warning)
                    .font(RPMFont.icon(18))
                    .foregroundStyle(RPMInk.red)
                    .padding(.top, 1)
                Text(Loc.get("Cloud_StorageFull"))
                    .font(RPMFont.display(15))
                    .foregroundStyle(.white)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(RPMInk.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(RPMInk.red.opacity(0.45), lineWidth: 1)
            }

            Text(SheetText.progress(s))
                .font(RPMFont.displayBold(22))
                .foregroundStyle(.white)
                .padding(.top, 18)

            Text(waiting == 1 ? Loc.get("Upload_WaitingCountOne") : Loc.get("Upload_WaitingCount", waiting.formatted()))
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0.70))
                .padding(.top, 4)

            Self.kicker(Loc.get("CloudChip_Title"))
                .padding(.top, 16)
            Self.bar(1, color: RPMInk.red, glows: false)
                .padding(.top, 8)
            if let quota {
                Text(Loc.get("Cloud_UsageFull", SizeText.of(quota.usedBytes), SizeText.of(quota.quotaBytes)))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0.70))
                    .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(Loc.get("Supporter_PerkStorageRange"))
                    .font(RPMFont.displayBold(16))
                    .foregroundStyle(.white)
                Text(Loc.get("Upload_SupporterStorage"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0.70))
                    .lineSpacing(2)
                    .padding(.top, 4)
                Button {
                    dismiss()
                    getStorage()
                } label: {
                    Label { Text(Loc.get("Upload_GetMoreStorage")) } icon: {
                        Text(Glyph.heart).font(RPMFont.icon(12))
                    }
                }
                .buttonStyle(RPMGlassButton(.primary))
                .padding(.top, 14)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rpmGlassCard(radius: 18)
            .padding(.top, 20)

            if let choose {
                Button(Loc.get("Upload_ChooseWhat")) {
                    dismiss()
                    choose()
                }
                .buttonStyle(RPMGlassButton(.ghost))
                .padding(.top, 12)
            }

            Button { askingStop = true } label: {
                Label { Text(Loc.get("Upload_Stop")) } icon: { Text(Glyph.stop).font(RPMFont.icon(12)) }
            }
            .buttonStyle(RPMGlassButton(.ghost))
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // ── when it is through ──

    private var finished: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().strokeBorder(RPMInk.cyan, lineWidth: 2.5)
                    Text(Glyph.check)
                        .font(RPMFont.icon(20))
                        .foregroundStyle(RPMInk.cyan)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(SheetText.progress(s))
                        .font(RPMFont.displayBold(22))
                        .foregroundStyle(.white)
                    if s.known > 0 {
                        Text(s.known == 1 ? Loc.get("Upload_KnownCountOne") : Loc.get("Upload_KnownCount", s.known.formatted()))
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.white(0.70))
                    }
                }
            }

            if !s.failed.isEmpty {
                Self.kicker(Loc.get("Upload_CouldNot", s.failed.count.formatted()))
                    .padding(.top, 22)

                ForEach(SheetText.groups(s.failed), id: \.title) { group in
                    failGroup(group)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failGroup(_ group: SheetText.FailGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(group.title)
                    .font(RPMFont.displayBold(15))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if group.tryAgain {
                    key(Glyph.again, Loc.get("Rpm_Library_Retry")) {
                        let engine = centre.engine
                        Task { await engine.tryAgain() }
                    }
                }
            }

            if let line = group.line {
                Text(line)
                    .font(RPMFont.display(12.5))
                    .foregroundStyle(RPMInk.white(0.55))
                    .lineSpacing(2)
                    .padding(.top, 4)
            }

            ForEach(Array(group.titles.enumerated()), id: \.offset) { _, title in
                Text(title)
                    .font(RPMFont.display(14))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.top, 8)
            }

            if let more = group.more {
                Text(more)
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0.53))
                    .padding(.top, 4)
            }
        }
        .padding(.top, 16)
    }

    private var finishedKeys: some View {
        VStack(spacing: 10) {
            Button(Loc.get("CloudChip_StageDone")) {
                Task { await centre.endPick() }
                dismiss()
            }
            .buttonStyle(RPMGlassButton(.primary))

            Button(Loc.get("Upload_ShowInCollection")) {
                dismiss()
                showCollection()
            }
            .buttonStyle(RPMGlassButton(.ghost))
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
    }

    // ── parts ──

    /// A small heading in capitals, such as "RPM CLOUD" over the storage bar.
    static func kicker(_ text: String) -> some View {
        Text(text)
            .textCase(.uppercase)
            .font(RPMFont.displayBold(11))
            .foregroundStyle(RPMInk.white(0.53))
    }

    private func key(_ glyph: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { Text(glyph).font(RPMFont.icon(12)) }
        }
        .buttonStyle(RPMGlassButton(.ghost, stretches: false, inset: 18))
    }

    /// A bar `height` points high: `fraction` of it in `color`, on a faint track.
    static func bar(_ fraction: Double, color: Color, glows: Bool, height: CGFloat = 4) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(RPMInk.white(0.14))
                Capsule()
                    .fill(color)
                    .frame(width: box.size.width * min(1, max(0, fraction)))
                    .shadow(color: color.opacity(glows ? 0.55 : 0), radius: 3)
            }
        }
        .frame(height: height)
    }

    /// The line between two rows.
    static var rule: some View {
        Rectangle().fill(RPMInk.white(0.08)).frame(height: 1)
    }
}

/// One track in the upload sheet: its cover, title and artist, what happened to it, and, for the
/// track in progress, its own bar.
struct UploadTrackRow: View {
    let trackId: String
    let title: String?
    let artist: String?
    let note: String
    let noteInk: Color
    /// From 0 to 1 for the track in progress, nil for the others.
    let fraction: Double?

    @State private var cover: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            sleeve

            VStack(alignment: .leading, spacing: 1) {
                Text(title ?? "")
                    .font(RPMFont.display(14))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let artist, !artist.isEmpty {
                    Text(artist)
                        .font(RPMFont.display(11.5))
                        .foregroundStyle(RPMInk.white(0.53))
                        .lineLimit(1)
                }
                if let fraction {
                    UploadSheet.bar(fraction, color: RPMInk.cyan, glows: true, height: 3)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(note)
                .font(RPMFont.display(12))
                .foregroundStyle(noteInk)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .task(id: trackId) { cover = await UploadCovers.shared.image(for: trackId, edge: 40) }
    }

    private var sleeve: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            shape.fill(Color.black.opacity(0x22 / 255))
            if let cover {
                Sleeve(image: Image(uiImage: cover))
                    .clipShape(shape)
            } else {
                Text(Glyph.record)
                    .font(RPMFont.icon(16))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
        .frame(width: 40, height: 40)
        .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
    }
}

extension View {
    /// The face of the upload sheets (the upload sheet, Add music and the picker): the drag indicator
    /// and the frost over the sheets' dark blue.
    public func uploadSheetFace() -> some View {
        presentationDragIndicator(.visible)
            .presentationBackground {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Color(red: 18 / 255, green: 24 / 255, blue: 34 / 255).opacity(0.78)
                }
            }
    }
}
