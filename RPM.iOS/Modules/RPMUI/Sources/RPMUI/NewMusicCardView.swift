import SwiftUI
import RPMKit
import RPMUpload

/// New songs on the phone that rpm offers to upload, and what the card's keys do.
public struct NewMusicOffer {
    let music: PhoneMusic
    /// The new songs. The card is shown while there are some.
    let items: [RPMUpload.LibraryItem]
    let upload: @MainActor () async -> Void
    let notNow: () -> Void
    /// "Upload new music without asking".
    let withoutAsking: Binding<Bool>

    public init(music: PhoneMusic, items: [RPMUpload.LibraryItem], upload: @escaping @MainActor () async -> Void,
                notNow: @escaping () -> Void, withoutAsking: Binding<Bool>) {
        self.music = music
        self.items = items
        self.upload = upload
        self.notNow = notNow
        self.withoutAsking = withoutAsking
    }
}

/// The card that offers new music on the phone, above the strip or the playing bar on whichever page
/// is open: up to three covers, how many tracks of which albums and their size, Upload, Not now, and
/// the switch to upload new music without asking.
///
/// It shows once the songs are measured, because its line says their size. It says whether it shows
/// through ``NewMusicShown``, so the root can dim the pages under it.
struct NewMusicCardView: View {
    let offer: NewMusicOffer
    /// The upload whose ring stands above the mini player, or nil while no mini player shows. The card
    /// then stands above the ring, while the ring shows.
    let ring: UploadCentre?

    @State private var text: NewMusicCard.Text?
    @State private var sending = false

    var body: some View {
        VStack(spacing: 0) {
            // Something to appear, so the task below runs before the card has its words.
            Color.clear.frame(width: 0, height: 0)

            if let text {
                card(text)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let ring {
                RingRoom(centre: ring)
            }
        }
        .animation(.easeOut(duration: 0.25), value: text != nil)
        .preference(key: NewMusicShown.self, value: text != nil)
        .task(id: offer.items.map(\.persistentID)) {
            let bytes = await offer.music.size(of: offer.items)
            guard !Task.isCancelled else { return }
            text = NewMusicCard.text(offer.items, bytes: bytes)
        }
    }

    private func card(_ text: NewMusicCard.Text) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                FannedCovers(albums: text.covers)

                VStack(alignment: .leading, spacing: 2) {
                    Text(text.title)
                        .font(RPMFont.displayBold(16))
                        .foregroundStyle(.white)
                    Text(text.line)
                        .font(RPMFont.display(12.5))
                        .foregroundStyle(RPMInk.white(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button {
                    sending = true
                    Task { await offer.upload() }
                } label: {
                    Label { Text(Loc.get("Upload_Upload")) } icon: { Text(Glyph.cloudUpload).font(RPMFont.icon(12)) }
                }
                .buttonStyle(RPMGlassButton(.primary))
                .disabled(sending)

                Button(Loc.get("Rip_OfferLater"), action: offer.notNow)
                    .buttonStyle(RPMGlassButton(.ghost))
            }
            .padding(.top, 14)

            Toggle(isOn: offer.withoutAsking) {
                Text(Loc.get("Upload_NewWithoutAsking"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0.75))
            }
            .rpmControlTint()
            .onChange(of: offer.withoutAsking.wrappedValue) { _, _ in Haptics.pick() }
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(RPMInk.white(0.10)).frame(height: 1) }
            .padding(.top, 12)
        }
        .padding(16)
        .background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color(red: 18 / 255, green: 24 / 255, blue: 34 / 255).opacity(0.72))
            }
        }
        .overlay { shape.strokeBorder(RPMInk.white(0.14), lineWidth: 1) }
        .shadow(color: .black.opacity(0.4), radius: 15, y: 10)
        .accessibilityElement(children: .contain)
    }
}

/// Whether the new-music card shows. The root dims the pages under it while it does.
public struct NewMusicShown: PreferenceKey {
    public static let defaultValue = false
    public static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The room of ``UploadRing`` above the mini player while the ring shows, and nothing otherwise. A view
/// of its own, because it reads the upload's snapshot, which changes many times a second.
private struct RingRoom: View {
    let centre: UploadCentre

    var body: some View {
        Color.clear.frame(height: StripFace.of(centre.snapshot) == nil ? 0 : UploadRing.edge + UploadRing.gap)
    }
}

/// Up to three album covers of 44 points, each 14 points to the right of the one before.
private struct FannedCovers: View {
    let albums: [UInt64]

    private static let edge: CGFloat = 44
    private static let step: CGFloat = 14

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(albums.enumerated()), id: \.element) { index, album in
                AlbumCover(album: album, edge: Self.edge)
                    .offset(x: CGFloat(index) * Self.step)
            }
        }
        .frame(width: Self.edge + Self.step * CGFloat(max(0, albums.count - 1)), height: Self.edge,
               alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// The artwork of an album of the music library, else the empty sleeve.
private struct AlbumCover: View {
    let album: UInt64
    let edge: CGFloat

    @State private var cover: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)

        ZStack {
            shape.fill(Color(red: 0.1, green: 0.12, blue: 0.16))
            if let cover {
                Sleeve(image: Image(uiImage: cover))
                    .frame(width: edge, height: edge)
                    .clipShape(shape)
            } else {
                Text(Glyph.record)
                    .font(RPMFont.icon(16))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
        }
        .overlay { shape.strokeBorder(Color.black.opacity(0.35), lineWidth: 1) }
        .frame(width: edge, height: edge)
        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
        .task(id: album) { cover = await UploadCovers.shared.albumImage(for: album, edge: edge) }
    }
}

/// The upload's switches under rpm cloud in Settings: mobile data, and new music without asking.
public struct SettingsUpload {
    let centre: UploadCentre
    let withoutAsking: Binding<Bool>

    public init(centre: UploadCentre, withoutAsking: Binding<Bool>) {
        self.centre = centre
        self.withoutAsking = withoutAsking
    }
}

/// "Upload on mobile data", the engine's own switch. A view of its own, because it reads the upload's
/// snapshot, which changes many times a second while a track is sent.
struct MobileDataSwitch: View {
    let centre: UploadCentre

    var body: some View {
        let engine = centre.engine
        Toggle(isOn: Binding(get: { centre.snapshot.overMobileData },
                             set: { on in
                                 Haptics.pick()
                                 Task { await engine.setOverMobileData(on) }
                             })) {
            Text(Loc.get("Upload_MobileData"))
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0xB3 / 255))
        }
        .rpmControlTint()
    }
}
