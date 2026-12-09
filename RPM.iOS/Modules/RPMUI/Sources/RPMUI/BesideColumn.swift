import SwiftUI

/// The header of a record's page, a list's page or a station group's page on a phone on its side
/// (``SideLayout``), where the page is too short for the picture over its words and keys.
///
/// The page is two columns. The left one (``column(_:)`` of the page's width) holds the picture,
/// which starts at the top beside the back key and level with it, the words centred under it, the
/// keys one above the other at the end of the column, and what follows them (the text about the
/// record) under them all, as wide as the column. The songs or the stations scroll on the right.
/// The Android phone has the same layout and the same figures.
enum Beside {
    /// The share of the page's width that the left column takes.
    static let share: CGFloat = 0.49

    /// The picture's smallest edge. Never so small that it stops being the picture.
    static let least: CGFloat = 88

    /// How far the picture stands in from the column's margin: past the back key (40 points) and
    /// a gap.
    static let sleeveStart: CGFloat = 56

    /// The room the keys take at the end of the column, the gap before them included: a key beside
    /// Play is 56 points wide.
    static let keysRoom: CGFloat = 56 + 22

    /// The column's margin at its end, next to the songs.
    static let end: CGFloat = 8

    /// The space between the keys, one above the other, as between them in a row.
    static let keysApart: CGFloat = 12

    /// The width of the left column of a page `wide` points wide.
    static func column(_ wide: CGFloat) -> CGFloat { (wide * share).rounded() }

    /// The picture's edge in a left column `left` points wide: the width that the back key and the
    /// keys leave it.
    static func sleeve(_ left: CGFloat) -> CGFloat {
        max(left - RPMLayout.margin - sleeveStart - end - keysRoom, least).rounded()
    }
}

/// The size of a page on its side, for ``SideBand``: its width, its height inside the safe area
/// (from the top of the safe area down to the room kept for the mini player), and the room under
/// that down to the foot of the screen.
struct BesideRoom: Equatable {
    var width: CGFloat = 0
    var high: CGFloat = 0
    var below: CGFloat = 0
}

extension View {
    /// Measures this page for ``BesideRoom``. The page must keep the safe area: the room under it
    /// is read from the safe area's inset at its foot.
    func measuresBeside(into room: Binding<BesideRoom>) -> some View {
        onGeometryChange(for: BesideRoom.self, of: { proxy in
            BesideRoom(width: proxy.size.width, high: proxy.size.height,
                       below: proxy.safeAreaInsets.bottom)
        }) { room.wrappedValue = $0 }
    }
}

/// Where a header stands on a phone on its side (``BesideColumn``), in points from the top of the
/// screen, which the page's scroll starts at.
struct SideBand: Equatable {
    /// Where the picture starts: level with the top of the back key.
    var sleeveTop: CGFloat

    /// The height from ``sleeveTop`` to the foot of the screen, which the keys stand in the middle
    /// of.
    var band: CGFloat

    /// The height from ``sleeveTop`` to the top of the mini player, which the keys stay above.
    var clear: CGFloat

    /// The band of a page measured as `room`. The back key is 40 points, centred in its row under
    /// the top of the safe area.
    @MainActor static func of(_ room: BesideRoom) -> SideBand {
        let top = RPMSafeArea.top
        let sleeveTop = top + (RPMLayout.backRow - 40) / 2
        return SideBand(sleeveTop: sleeveTop,
                        band: top + room.high + room.below - sleeveTop,
                        clear: top + room.high - sleeveTop)
    }
}

/// The left column of a page on its side: the picture with its words (`sleeve`, a column `edge`
/// wide), the keys (`keys`) one above the other at the end of the column, and what follows them
/// (`under`) under them all. See ``Beside``.
struct BesideColumn<Sleeve: View, Keys: View, Under: View>: View {
    let side: SideBand
    let edge: CGFloat
    @ViewBuilder let sleeve: () -> Sleeve
    @ViewBuilder let keys: () -> Keys
    @ViewBuilder let under: () -> Under

    var body: some View {
        VStack(spacing: 0) {
            SleeveBesideKeys(band: side.band, clear: side.clear) {
                VStack(spacing: 10) { sleeve() }
                    .frame(width: edge)
                VStack(spacing: Beside.keysApart) { keys() }
            }
            .padding(.leading, Beside.sleeveStart)

            under()
        }
        .frame(maxWidth: .infinity)
        .padding(.leading, RPMLayout.margin)
        .padding(.trailing, Beside.end)
        .padding(.top, side.sleeveTop)
        // The space under the text sets what follows apart from the header, as on the upright page.
        .padding(.bottom, 30)
    }
}

/// The picture with its words, the first view, and the keys, the second, at the end of the row.
///
/// The keys stand in the middle of `band`, the height down to the foot of the screen, so they do
/// not move when the mini player comes or goes. They rise only to stay above `clear`, the top of
/// the mini player, and never go above the top of the picture or under the foot of its words.
struct SleeveBesideKeys: Layout {
    let band: CGFloat
    let clear: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let sleeve = subviews[0].sizeThatFits(.unspecified)
        let keys = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: proposal.width ?? sleeve.width + keys.width,
                      height: max(sleeve.height, keys.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        guard subviews.count == 2 else { return }
        let sleeve = subviews[0].sizeThatFits(.unspecified)
        let keys = subviews[1].sizeThatFits(.unspecified)
        let high = max(sleeve.height, keys.height)
        let middle = min(band / 2 - keys.height / 2, clear - keys.height)
        let at = min(max(middle, 0), high - keys.height)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY),
                          proposal: ProposedViewSize(sleeve))
        subviews[1].place(at: CGPoint(x: bounds.maxX - keys.width, y: bounds.minY + at),
                          proposal: ProposedViewSize(keys))
    }
}
