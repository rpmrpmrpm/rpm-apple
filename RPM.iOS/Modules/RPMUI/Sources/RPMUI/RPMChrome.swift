import SwiftUI
import RPMAudio
import RPMArt
import RPMUpload

/// The foot of the app: what is playing, and where to go.
///
/// Two floating Liquid Glass shapes over the page: the mini player as a capsule, and the tabs as
/// a capsule under it. There is no solid bar behind them. The page scrolls underneath and shows
/// through the glass. Before iOS 26 the same two shapes use the app's frost (`RPMFrost`).
///
/// An upload from the phone takes the mini player's place while nothing plays (``UploadStrip``).
/// While music plays it is a round key above the mini player's right end (``UploadRing``).
public struct RPMChrome: View {
    private let player: Player
    private let art: CoverArt?
    private let onOpen: () -> Void
    /// The upload of the signed-in account, nil while no account is signed in.
    private let upload: UploadCentre?
    private let onUpload: () -> Void
    /// New songs on the phone to offer for upload, or nil while there are none.
    private let newMusic: NewMusicOffer?

    @Binding private var showing: RPMTab

    /// Called for a tap on the tab that is already shown. See ``RPMTabBar``.
    private let onAgain: (RPMTab) -> Void

    /// - Parameters:
    ///   - upload: the upload, or nil while no account is signed in. There is no default: a chrome
    ///     built without it would hide a running upload.
    ///   - onUpload: opens the upload sheet.
    ///   - newMusic: the card that offers new songs on the phone, or nil while there are none. There is
    ///     no default, for the same reason.
    public init(player: Player, art: CoverArt?, showing: Binding<RPMTab>,
                upload: UploadCentre?,
                newMusic: NewMusicOffer?,
                onAgain: @escaping (RPMTab) -> Void,
                onOpen: @escaping () -> Void,
                onUpload: @escaping () -> Void) {
        self.player = player
        self.art = art
        self._showing = showing
        self.upload = upload
        self.newMusic = newMusic
        self.onAgain = onAgain
        self.onOpen = onOpen
        self.onUpload = onUpload
    }

    /// Whether the pages are on their side. The tabs are then in the rail at the leading edge
    /// (``RPMTabRail``), and this draws only the mini player. See ``SideLayout``.
    @Environment(\.sideLayout) private var sideways

    public var body: some View {
        let playing = MiniPlayer.hasSomethingToSay(player)

        return VStack(spacing: 8) {
            if playing {
                MiniPlayer(player: player, art: art, onOpen: onOpen)
                    .rpmGlass(Capsule())
                    .coachTarget(.miniPlayer)
                    // The upload's key stands above the right end. It is drawn over the page and
                    // takes no height, so the pages keep the room the chrome gives them.
                    .overlay(alignment: .topTrailing) {
                        if let upload {
                            UploadRing(centre: upload, open: onUpload)
                                .offset(y: -(UploadRing.edge + UploadRing.gap))
                        }
                    }
                    // On its side it floats along the foot of the pages, beside the rail, no wider
                    // than ``SideLayout/miniMost``.
                    .frame(maxWidth: sideways ? SideLayout.miniMost : .infinity)
            } else if let upload {
                UploadStrip(centre: upload, widest: sideways ? SideLayout.miniMost : .infinity, open: onUpload)
            }

            if !sideways {
                RPMTabBar(showing: $showing, onAgain: onAgain)
            }
        }
        // The new-music card stands 8 points above the strip or the mini player, and above the
        // upload's ring while it shows. It is drawn over the page and takes no height, as the ring.
        // The alignment guide is on the ZStack, not on the card: SwiftUI ignores a guide that is set
        // inside an `if`, and the card then covers the chrome.
        .overlay(alignment: .top) {
            ZStack {
                if let newMusic {
                    NewMusicCardView(offer: newMusic, ring: playing ? upload : nil)
                        .frame(maxWidth: sideways ? SideLayout.miniMost : .infinity)
                }
            }
            .alignmentGuide(.top) { $0[.bottom] + 8 }
        }
        .frame(maxWidth: .infinity)
        .padding(.leading, sideways ? SideLayout.room + Self.edge : Self.edge)
        .padding(.trailing, Self.edge)
        // The shapes stand `gapBelow` above the bottom edge of the screen. This is inside the
        // home indicator's inset, not above all of it, as the system tab bar does.
        .padding(.bottom, Self.foot)
        // The height of the foot, for the pages that a `safeAreaInset` cannot reach. It is
        // measured after the padding above, because a page has to clear the box that the chrome
        // really occupies.
        .background {
            GeometryReader { box in
                Color.clear.preference(key: ChromeHeight.self, value: box.size.height)
            }
        }
    }

    /// How far the shapes stand in from the sides of the screen, and how far the capsule stands up
    /// from the bottom on a phone with rounded corners. The figure is the same both ways, so the
    /// capsule's ends run parallel to the screen's corners, as the system's floating bars do.
    private static let edge: CGFloat = 16

    /// The distance from the bottom of the tab capsule to the bottom of the screen. It is 8 points
    /// on a phone with a home button, whose screen has square corners.
    @MainActor static var gapBelow: CGFloat {
        RPMSafeArea.bottom > 0 ? edge : 8
    }

    /// Where the foot of the chrome's shapes is, measured up from the foot of the safe area. It is
    /// below zero on a phone with a home indicator: the shapes reach into its inset. The rail of
    /// tabs on a phone on its side ends here too, level with the mini player's foot.
    @MainActor static var foot: CGFloat { gapBelow - RPMSafeArea.bottom }
}
