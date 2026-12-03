import SwiftUI
import RPMKit

/// The celebration for a badge the reader's collection has just unlocked. It is the Android app's `BadgeUnlocked`
/// (phone/profile/BadgeUnlocked.kt), and it draws the gold medal of the website's Groove page (rpm-server,
/// site/src/devices.js, the grBadges stop) without 3D: change all three together.
///
/// Over the dimmed screen a gold medal on a ribbon in the badge's colour drops in, spinning, with a record turning in
/// its face. As it lands, hearts, stars and dots burst out round it and a ring of light spreads. Then it sways from
/// side to side, turns all the way round now and then, and points of light twinkle round it (``SupporterSparkles``).
/// Under it come the title, the badge's name on its pill (``BadgePill``), how many more badges came with it, a line,
/// and two keys.
///
/// The medal turns in 3D by turning its layers round their upright axis (`rotation3DEffect`). A darker disc behind the
/// face moves the other way as it turns, so the coin seems to have a thick edge. Past a quarter turn the back shows:
/// plain gold with a star.
///
/// With Reduce Motion on, everything shows at once, at rest.
public struct BadgeUnlocked: View {
    private let fresh: [String]
    private let colour: String
    private let onWear: (String) -> Void
    private let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    /// - Parameters:
    ///   - fresh: the badges the server has just taken, oldest first. The one shown is ``featured(_:)``.
    ///   - colour: the badge colour of the reader's page (`#RRGGBB`, or empty for the first colour).
    ///   - onWear: the key Wear it: shows the badge under the reader's name. The caller closes the card.
    ///   - onClose: the key Nice!.
    public init(fresh: [String], colour: String, onWear: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.fresh = fresh
        self.colour = colour
        self.onWear = onWear
        self.onClose = onClose
    }

    public var body: some View {
        if let id = Self.featured(fresh), let badge = RPMProfileBadges.byId(id) {
            TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { timeline in
                card(t: reduceMotion ? Self.atRest : timeline.date.timeIntervalSince(start), id: id, badge: badge)
            }
            .task {
                guard !reduceMotion else { return }
                try? await Task.sleep(nanoseconds: UInt64(Self.lands * 1_000_000_000))
                Haptics.commit()
            }
        }
    }

    /// The badge to celebrate when several come at once: the largest collection-size badge among them, as it says the
    /// most, or else the first of them in ``RPMProfileBadges/all``'s order. Nil when none is known. The Android app's
    /// `featured`.
    public static func featured(_ fresh: [String]) -> String? {
        if let size = sizeBadges.last(where: { fresh.contains($0) }) { return size }
        return RPMProfileBadges.all.first { fresh.contains($0.id) }?.id
    }

    /// The badges for the size of the collection, smallest first.
    private static let sizeBadges = ["first-spin", "crate-digger", "record-collector", "music-connoisseur",
                                     "living-archive", "museum-curator", "ten-thousand"]

    /// When the medal lands, in seconds from the start: the burst, the haptic tap and the sparkles start then.
    private static let lands = 0.7

    /// A moment when everything has come in and the burst is over: where the card rests with Reduce Motion on.
    private static let atRest = 3.2

    /// One round of the medal's sway; near its end the medal turns all the way round.
    private static let round = 6.5

    /// How many pieces burst out.
    private static let pieces = 18

    private func card(t: Double, id: String, badge: RPMProfileBadges.Badge) -> some View {
        let rgb = RPMProfileBadges.colour(colour)
        let more = fresh.filter { RPMProfileBadges.byId($0) != nil }.count - 1
        let title = Self.part(t, 0.5, 0.85)
        let later = Self.part(t, 1.15, 1.5)
        return ZStack {
            Color.black.opacity(0.9)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 12) {
                ZStack {
                    Canvas { context, size in Self.burst(&context, size: size, t: t, badge: Color(rgb: rgb)) }
                        .frame(width: 380, height: 380)
                        .allowsHitTesting(false)
                    medal(t: t, rgb: rgb)
                        .frame(width: 190, height: 190)
                    // Over the medal, from its middle, as on a supporter's photo.
                    if t > Self.lands {
                        SupporterSparkles(photo: 150)
                            .offset(y: 150 * (SupporterSparkles.fieldHigh / 2 - SupporterSparkles.above))
                            .opacity(Self.part(t, Self.lands, Self.lands + 0.6))
                    }
                }
                .frame(width: 230, height: 230)

                Text(Loc.get("BadgeUnlocked_Title"))
                    .font(RPMFont.displayBold(24))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .opacity(title)
                    .offset(y: (1 - Self.outCubic(title)) * 12)

                BadgePill(badge: badge, colour: colour, size: 20)
                    .scaleEffect(max(Self.outBack(Self.part(t, 0.8, 1.2)), 0.001))
                    .opacity(Self.part(t, 0.8, 0.9))

                if more > 0 {
                    Text(more == 1 ? Loc.get("BadgeUnlocked_MoreOne") : Loc.get("BadgeUnlocked_More", String(more)))
                        .font(RPMFont.display(14))
                        .foregroundStyle(RPMInk.gold)
                        .multilineTextAlignment(.center)
                        .opacity(later)
                }

                Text(Loc.get("BadgeUnlocked_Body"))
                    .font(RPMFont.display(15))
                    .foregroundStyle(RPMInk.white(0xCC / 255))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(later)

                VStack(spacing: 10) {
                    Button(Loc.get("BadgeUnlocked_Wear")) { onWear(id) }
                        .buttonStyle(RPMGlassButton(.primary))
                    Button(Loc.get("BadgeUnlocked_Close"), action: onClose)
                        .buttonStyle(RPMGlassButton(.ghost))
                }
                .frame(maxWidth: 280)
                .padding(.top, 6)
                .opacity(later)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: 360)
        }
        .opacity(Self.part(t, 0, 0.25))
    }

    // ── the medal ──

    /// The medal's turn round its upright axis at `t`, in degrees: two whole turns slowing to a stop as it drops in,
    /// then a slow sway, and once a round a whole turn.
    private static func turnAt(_ t: Double) -> Double {
        if t < lands { return 720 * (1 - outCubic(part(t, 0, lands))) }
        let after = t - lands
        let sway = 24 * sin(after * 0.8) * smooth(part(after, 0, 0.8))
        let inRound = after.truncatingRemainder(dividingBy: round)
        return sway + 360 * inOutCubic(part(inRound, round - 1.5, round - 0.3))
    }

    /// The medal: the ribbon, the coin's edge and the coin's face, each turned the same way.
    private func medal(t: Double, rgb: UInt32) -> some View {
        let turn = Self.turnAt(t)
        let radians = turn * .pi / 180
        let k = Self.part(t, 0, Self.lands)
        let grow = 0.35 + 0.65 * Self.outBack(k)
        let axis: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 1, 0)
        return ZStack {
            Canvas { context, size in Self.drawRibbon(&context, size: size, rgb: rgb) }
                .rotation3DEffect(.degrees(turn), axis: axis, perspective: 0.4)
            Canvas { context, size in Self.drawCoinEdge(&context, size: size) }
                .rotation3DEffect(.degrees(turn), axis: axis, perspective: 0.4)
                .offset(x: -sin(radians) * 5)
            Canvas { context, size in Self.drawCoinFace(&context, size: size, t: t, back: cos(radians) < 0) }
                .rotation3DEffect(.degrees(turn), axis: axis, perspective: 0.4)
        }
        .scaleEffect(max(grow, 0.001))
        .offset(y: (1 - Self.outCubic(k)) * -190 * 0.8 + sin(t * 0.9) * 3 * Self.part(t, Self.lands, Self.lands + 1))
        .opacity(Self.part(t, 0, 0.15))
        .accessibilityHidden(true)
    }

    /// Where the coin is in the medal's box: its middle and its radius. The ribbon hangs from under it.
    private static func coin(_ size: CGSize) -> (centre: CGPoint, r: CGFloat) {
        (CGPoint(x: size.width / 2, y: size.height * 0.4), min(size.width, size.height) * 0.36)
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    /// Two tails of ribbon hanging from behind the coin, spreading apart, each cut in a V at its foot.
    private static func drawRibbon(_ context: inout GraphicsContext, size: CGSize, rgb: UInt32) {
        let (c, r) = coin(size)
        let colour = Color(rgb: rgb)
        let light = BadgePill.blend(rgb, toward: 1, by: 0.35)
        let dark = BadgePill.blend(rgb, toward: 0, by: 0.3)
        for side in [-1.0, 1.0] {
            let half = r * 0.2
            let topX = c.x + side * r * 0.24
            let topY = c.y + r * 0.5
            let footX = c.x + side * r * 0.62
            let footY = size.height * 0.97
            var tail = Path()
            tail.move(to: CGPoint(x: topX - half, y: topY))
            tail.addLine(to: CGPoint(x: topX + half, y: topY))
            tail.addLine(to: CGPoint(x: footX + half, y: footY))
            tail.addLine(to: CGPoint(x: footX, y: footY - r * 0.16))
            tail.addLine(to: CGPoint(x: footX - half, y: footY))
            tail.closeSubpath()
            context.fill(tail, with: .linearGradient(Gradient(colors: [dark, light, colour, dark]),
                                                     startPoint: CGPoint(x: footX - half * 1.4, y: footY),
                                                     endPoint: CGPoint(x: footX + half * 1.4, y: footY)))
        }
    }

    /// The coin's edge: a darker gold disc behind the face, seen beside it while the coin is turned.
    private static func drawCoinEdge(_ context: inout GraphicsContext, size: CGSize) {
        let (c, r) = coin(size)
        context.fill(circle(c, r), with: .linearGradient(Gradient(colors: [Color(rgb: 0xB07A16), Color(rgb: 0x7A4E0C)]),
                                                         startPoint: CGPoint(x: c.x, y: c.y - r),
                                                         endPoint: CGPoint(x: c.x, y: c.y + r)))
    }

    /// The coin's face: polished gold lit from the top left, a raised rim, and a record set in it, turning, with the
    /// app's label. A band of light sweeps across it now and then. The back is plain gold with a star.
    private static func drawCoinFace(_ context: inout GraphicsContext, size: CGSize, t: Double, back: Bool) {
        let (c, r) = coin(size)
        context.fill(circle(c, r), with: .radialGradient(
            Gradient(stops: [.init(color: Color(rgb: 0xFFF1B0), location: 0), .init(color: Color(rgb: 0xF5C542), location: 0.45),
                             .init(color: Color(rgb: 0xD99A1E), location: 0.8), .init(color: Color(rgb: 0x9A6410), location: 1)]),
            center: CGPoint(x: c.x - 0.3 * r, y: c.y - 0.35 * r), startRadius: 0, endRadius: r * 1.5))
        context.stroke(circle(c, r * 0.96),
                       with: .linearGradient(Gradient(colors: [Color(rgb: 0xFFE9A0), Color(rgb: 0xB07A16)]),
                                             startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)),
                       lineWidth: r * 0.08)
        context.stroke(circle(c, r * 0.84), with: .color(Color(rgb: 0xA0680F).opacity(0.4)), lineWidth: r * 0.02)
        if back {
            context.fill(star(c, r * 0.42), with: .linearGradient(Gradient(colors: [Color(rgb: 0xFFE29A), Color(rgb: 0xC08A1A)]),
                                                                  startPoint: CGPoint(x: c.x - r * 0.4, y: c.y - r * 0.4),
                                                                  endPoint: CGPoint(x: c.x + r * 0.4, y: c.y + r * 0.4)))
        } else {
            // The record, turning at 33 1/3 a minute.
            let rec = r * 0.6
            context.fill(circle(c, rec), with: .color(Color(rgb: 0x121316)))
            for i in 0..<9 {
                context.stroke(circle(c, rec * (0.42 + Double(i) * 0.065)),
                               with: .color(.white.opacity(0.05 + 0.03 * Double(i % 2))), lineWidth: 1)
            }
            context.fill(circle(c, rec * 0.36), with: .radialGradient(Gradient(colors: [Color(rgb: 0xEFAF12), Color(rgb: 0xD2310E)]),
                                                                      center: c, startRadius: 0, endRadius: rec * 0.36))
            var label = context
            label.translateBy(x: c.x, y: c.y)
            label.rotate(by: .degrees(t * 200))
            label.fill(Path(CGRect(x: -rec * 0.2, y: -rec * 0.03, width: rec * 0.16, height: rec * 0.06)),
                       with: .color(.white.opacity(0.85)))
            context.fill(circle(c, rec * 0.04), with: .color(Color(rgb: 0x121316)))
        }
        // The light sweeping across, every few seconds once the medal has landed.
        let sweep = part((t - lands).truncatingRemainder(dividingBy: 3.4), 0.2, 0.9)
        if t > lands, sweep > 0, sweep < 1 {
            var shine = context
            shine.clip(to: circle(c, r))
            shine.blendMode = .plusLighter
            shine.translateBy(x: c.x, y: c.y)
            shine.rotate(by: .degrees(25))
            let x = (sweep * 3.2 - 1.6) * r
            shine.fill(Path(CGRect(x: x - r * 0.25, y: -r * 2, width: r * 0.5, height: r * 4)),
                       with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.45), .clear]),
                                             startPoint: CGPoint(x: x - r * 0.25, y: 0), endPoint: CGPoint(x: x + r * 0.25, y: 0)))
        }
    }

    // ── the burst ──

    /// What bursts out as the medal lands: a ring of light spreading and fading, and hearts, stars and dots flying out
    /// on every side, falling a little, each popping in and out. In red, gold, blue and the badge's colour.
    private static func burst(_ context: inout GraphicsContext, size: CGSize, t: Double, badge: Color) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2 - 18)
        let ring = part(t, lands, lands + 0.9)
        if ring > 0, ring < 1 {
            context.stroke(circle(c, 40 + outCubic(ring) * 130), with: .color(RPMInk.gold.opacity(0.55 * (1 - ring))),
                           lineWidth: 4 * (1 - ring))
        }
        let colours = [Color(rgb: 0xFF2E57), RPMInk.gold, Color(rgb: 0x2D8CFF), badge]
        for i in 0..<pieces {
            let a = part(t, lands + Double(i) * 0.012, lands + 1.5 + Double(i) * 0.03)
            guard a > 0, a < 1 else { continue }
            let angle = Double(i) * 2 * .pi / Double(pieces) + noise(i, 1) * 0.4
            let reach = (60 + outCubic(a) * 110) * (0.75 + 0.35 * noise(i, 2))
            let at = CGPoint(x: c.x + cos(angle) * reach, y: c.y + sin(angle) * reach * 0.85 + a * a * 40)
            let grow = popInOut(a) * (7 + 5 * noise(i, 3))
            let colour = colours[i % colours.count]
            var piece = context
            piece.translateBy(x: at.x, y: at.y)
            piece.rotate(by: .degrees(noise(i, 4) * 60 - 30 + a * 90 * (i % 2 == 0 ? 1 : -1)))
            switch i % 3 {
            case 0: piece.fill(heart(.zero, grow), with: .color(colour))
            case 1: piece.fill(star(.zero, grow), with: .color(colour))
            default: piece.fill(circle(.zero, grow * 0.45), with: .color(colour))
            }
        }
    }

    /// A five-pointed star round `c`, `r` to its points.
    private static func star(_ c: CGPoint, _ r: CGFloat) -> Path {
        var path = Path()
        for k in 0..<10 {
            let reach = k % 2 == 0 ? r : r * 0.45
            let a = -Double.pi / 2 + Double(k) * .pi / 5
            let p = CGPoint(x: c.x + cos(a) * reach, y: c.y + sin(a) * reach)
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    /// A heart round `c`, about 2 `r` across.
    private static func heart(_ c: CGPoint, _ r: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y + r * 0.9))
        path.addCurve(to: CGPoint(x: c.x, y: c.y - r * 0.4),
                      control1: CGPoint(x: c.x - r * 1.3, y: c.y + r * 0.1), control2: CGPoint(x: c.x - r * 0.9, y: c.y - r * 1.0))
        path.addCurve(to: CGPoint(x: c.x, y: c.y + r * 0.9),
                      control1: CGPoint(x: c.x + r * 0.9, y: c.y - r * 1.0), control2: CGPoint(x: c.x + r * 1.3, y: c.y + r * 0.1))
        path.closeSubpath()
        return path
    }

    // ── easing ──

    private static func part(_ t: Double, _ a: Double, _ b: Double) -> Double { min(max((t - a) / (b - a), 0), 1) }
    private static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
    private static func outCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    private static func inOutCubic(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    private static func outBack(_ x: Double) -> Double {
        let c = 1.3, m = x - 1
        return 1 + (c + 1) * m * m * m + c * m * m
    }

    /// Pops in over the first fifth of `a` and shrinks away over its last third.
    private static func popInOut(_ a: Double) -> Double { outBack(part(a, 0, 0.2)) * (1 - smooth(part(a, 0.66, 1))) }

    /// The same number from 0 to 1 for the same `i` and `k` on every frame.
    private static func noise(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 127.1 + Double(k) * 311.7) * 43758.547
        return x - floor(x)
    }
}
