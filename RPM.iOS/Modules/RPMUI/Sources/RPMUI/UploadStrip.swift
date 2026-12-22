import SwiftUI
import MediaPlayer
import RPMKit
import RPMUpload

/// The upload from this phone on the chrome, while nothing plays: the mini player's capsule with the
/// upload's sleeve, two lines and one key, and its progress as the mini player's band. ``StripFace``
/// decides every part. A tap opens the upload sheet.
///
/// While music plays the mini player keeps its place, and ``UploadRing`` stands above it instead.
public struct UploadStrip: View {
    private let centre: UploadCentre
    private let widest: CGFloat
    private let open: () -> Void

    /// - Parameter widest: the strip's greatest width, as the mini player's on the chrome.
    public init(centre: UploadCentre, widest: CGFloat, open: @escaping () -> Void) {
        self.centre = centre
        self.widest = widest
        self.open = open
    }

    public var body: some View {
        if let face = centre.face {
            VStack(spacing: MiniPlayer.barGap) {
                row(face)
                    .padding(.leading, MiniPlayer.sleeveInset)
                    .padding(.trailing, 9)

                GeometryReader { box in
                    if let ink = UploadInk.of(face.band) {
                        StripBand(width: box.size.width * face.fraction, color: ink.color, lit: ink.lit,
                                  glows: ink.glows)
                    }
                }
                .frame(height: MiniPlayer.bar)
                .padding(.horizontal, MiniPlayer.barInset)
            }
            .padding(.top, MiniPlayer.aboveRow)
            .frame(height: MiniPlayer.strip)
            .contentShape(Capsule())
            .onTapGesture(perform: open)
            .rpmGlass(Capsule())
            .frame(maxWidth: widest)
            .task(id: face) { await UploadStrip.leaveWhenDone(centre) }
        }
    }

    /// A pick that finished without problems ends by itself after ``StripFace/leaveAfter``. The wait
    /// is cancelled when the face changes, and the state is read again after it, so a new pick that
    /// started during the wait is not ended.
    static func leaveWhenDone(_ centre: UploadCentre) async {
        guard StripFace.leavesBySelf(centre.snapshot) else { return }
        try? await Task.sleep(for: StripFace.leaveAfter)
        guard !Task.isCancelled, StripFace.leavesBySelf(centre.snapshot) else { return }
        await centre.endPick()
    }

    private func row(_ face: StripFace) -> some View {
        HStack(spacing: 10) {
            UploadSleeve(sleeve: face.sleeve, edge: MiniPlayer.rowHeight)

            VStack(alignment: .leading, spacing: 1) {
                OnceTicker(face.line1, font: RPMFont.display(14), ink: .white)
                OnceTicker(face.line2, font: RPMFont.display(11), ink: RPMInk.white(0x88 / 255))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            key(face.key)
        }
        .frame(height: MiniPlayer.rowHeight)
    }

    private func key(_ key: StripFace.Key) -> some View {
        let centre = centre
        let (glyph, label): (String, String) = switch key {
        case .pause: (Glyph.pause, Loc.get("CloudChip_Pause"))
        case .play: (Glyph.play, Loc.get("CloudChip_Resume"))
        case .open: (Glyph.into, Loc.get("CloudChip_Title"))
        case .dismiss: (Glyph.close, Loc.get("About_Close"))
        }
        return Button {
            switch key {
            case .pause: Task { await centre.engine.pause() }
            case .play: Task { await centre.resume() }
            case .open: open()
            case .dismiss: Task { await centre.endPick() }
            }
        } label: {
            Text(glyph)
                .font(RPMFont.icon(15))
                .foregroundStyle(RPMInk.white(0xB8 / 255))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The upload while music plays: a round glass key above the mini player's right end, with the
/// strip's progress as a ring around the upload glyph. A tap opens the upload sheet.
public struct UploadRing: View {
    private let centre: UploadCentre
    private let open: () -> Void

    /// The key's diameter, and the gap between it and the mini player under it.
    public static let edge: CGFloat = 48
    public static let gap: CGFloat = 8

    public init(centre: UploadCentre, open: @escaping () -> Void) {
        self.centre = centre
        self.open = open
    }

    public var body: some View {
        if let face = centre.face {
            Button(action: open) {
                ZStack {
                    Circle()
                        .stroke(RPMInk.white(0x24 / 255), lineWidth: Self.line)

                    if let ink = UploadInk.of(face.band) {
                        Circle()
                            .trim(from: 0, to: face.fraction)
                            .stroke(ink.color.opacity(ink.lit), style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: ink.color.opacity(ink.glows ? StripBand.spill : 0), radius: 3)
                    }

                    Text(face.band == .red ? Glyph.warning : Glyph.upload)
                        .font(RPMFont.icon(16))
                        .foregroundStyle(face.band == .red ? RPMInk.red : RPMInk.white(0xD0 / 255))
                }
                .padding(5)
            }
            .buttonStyle(RPMGlassKey(edge: Self.edge))
            .accessibilityLabel(face.line1)
            .task(id: face) { await UploadStrip.leaveWhenDone(centre) }
        }
    }

    private static let line: CGFloat = 2.5
}

/// The colour of the upload's band and ring.
struct UploadInk {
    let color: Color
    let lit: Double
    let glows: Bool

    static func of(_ band: StripFace.Band) -> UploadInk? {
        switch band {
        case .none: nil
        case .cyan, .full: UploadInk(color: RPMInk.cyan, lit: StripBand.lit, glows: true)
        case .paused: UploadInk(color: .white, lit: 0.40, glows: false)
        case .waitingWifi: UploadInk(color: RPMInk.cyan, lit: 0.45, glows: false)
        case .red: UploadInk(color: RPMInk.red, lit: StripBand.lit, glows: true)
        }
    }
}

/// The strip's sleeve: the cover of the track in progress, or the glyph of the state, in the mini
/// player's sleeve style.
struct UploadSleeve: View {
    let sleeve: StripFace.Sleeve
    let edge: CGFloat

    @State private var cover: UIImage?
    /// When the cover on the sleeve was put there, for ``StripFace/coverHold``.
    @State private var shownAt: ContinuousClock.Instant?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)

        ZStack {
            shape.fill(Color.black.opacity(0x22 / 255))
                .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }

            switch sleeve {
            case .cover:
                if let cover {
                    Sleeve(image: Image(uiImage: cover))
                        .frame(width: edge, height: edge)
                        .clipShape(shape)
                } else {
                    glyph(Glyph.record, RPMInk.white(0x3A / 255))
                }
            case .upload: glyph(Glyph.upload, RPMInk.white(0xB8 / 255))
            case .pause: glyph(Glyph.pause, RPMInk.white(0xB8 / 255))
            case .wifi: glyph(Glyph.wifi, RPMInk.white(0xB8 / 255))
            case .warning: glyph(Glyph.warning, RPMInk.red)
            case .check: glyph(Glyph.check, RPMInk.cyan)
            }
        }
        .frame(width: edge, height: edge)
        .task(id: sleeve) {
            guard case .cover(let trackId) = sleeve else {
                cover = nil
                shownAt = nil
                return
            }
            // The cover on the sleeve stays until the next one is read. A sleeve that changes again
            // before then cancels this task, so only the newest cover is shown.
            try? await Task.sleep(for: StripFace.coverWait(shownAt: shownAt, now: .now))
            guard !Task.isCancelled else { return }
            let image = await UploadCovers.shared.image(for: trackId, edge: edge)
            guard !Task.isCancelled else { return }
            cover = image
            shownAt = .now
        }
    }

    private func glyph(_ glyph: String, _ ink: Color) -> some View {
        Text(glyph)
            .font(RPMFont.icon(16))
            .foregroundStyle(ink)
    }
}

/// The covers of queued tracks: a library song's artwork, read once and kept for the most recent
/// tracks. A picked file has none here: its picture is inside the file, and reading it for a row
/// would read the file.
actor UploadCovers {
    static let shared = UploadCovers()

    private var kept: [String: UIImage] = [:]
    private var order: [String] = []
    private static let most = 200

    func image(for trackId: String, edge: CGFloat) -> UIImage? {
        if let image = kept[trackId] { return image }
        guard let persistentID = QueuedTrack.libraryPersistentID(of: trackId) else { return nil }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: persistentID),
                                                          forProperty: MPMediaItemPropertyPersistentID))
        let pixels = CGSize(width: edge * 3, height: edge * 3)
        guard let image = query.items?.first?.artwork?.image(at: pixels) else { return nil }
        keep(image, as: trackId)
        return image
    }

    /// The artwork of an album of the music library, by its persistent id, for the new-music card.
    func albumImage(for albumID: UInt64, edge: CGFloat) -> UIImage? {
        let key = "album:\(albumID)"
        if let image = kept[key] { return image }
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: albumID),
                                                          forProperty: MPMediaItemPropertyAlbumPersistentID))
        let pixels = CGSize(width: edge * 3, height: edge * 3)
        guard let image = query.items?.lazy.compactMap({ $0.artwork?.image(at: pixels) }).first else { return nil }
        keep(image, as: key)
        return image
    }

    private func keep(_ image: UIImage, as key: String) {
        kept[key] = image
        order.append(key)
        if order.count > Self.most { kept[order.removeFirst()] = nil }
    }
}
