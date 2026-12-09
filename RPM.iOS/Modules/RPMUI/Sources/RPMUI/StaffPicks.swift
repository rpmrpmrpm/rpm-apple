import SwiftUI
import UIKit
import RPMKit
import RPMRadio
import RPMDesign

/// Suggested by staff, on the radio home: one of the groups of stations the admin marked as a
/// suggestion (``StationGroup``). The radio home shows a different group on each launch of the app
/// (``RadioHomePicks/staffGroup(_:launch:)``); the group's page lists the others. The group is a
/// glass card with the group's banner picture (``GroupBanner``), and a row of the group's stations
/// that lies over the foot of the card. The stations are drawn as on the other shelves of the
/// radio home (``StationShelfRow``). The Android apps' `StaffPicks`.
struct StaffPicks: View {
    let group: StationGroup

    /// The group's stations as they are shown, not empty.
    let stations: [RadioStation]

    let onTune: (RadioStation) -> Void

    /// Opens the group's page (``StationGroupPage``): a tap on its card.
    let onOpenGroup: (StationGroup) -> Void

    /// The card's height as it is drawn, for how far the row reaches up over it.
    @State private var cardHeight: CGFloat = 0

    /// How much of the card's height the row of stations covers, from the card's foot.
    private static let rowOver: CGFloat = 0.26

    /// The widest the card is drawn. Upright it is the screen's width less the margins; on a phone
    /// on its side a card the screen's width would be taller than the screen.
    private static let cardMost: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.get("Radio_HomeStaffPicks"))
                .font(RPMFont.display(19))
                .padding(.horizontal, RPMLayout.margin)

            VStack(alignment: .leading, spacing: 0) {
                GroupBanner(group: group) { onOpenGroup(group) }
                    .aspectRatio(CGFloat(GroupBanner.shape), contentMode: .fit)
                    .frame(maxWidth: Self.cardMost)
                    .padding(.horizontal, RPMLayout.margin)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { cardHeight = $0 }

                // After the card, so it lies on top of it. Its logos get an opaque ground for that
                // reason.
                StationShelfRow(stations: stations, onTune: onTune, opaque: true)
                    .padding(.top, -cardHeight * Self.rowOver)
            }
        }
    }
}

/// A station group's banner card, made like the chrome's glass: the glass until the picture is
/// there, then the banner picture filling the card from its centre, with a thin light edge. The
/// corner is that of a cover of the shelves' size (``HomeRowView/art``), so the card and the logos
/// on it are equally round. A soft light along the inside of the edge makes the glass rim
/// (``GlassRim``).
///
/// The glass is drawn only until the picture has loaded: the picture then covers it completely,
/// and a frost costs a blur on every frame while the page scrolls.
struct GroupBanner: View {
    let group: StationGroup
    let onOpen: () -> Void

    /// The card's width to its height: the shape of the pictures sites give for a link (1200 by 630).
    static let shape: Double = 1.9

    @State private var picture: UIImage?

    private var corner: CGFloat { CoverCorner.radius(HomeRowView.art) }

    var body: some View {
        Button(action: onOpen) { face }
            .buttonStyle(.plain)
            .accessibilityLabel(group.name)
            .task(id: group.banner) {
                picture = group.banner.flatMap { PictureCache.shared.held($0) }
                guard picture == nil, let address = group.banner else { return }
                let found = await PictureCache.shared.image(address)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { picture = found }
            }
    }

    @ViewBuilder
    private var face: some View {
        let card = RoundedRectangle(cornerRadius: corner, style: .continuous)

        if let picture {
            Color.clear
                .overlay {
                    Image(uiImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
                .clipShape(card)
                .overlay { GlassRim(corner: corner).clipShape(card) }
                .overlay { card.strokeBorder(RPMInk.glassEdge, lineWidth: 1) }
                .compositingGroup()
                .contentShape(card)
        } else {
            Color.clear
                .rpmGlassCard(radius: corner)
                .contentShape(card)
        }
    }
}

/// A soft light along the inside of the edge of a rounded card with `corner` corners, drawn over
/// what the card shows. It is at full strength near the edge and fades out smoothly ``reach``
/// inside it. It is drawn in the overlay blend mode, so it lightens the picture under it in the
/// picture's own colours, as light along the edge of a pane of glass does. White on a dark picture
/// would turn it grey instead.
private struct GlassRim: View {
    let corner: CGFloat

    @Environment(\.displayScale) private var displayScale

    /// How far the light reaches in from the card's edge.
    private static let reach: CGFloat = 8

    /// The light at the edge itself, as the opacity of white in the overlay blend mode. On a dark
    /// picture the edge is then two thirds brighter than the picture.
    private static let strength: Double = 0.66

    var body: some View {
        Canvas { context, size in
            let scale = max(1, displayScale)
            let pixel = 1 / scale
            // One line a pixel wide for each pixel of the rim, from the edge inwards, each one
            // fainter than the last.
            let lines = max(1, Int((Self.reach * scale).rounded(.up)))
            for line in 0..<lines {
                // Full strength over the first tenth of the rim, then a smooth step down to nothing.
                let step = min(1, max(0, (Double(line) / Double(lines) - 0.1) / 0.9))
                let fade = 1 - step * step * (3 - 2 * step)
                let inset = (CGFloat(line) + 0.5) * pixel
                let box = CGRect(x: inset, y: inset,
                                 width: max(0, size.width - 2 * inset),
                                 height: max(0, size.height - 2 * inset))
                let path = Path(roundedRect: box, cornerRadius: max(0, corner - inset), style: .continuous)
                context.stroke(path, with: .color(.white.opacity(Self.strength * fade)), lineWidth: pixel)
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
    }
}
