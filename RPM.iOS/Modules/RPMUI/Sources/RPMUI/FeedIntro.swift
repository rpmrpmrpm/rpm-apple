import SwiftUI
import UIKit
import RPMKit
import RPMDesign

/// What the Feed tab shows the first time it opens, in its place: five pages to swipe or tap through, on the app's own
/// background (``FeedIntroPage``). It is the Android app's `FeedIntro`.
///
/// 1. **The groove**: what the social side of rpm is, with the three screens the tour shows fanned out, and the key
///    that starts the tour.
/// 2. to 4. **The feed, reviews and the profile page**: one each, with a picture of that screen in a phone's frame.
/// 5. **Join in**: the key that opens the profile setup, and Maybe later.
///
/// Skip, at the top right of every page but the last, goes to the last page, so the way to set up a profile is never
/// skipped past without being seen. Either key on the last page ends the introduction for good (``FirstRun``); the
/// Hints card in Settings puts it back.
///
/// The dots and the setup page's ring are cyan, as the welcome's steps are, so the two first-run walks look alike.
public struct FeedIntro: View {
    private let canSetUp: Bool
    private let onSetUp: () -> Void
    private let onDone: () -> Void

    /// - Parameters:
    ///   - canSetUp: whether the reader has a page to set up: false while signed out, and the last page's key then
    ///     ends the introduction only.
    ///   - onSetUp: ends the introduction and opens the profile setup.
    ///   - onDone: ends the introduction: Maybe later.
    public init(canSetUp: Bool, onSetUp: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.canSetUp = canSetUp
        self.onSetUp = onSetUp
        self.onDone = onDone
    }

    @State private var page: FeedIntroPage = .welcome

    public var body: some View {
        VStack(spacing: 0) {
            // Skip, at the top right, on every page but the last.
            HStack {
                Spacer()
                if !page.isLast {
                    Button { go(to: FeedIntroPage.skipped) } label: {
                        Text(Loc.get("FeedIntro_Skip"))
                            .font(RPMFont.text(15))
                            .foregroundStyle(RPMInk.white(0xCC / 255))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 12)

            // Swiped by hand, or turned by the keys below.
            TabView(selection: $page) {
                ForEach(FeedIntroPage.allCases, id: \.self) { shown in
                    IntroPageView(page: shown)
                        .tag(shown)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(maxHeight: .infinity)

            foot
        }
        .background { VinylGround() }
    }

    private func go(to next: FeedIntroPage) {
        Haptics.pick()
        withAnimation(.easeInOut(duration: 0.3)) { page = next }
    }

    // ── the foot ──

    /// The dots, lit up to the page showing, and the key that goes on. The last page has the setup key across the
    /// width, and Maybe later under it.
    @ViewBuilder
    private var foot: some View {
        if page.isLast {
            VStack(alignment: .leading, spacing: 14) {
                dots

                VStack(spacing: 4) {
                    Button(action: canSetUp ? onSetUp : onDone) {
                        HStack(spacing: 8) {
                            Text(Glyph.pencil).font(RPMFont.icon(12))
                            Text(Loc.get("FeedIntro_SetupGo"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .buttonStyle(RPMGlassButton(.primary, stretches: true, inset: 22))

                    Button(action: onDone) {
                        Text(Loc.get("FeedIntro_Later"))
                            .font(RPMFont.text(14))
                            .foregroundStyle(RPMInk.white(0xB3 / 255))
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 6)
        } else {
            HStack(spacing: 10) {
                dots
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    if let next = page.next { go(to: next) }
                } label: {
                    HStack(spacing: 8) {
                        Text(Loc.get(page.nextKey))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(Glyph.into).font(RPMFont.icon(11))
                    }
                }
                .buttonStyle(RPMGlassButton(.primary, stretches: false, inset: 22))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private var dots: some View {
        HStack(spacing: 9) {
            ForEach(FeedIntroPage.allCases, id: \.self) { dot in
                Circle()
                    .fill(dot.rawValue <= page.rawValue ? RPMInk.cyan : RPMInk.white(0x38 / 255))
                    .frame(width: 9, height: 9)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One page: its picture filling what the words leave, then the title and the words under it.
private struct IntroPageView: View {
    let page: FeedIntroPage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                switch page {
                case .welcome:
                    IntroFan()
                case .setup:
                    IntroSetupPicture()
                case .feed, .reviews, .profile:
                    if let shot = page.shot {
                        IntroShot(named: shot)
                            .aspectRatio(IntroShot.shape, contentMode: .fit)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 4)
            .padding(.bottom, 20)

            Text(Loc.get(page.titleKey))
                .font(RPMFont.displayBold(28))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)

            Text(Loc.get(page.bodyKey))
                .font(RPMFont.display(15))
                .lineSpacing(3)
                .foregroundStyle(RPMInk.white(0xC4 / 255))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
    }
}

/// A picture of one of the app's screens in a phone's rounded frame. It is cut to the frame from the top, and fades
/// out towards the foot, so the words under it are not crowded by a hard edge. The caller gives it its size.
private struct IntroShot: View {
    let named: String

    /// How wide a framed picture is for its height: the top of a phone's screen, a little taller than square.
    static let shape: CGFloat = 0.62

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: 26, style: .continuous)

        // The picture is an overlay on the black, so the black alone sets the size. A filled picture reports its
        // scaled size, and would make the frame as big as itself.
        Color.black
            .overlay(alignment: .top) {
                if let image = IntroPictures.image(named) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(frame)
            .overlay { frame.strokeBorder(RPMInk.white(0x40 / 255), lineWidth: 1) }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.62),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }
}

/// The greeting's picture: the three screens the tour shows, fanned out like records pulled from a shelf.
private struct IntroFan: View {
    /// One picture of the fan, and how far it is turned, in degrees.
    private struct Leaf {
        let named: String
        let turn: Double
    }

    /// The pictures from the back to the front.
    private static let leaves = [
        Leaf(named: "feed-intro-reviews", turn: -9),
        Leaf(named: "feed-intro-profile", turn: 9),
        Leaf(named: "feed-intro-feed", turn: 0),
    ]

    var body: some View {
        GeometryReader { proxy in
            let high = proxy.size.height * 0.86
            let wide = min(high * IntroShot.shape, proxy.size.width * 0.46)
            let tall = wide / IntroShot.shape
            let spread = proxy.size.width * 0.25

            ZStack {
                ForEach(Self.leaves, id: \.named) { leaf in
                    IntroShot(named: leaf.named)
                        .frame(width: wide, height: tall)
                        .rotationEffect(.degrees(leaf.turn))
                        .offset(x: spread * CGFloat(leaf.turn) / 9, y: leaf.turn == 0 ? 0 : tall * 0.06)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// The last page's picture: a round photo still to be chosen, with a pencil on its edge.
private struct IntroSetupPicture: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(RPMInk.white(0x1C / 255))
                .overlay { Circle().strokeBorder(RPMInk.cyan, lineWidth: 3) }
                .overlay {
                    Text(Glyph.profile)
                        .font(RPMFont.icon(58))
                        .foregroundStyle(RPMInk.white(0xDD / 255))
                }
                .frame(width: 148, height: 148)
                .frame(width: 168, height: 168)

            Circle()
                .fill(RPMInk.cyan)
                .overlay {
                    Text(Glyph.pencil)
                        .font(RPMFont.icon(17))
                        .foregroundStyle(.black)
                }
                .frame(width: 44, height: 44)
                .padding(.trailing, 8)
                .padding(.bottom, 8)
        }
        .accessibilityHidden(true)
    }
}

/// The pictures of the app's screens the introduction shows (`Resources/feed-intro-*.jpg`), decoded once each and kept
/// while the app runs. They are small, about 60 KB of JPEG each.
@MainActor
private enum IntroPictures {
    private static var held: [String: UIImage] = [:]

    static func image(_ named: String) -> UIImage? {
        if let image = held[named] { return image }
        guard let data = Vinyl.bytes(named), let image = UIImage(data: data) else { return nil }
        held[named] = image
        return image
    }
}
