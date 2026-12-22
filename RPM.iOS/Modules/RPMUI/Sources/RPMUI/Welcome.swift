import StoreKit
import SwiftUI
import RPMSharedUI
import RPMDesign
import RPMKit
import RPMLibrary
import RPMStages
import RPMUpload

/// The welcome on the very first launch, after signing in: the desktop's setup wizard (`WizardPage`),
/// made for the phone.
///
/// The phone has nothing to set up that the desktop's wizard sets up (a folder, an import, an
/// account to make). So it keeps the desktop's greeting and its look and layout steps, and ends with
/// a song from the person's own collection, played in the player while its hints show the player
/// round. The Android app shows the same welcome, without the language step and the look step's
/// sliders and colours.
///
/// - **Hello**: "Welcome to rpm!" on black, the drifting room coming up behind it, the greeting
///   turning through the app's languages every five seconds, as the desktop's does.
/// - **Language**: the app's language. The one tapped is used at once.
/// - **Music**: the music on the phone, to upload to rpm cloud (``WelcomeMusic``). After Upload the
///   welcome goes on at once, and the upload strip stays at the foot of every later step.
/// - **Look**: the backdrops, how much they are dimmed and blurred, and the colour of the app's
///   glass. Each change shows behind the step at once.
/// - **Layout**: how the records open in the collection: the grid of covers, or the list with the
///   songs.
/// - **Support**: for an account that does not support rpm, the desktop's supporter ask (its last
///   setup step): why to support rpm, what supporters get, and the key that opens the
///   subscription sheet (``SupporterSheet``).
/// - **Spin**: a song from the collection (``WelcomeSong``), and the key that plays it and opens
///   the player. While the person's first song is still being uploaded, the step waits for it with
///   its progress (``WelcomeWaiting``).
///
/// The steps carry the desktop's "Step 1 of 3" and its row of dots. Every touch stops at the
/// welcome: the app under it is not in play yet.
///
/// **The step shown is kept for the scene, not by the view** (``page``). A new language builds the
/// app's screens again, the welcome with them, and the welcome must open again on the language
/// step and not on the greeting.
///
/// **Which steps there are is read on every draw** (``WelcomeSteps``), not fixed when the welcome
/// opens. The account's standing can arrive after the welcome has opened, and a purchase on the
/// support step ends the ask while that step is on screen. A page that is no longer among the steps
/// shows the next one that is.
public struct Welcome: View {
    private let covers: any CoverStore
    private let pick: () -> (album: CloudAlbum, at: Int)?
    private let songsOnWall: Int
    private let upload: WelcomeUpload
    private let support: Support?
    private let onPlay: (CloudAlbum, Int) -> Void
    private let onDone: () -> Void

    /// What the support step needs: the account a purchase is for, and what to do with a purchase.
    public struct Support {
        /// The signed-in account's id, put on every purchase (`appAccountToken`).
        public let account: UUID

        /// Sends a purchase to the accounts service and says how it answered.
        public let purchase: (VerificationResult<StoreKit.Transaction>) async -> SupporterPost?

        /// The subscription sheet has closed, after a purchase or not. The app sends the App Store
        /// subscription to the accounts service then, which also covers Restore.
        public let closed: () -> Void

        public init(account: UUID,
                    purchase: @escaping (VerificationResult<StoreKit.Transaction>) async -> SupporterPost?,
                    closed: @escaping () -> Void) {
            self.account = account
            self.purchase = purchase
            self.closed = closed
        }
    }

    /// - Parameters:
    ///   - pick: chooses the song the last step plays. Asked when the welcome appears, when the last
    ///     step shows, and when the songs on the wall change, until it gives a song. Nil leaves that
    ///     step out while no song of the person's is on its way, and the step before it ends the
    ///     welcome.
    ///   - songsOnWall: the number of songs on the own shelf. A change asks `pick` again while there
    ///     is no song: the first songs of an upload arrive during the welcome.
    ///   - upload: the music step and the upload from this phone.
    ///   - support: the supporter ask. Nil leaves the support step out: for an account that already
    ///     supports rpm, and while the account's standing is not known, because asking a supporter
    ///     to support rpm tells them something that is not true.
    ///   - onPlay: plays the song (its record, from its place) and opens the player. The welcome is
    ///     over then.
    ///   - onDone: ends the welcome without playing.
    public init(covers: any CoverStore,
                pick: @escaping () -> (album: CloudAlbum, at: Int)?,
                songsOnWall: Int,
                upload: WelcomeUpload,
                support: Support?,
                onPlay: @escaping (CloudAlbum, Int) -> Void,
                onDone: @escaping () -> Void) {
        self.covers = covers
        self.pick = pick
        self.songsOnWall = songsOnWall
        self.upload = upload
        self.support = support
        self.onPlay = onPlay
        self.onDone = onDone
    }

    private typealias Page = WelcomePage

    /// The page asked for. See ``shown`` for the page on screen.
    @SceneStorage("welcome.page") private var page: Page = .hello

    /// The song the last step plays, with its record and its place on it.
    @State private var sample: Sample?

    /// Whether the subscription sheet is up, over the support step.
    @State private var subscribing = false

    /// The person tapped the music library away on the music step: only the files picked are uploaded.
    @State private var leavesLibraryOut = false

    /// Upload was pressed on the music step. A starter record is not the song of the last step then:
    /// the starter records leave the wall once an upload from the phone exists.
    @State private var startedUpload = false

    /// A song of the person's is on its way (``WelcomeWait/songComing(_:)``), as ``UploadWatch``
    /// passes it on.
    @State private var songComing = false

    /// Upload was pressed and the tracks are being put together. The upload has no tracks yet, but a
    /// song is on its way: without this the last step would be left out until the queue exists, and
    /// a quick person could finish the welcome before it.
    @State private var queueing = false

    private struct Sample {
        let album: CloudAlbum
        let at: Int
        var track: CloudTrack { album.tracks[at] }
    }

    /// The numbered steps there are now.
    private var steps: WelcomeSteps {
        WelcomeSteps(asks: support != nil, offersMusic: upload.centre != nil,
                     song: WelcomeSteps.song(hasSong: sample != nil, uploadHasTracks: songComing || queueing))
    }

    /// The page on screen. Nil when no step is left after the one asked for, for the moment before
    /// the welcome ends.
    private var shown: Page? { steps.shown(for: page) }

    private func step(after page: Page) -> Page? { steps.after(page) }

    /// "Step 2 of 4" for `page`.
    private func number(_ page: Page) -> Int { steps.number(of: page) }

    public var body: some View {
        ZStack {
            // The ground: the drifting room for the greeting, the chosen backdrop for the steps after
            // it.
            ZStack {
                if shown == .hello {
                    HelloRoom()
                        .transition(.opacity)
                } else {
                    VinylGround()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.7), value: shown == .hello)
            .ignoresSafeArea()

            ZStack {
                switch shown {
                case .hello?:
                    WelcomeHello(onContinue: { go(to: .language) })
                case .language?:
                    WelcomeStep(at: number(.language), of: steps.steps.count, title: Loc.get("Wizard_Phone_LanguageTitle"),
                                line: Loc.get("Wizard_Phone_LanguageHint"), next: { forward(from: .language) },
                                strip: nil) {
                        WelcomeLanguages()
                    }
                case .music?:
                    let key = SetupText.uploadKey(tracks: musicTracks)
                    WelcomeStep(at: number(.music), of: steps.steps.count, title: Loc.get("Upload_SetupTitle"),
                                line: Loc.get("Upload_SetupLine"),
                                next: uploadFromPhone,
                                nextLabel: key.label, nextGlyph: Glyph.cloudUpload, nextEnabled: key.enabled,
                                skip: skipMusic,
                                strip: nil) {
                        WelcomeMusic(music: upload.music, quota: upload.quota, leavesLibraryOut: $leavesLibraryOut)
                    }
                case .look?:
                    WelcomeStep(at: number(.look), of: steps.steps.count, title: Loc.get("Wizard_LookTitle"),
                                line: Loc.get("Wizard_Phone_LookAllHint"), next: { forward(from: .look) },
                                strip: strip) {
                        VStack(alignment: .leading, spacing: 18) {
                            WelcomeBackdrops()
                            BackdropVeilSliders()

                            VStack(alignment: .leading, spacing: 10) {
                                Text(Loc.get("Settings_Colour")).rpmKicker()
                                // To the edge of the screen, as the backdrops above.
                                AppColourBubbles()
                                    .scrollClipDisabled()
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                Text(Loc.get("Settings_CoverCorners")).rpmKicker()
                                CoverCornerSlider()
                            }
                        }
                    }
                case .layout?:
                    WelcomeStep(at: number(.layout), of: steps.steps.count, title: Loc.get("Wizard_LayoutTitle"),
                                line: Loc.get("Wizard_Phone_LayoutBody"),
                                next: { forward(from: .layout) },
                                nextLabel: step(after: .layout) == nil ? Loc.get("Wizard_Finish") : nil,
                                strip: strip) {
                        WelcomeLayouts()
                    }
                case .support?:
                    WelcomeStep(at: number(.support), of: steps.steps.count, title: Loc.get("Wizard_SupportTitle"),
                                line: Loc.get("Wizard_SupportPitch"),
                                next: { subscribing = true },
                                nextLabel: Loc.get("Cloud_BecomeSupporter"),
                                nextGlyph: Glyph.heart,
                                skip: { forward(from: .support) },
                                skipLabel: Loc.get("Supporter_Later"),
                                strip: strip) {
                        WelcomePerks()
                    }
                case .spin?:
                    if let sample {
                        WelcomeStep(at: number(.spin), of: steps.steps.count, title: Loc.get("Wizard_Phone_PlayerTitle"),
                                    line: Loc.get("Wizard_Phone_PlayerBody"),
                                    next: { finish { onPlay(sample.album, sample.at) } },
                                    nextLabel: Loc.get("Wizard_Phone_PlayerGo"),
                                    skip: { finish(onDone) },
                                    strip: strip) {
                            WelcomeSample(album: sample.album, track: sample.track, covers: covers)
                        }
                    } else if let centre = upload.centre {
                        // The first song is still on its way: the key that plays waits for it.
                        WelcomeStep(at: number(.spin), of: steps.steps.count, title: Loc.get("Wizard_Phone_PlayerTitle"),
                                    line: Loc.get("Upload_SpinWaitingLine"),
                                    next: {},
                                    nextLabel: Loc.get("Wizard_Phone_PlayerGo"),
                                    nextEnabled: false,
                                    skip: { finish(onDone) },
                                    strip: strip) {
                            WelcomeWaiting(centre: centre)
                        }
                    }
                case nil:
                    Color.clear
                }
            }
            .id(shown)
            .transition(AnyTransition.asymmetric(
                insertion: AnyTransition.opacity.animation(.easeOut(duration: 0.28).delay(0.17)),
                removal: AnyTransition.opacity.animation(.easeIn(duration: 0.17))))
        }
        .background(Color.black.ignoresSafeArea())
        // Every touch stops here: the app under the welcome is not in play yet.
        .contentShape(Rectangle())
        // Whether a song is on its way, from a view of its own, so the upload's progress does not run
        // this body.
        .background { UploadWatch(centre: upload.centre, coming: $songComing) }
        .onAppear {
            pickSong()
            #if DEBUG
            // Opens on one page, for looking at it in the simulator, which takes no taps. The app
            // shows the welcome again for this switch (`AppModel`). Debug builds only.
            if let name = ProcessInfo.processInfo.environment["RPM_WELCOME_PAGE"],
               let asked = Page.named(name) {
                page = asked
            }
            #endif
        }
        // The person's first songs arrive during the welcome, and the last step can show.
        .onChange(of: songsOnWall) { _, _ in pickSong() }
        .onChange(of: shown) { _, now in
            if now == .spin { pickSong() }
        }
        // The ask has ended while its step is on screen: a purchase was confirmed, so the account
        // supports rpm now. The welcome goes on to the next step, or ends when there is none.
        .onChange(of: support != nil) { _, asks in
            if !asks && page == .support { forward(from: .support) }
        }
        #if os(iOS)
        .sheet(isPresented: $subscribing, onDismiss: { support?.closed() }) {
            if let support {
                SupporterSheet(account: support.account, onPurchase: support.purchase)
            }
        }
        #endif
    }

    /// Asks for the song of the last step, while there is none. After Upload a starter record is not
    /// taken: it is leaving the wall.
    private func pickSong() {
        guard sample == nil, let chosen = pick() else { return }
        guard !(startedUpload && StarterTracks.isStarter(chosen.album)) else { return }
        sample = Sample(album: chosen.album, at: chosen.at)
    }

    /// The upload strip at the foot of the steps after the music step.
    private var strip: WelcomeStrip? {
        upload.centre.map { WelcomeStrip(centre: $0, open: upload.openSheet) }
    }

    /// The music library's songs count while rpm may read it and the person has not tapped it away.
    private var includesLibrary: Bool {
        upload.music.access == .granted && !leavesLibraryOut
    }

    /// The tracks the music step's Upload key uploads.
    private var musicTracks: Int {
        (includesLibrary ? upload.music.count?.readable ?? 0 : 0) + (upload.music.files?.tracks.count ?? 0)
    }

    /// Upload on the music step: the welcome goes on at once, and the tracks are put together and
    /// queued meanwhile. The songs of the library come with their playlists. A starter record picked
    /// for the last step is let go: the person's own song is waited for instead.
    private func uploadFromPhone() {
        let music = upload.music
        let library = includesLibrary
        let start = upload.start
        let seen = upload.seen
        startedUpload = true
        queueing = true
        if let sample, StarterTracks.isStarter(sample.album) { self.sample = nil }
        // Noted and taken before the first suspension: the welcome can end while the library is put
        // together, and the check for new music must not offer these songs then.
        let files = music.files?.tracks ?? []
        music.forgetFiles()
        seen(music.items ?? [])
        forward(from: .music)
        Task {
            let tracks = library ? await music.queuedLibrary() : []
            let playlists = tracks.isEmpty ? [] : await music.playlists(of: tracks)
            await start(tracks + files, playlists)
            queueing = false
            pickSong()
        }
    }

    /// Skip on the music step. The songs it showed are not offered as new music right after the
    /// welcome.
    private func skipMusic() {
        upload.seen(upload.music.items ?? [])
        upload.music.forgetFiles()
        forward(from: .music)
    }

    private func go(to next: Page) {
        Haptics.pick()
        withAnimation { page = next }
    }

    /// Goes on from `page` to the next step, or ends the welcome when it was the last.
    private func forward(from page: Page) {
        if let next = step(after: page) { go(to: next) } else { finish(onDone) }
    }

    /// Ends the welcome. The step kept for the scene goes back to the greeting, so a welcome shown
    /// again from the settings starts at the beginning.
    private func finish(_ then: () -> Void) {
        page = .hello
        then()
    }
}

/// The desktop's step colour: the lit dots, the picked choice's edge.
private let accent = RPMInk.cyan

/// The drifting room behind the greeting, faded in a second after the words, as the desktop's comes
/// in.
private struct HelloRoom: View {
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.black

            if RoomView.works {
                RoomView(colours: .still, sound: .still, foot: 1, running: true, breathes: true,
                         zero: .whenShown, seed: "welcome")
                    .opacity(shown ? 1 : 0)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 1.5)) { shown = true }
        }
    }
}

/// "Welcome to rpm!", turning through the app's languages, the line under it and the key that goes
/// on.
private struct WelcomeHello: View {
    let onContinue: () -> Void

    /// The app's languages the greeting turns through: the desktop's `AppLanguage.Offered`.
    private static let greeted = ["en", "fr", "es", "de", "zh-Hans"]

    /// How long each greeting stays.
    private static let turn: Duration = .seconds(5)

    /// The greeting in each language, the phone's own first, then the others in the desktop's order.
    private static let greetings: [String] = {
        let own = Locale.current.language.languageCode?.identifier ?? "en"
        let first = WelcomeHello.greeted.first {
            Locale(identifier: $0).language.languageCode?.identifier == own
        } ?? "en"
        var seen = Set<String>()
        return ([first] + WelcomeHello.greeted.filter { $0 != first })
            .map { Loc.get("Wizard_Hello", in: $0) }
            .filter { seen.insert($0).inserted }
    }()

    @State private var shownAt = 0
    @State private var words = false
    @State private var rest = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Text(Self.greetings[shownAt])
                    .font(RPMFont.displayBold(44))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .id(shownAt)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.7), value: shownAt)
            .opacity(words ? 1 : 0)

            VStack(spacing: 28) {
                Text(Loc.get("Wizard_HelloSubtitle"))
                    .font(RPMFont.display(18))
                    .foregroundStyle(RPMInk.white(0xC4 / 255))
                    .multilineTextAlignment(.center)

                Button(action: onContinue) {
                    HStack(spacing: 8) {
                        Text(Loc.get("Wizard_Continue"))
                        Text(Glyph.into).font(RPMFont.icon(11))
                    }
                }
                .buttonStyle(RPMGlassButton(.ghost, stretches: false, inset: 28))
            }
            .opacity(rest ? 1 : 0)
            .allowsHitTesting(rest)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.7)) { words = true }
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.7)) { rest = true }
        }
        .task {
            let count = Self.greetings.count
            guard count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.turn)
                guard !Task.isCancelled else { return }
                shownAt = (shownAt + 1) % count
            }
        }
    }
}

/// One step: "Step 2 of 3", the title and the line under it, the step's own choices, and at the foot
/// the row of dots with the key that goes on. `skip` adds "Skip for now" beside it.
private struct WelcomeStep<Content: View>: View {
    let at: Int
    let of: Int
    let title: String

    /// The line under the title.
    let line: String
    let next: () -> Void
    let nextLabel: String?

    /// A glyph before the words on the key that goes on, such as the supporter's heart.
    let nextGlyph: String?

    /// The key that goes on can be pressed. It is dimmed while there is nothing to go on with.
    let nextEnabled: Bool
    let skip: (() -> Void)?

    /// The words on the skip key. "Skip for now" when nil.
    let skipLabel: String?

    /// The upload strip over the keys, on the steps after the music step. Nil on the steps before it.
    let strip: WelcomeStrip?
    let content: () -> Content

    init(at: Int, of: Int, title: String, line: String, next: @escaping () -> Void,
         nextLabel: String? = nil, nextGlyph: String? = nil, nextEnabled: Bool = true,
         skip: (() -> Void)? = nil, skipLabel: String? = nil,
         strip: WelcomeStrip?,
         @ViewBuilder content: @escaping () -> Content) {
        self.at = at
        self.of = of
        self.title = title
        self.line = line
        self.next = next
        self.nextLabel = nextLabel
        self.nextGlyph = nextGlyph
        self.nextEnabled = nextEnabled
        self.skip = skip
        self.skipLabel = skipLabel
        self.strip = strip
        self.content = content
    }

    /// Whether the pages are on their side. The words and the keys then stand in a column at the
    /// leading side, and the choices have the rest of the width and the whole height to scroll in:
    /// under the words they would have a strip of the screen.
    @Environment(\.sideLayout) private var sideways

    var body: some View {
        if sideways { besideLayout } else { uprightLayout }
    }

    /// The step on an upright phone: the words and the choices scroll, and the keys stand at the
    /// foot.
    private var uprightLayout: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    heading

                    content()
                        .padding(.top, 14)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 28)
            }
            .scrollIndicators(.hidden)

            VStack(spacing: 0) {
                if let strip { WelcomeStripSlot(strip: strip) }
                keys
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, skip == nil ? 18 : 8)
        }
    }

    /// The step on a phone on its side: the words over the keys in a column at the leading side
    /// (``besideWords`` of the width), and the choices beside them.
    private var besideLayout: some View {
        GeometryReader { box in
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) { heading }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 20)
                    }
                    .scrollIndicators(.hidden)

                    VStack(spacing: 0) {
                        if let strip { WelcomeStripSlot(strip: strip) }
                        keys
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                }
                .padding(.leading, 24)
                .padding(.trailing, 12)
                .frame(width: box.size.width * Self.besideWords)

                ScrollView {
                    content()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 12)
                        .padding(.trailing, 24)
                        .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    /// On a phone on its side, the share of the width the words and the keys take. The choices
    /// have the rest.
    private static var besideWords: CGFloat { 0.42 }

    /// "Step 2 of 3", the title and the line under it.
    @ViewBuilder
    private var heading: some View {
        Text(Loc.get("Wizard_StepOf", at, of).uppercased())
            .rpmKicker()

        Text(title)
            .font(RPMFont.displayBold(28))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)

        Text(line)
            .font(RPMFont.display(14))
            .lineSpacing(3)
            .foregroundStyle(RPMInk.white(0xC4 / 255))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The dots and the key that goes on, with the skip key where the step has one.
    @ViewBuilder
    private var keys: some View {
        // A step with a skip key has two keys with long words ("Play and show me around"). A
        // phone is too narrow for both beside the dots, and the words would wrap onto three
        // lines. So the dots stand on their own row, the key that goes on takes the width, and
        // the skip key is under it.
        if let skip {
            VStack(alignment: .leading, spacing: 14) {
                dots

                VStack(spacing: 4) {
                    nextKey(stretches: true)

                    Button(action: skip) {
                        Text(skipLabel ?? Loc.get("Wizard_SkipForNow"))
                            .font(RPMFont.display(14))
                            .foregroundStyle(RPMInk.white(0xB3 / 255))
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } else {
            HStack(spacing: 10) {
                dots
                    .frame(maxWidth: .infinity, alignment: .leading)

                nextKey(stretches: false)
            }
        }
    }

    /// The desktop's dots: lit up to the step showing.
    private var dots: some View {
        HStack(spacing: 9) {
            ForEach(1...max(1, of), id: \.self) { dot in
                Circle()
                    .fill(dot <= at ? accent : RPMInk.white(0x38 / 255))
                    .frame(width: 9, height: 9)
            }
        }
        .accessibilityHidden(true)
    }

    /// The key that goes on.
    private func nextKey(stretches: Bool) -> some View {
        Button(action: next) {
            HStack(spacing: 8) {
                if let nextGlyph {
                    Text(nextGlyph).font(RPMFont.icon(12))
                }
                Text(nextLabel ?? Loc.get("Wizard_Next"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(RPMGlassButton(.primary, stretches: stretches, inset: 22))
        .disabled(!nextEnabled)
    }
}

/// A choice as the desktop's wizard draws one (`WizardChoices`): a faint tile with a cyan edge while
/// it is picked.
private struct WelcomeChoice<Content: View>: View {
    let picked: Bool
    let onPick: () -> Void
    let content: () -> Content

    init(picked: Bool, onPick: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.picked = picked
        self.onPick = onPick
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        Button {
            Haptics.pick()
            onPick()
        } label: {
            content()
                .padding(6)
                .background { shape.fill(RPMInk.white(0x13 / 255)) }
                .overlay {
                    shape.strokeBorder(picked ? accent : RPMInk.white(0x2B / 255), lineWidth: 2)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// The backdrops, as the settings page shows them, larger. The one tapped is the ground at once.
/// The supporters' backdrop shows only for a supporter.
private struct WelcomeBackdrops: View {
    /// The same key every page's ground reads (``VinylGround``).
    @AppStorage(Backdrop.key) private var backdropId = ""

    private static let tileWide: Double = 104
    private static let tileTall: Double = 186

    var body: some View {
        let gold = SupporterGround.isGold
        let standing = Backdrop.standing(stored: backdropId, gold: gold)

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Backdrop.Choice.allCases.filter { !$0.isSupporters || gold }, id: \.self) { choice in
                    WelcomeChoice(picked: choice == standing, onPick: { backdropId = choice.rawValue }) {
                        VStack(spacing: 8) {
                            BackdropTile(choice: choice, width: Self.tileWide, height: Self.tileTall)
                                .frame(width: Self.tileWide, height: Self.tileTall)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            Text(Loc.get(choice.nameKey))
                                .font(RPMFont.text(13, weight: .medium))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: Self.tileWide)
                        }
                    }
                    .accessibilityLabel(Loc.get(choice.nameKey))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }
}

/// The app's languages, each named in itself, with the phone's own first. The one tapped is used at
/// once: the app shows itself again in it, the welcome too, on this step.
private struct WelcomeLanguages: View {
    @AppStorage(Loc.chosenKey) private var chosen = ""

    var body: some View {
        VStack(spacing: 10) {
            row("", Loc.get("Settings_AppLanguagePhone"))
            ForEach(Loc.offered, id: \.self) { code in
                row(code, Loc.name(of: code))
            }
        }
    }

    private func row(_ code: String, _ said: String) -> some View {
        let picked = (Loc.offered.contains(chosen) ? chosen : "") == code

        return WelcomeChoice(picked: picked, onPick: { if !picked { Loc.choose(code) } }) {
            Text(said)
                .font(RPMFont.text(16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
    }
}

/// The two ways the records open: the grid of covers and the list with the songs.
private struct WelcomeLayouts: View {
    /// The same key the collection's own switch writes (``LibraryPage``).
    @AppStorage("library.layout") private var layout: LibraryLayout = .grid

    var body: some View {
        VStack(spacing: 12) {
            ForEach(LibraryLayout.allCases, id: \.self) { choice in
                WelcomeChoice(picked: layout == choice, onPick: { layout = choice }) {
                    HStack(spacing: 16) {
                        Text(choice.mark)
                            .font(RPMFont.icon(30))
                            .foregroundStyle(accent)
                            .frame(width: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(choice.label)
                                .font(RPMFont.text(16, weight: .semibold))
                                .foregroundStyle(.white)

                            Text(Loc.get(choice == .grid ? "Wizard_LayoutWallDesc" : "Wizard_LayoutListDesc"))
                                .font(RPMFont.display(12.5))
                                .foregroundStyle(RPMInk.white(0x8C / 255))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                }
            }
        }
    }
}

/// What supporters get, on the support step: the desktop's card on its last setup step, one column
/// for the phone's width. Each perk's glyph carries its colour (``SupporterPerk``).
private struct WelcomePerks: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            Text(Loc.get("Supporter_OfferTitle").uppercased())
                .rpmKicker()

            ForEach(SupporterPerk.all, id: \.key) { perk in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(perk.glyph)
                        .font(RPMFont.icon(15))
                        .foregroundStyle(perk.gold ? RPMInk.gold : accent)
                        .frame(width: 30, alignment: .leading)

                    Text(Loc.get(perk.key))
                        .font(RPMFont.display(15))
                        .foregroundStyle(RPMInk.white(0xCC / 255))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(Loc.get("Supporter_PerkMore"))
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0x6B / 255))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background { shape.fill(RPMInk.white(0x13 / 255)) }
        .overlay { shape.strokeBorder(RPMInk.white(0x2B / 255), lineWidth: 1) }
    }
}

/// The song the last step plays: its cover, its title and its artist.
private struct WelcomeSample: View {
    let album: CloudAlbum
    let track: CloudTrack
    let covers: any CoverStore

    @State private var cover: Cover?

    private static let edge: Double = 200

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0x22 / 255))

                if let cover {
                    Sleeve(image: cover.image)
                        .transition(.opacity)
                } else {
                    Text(Glyph.record)
                        .font(RPMFont.icon(44))
                        .foregroundStyle(RPMInk.white(0x3A / 255))
                }
            }
            .frame(width: Self.edge, height: Self.edge)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(RPMInk.cardBorder, lineWidth: 1)
            }

            Text(track.title ?? "")
                .font(RPMFont.displayBold(20))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            Text(track.artist ?? album.artist)
                .font(RPMFont.display(15))
                .foregroundStyle(RPMInk.white(0xB3 / 255))
                .multilineTextAlignment(.center)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .task(id: album.key) {
            if cover == nil { cover = covers.coverHeld(for: album, edge: Self.edge) }
            let found = await covers.cover(for: album, edge: Self.edge)
            withAnimation(.easeOut(duration: 0.25)) { cover = found ?? cover }
        }
    }
}

/// What the welcome's music step and its waiting song need.
public struct WelcomeUpload {
    public let music: PhoneMusic
    /// The upload from this phone. Nil while it does not exist: the music step is left out then.
    public let centre: UploadCentre?
    public let quota: CloudQuota?
    /// Upload on the music step, with the tracks and playlists picked. The welcome has gone on by then.
    public let start: @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void
    /// Upload or Skip on the music step, with the library's songs it showed: they are not offered as
    /// new music later.
    public let seen: @MainActor ([RPMUpload.LibraryItem]) -> Void
    /// A tap on the upload strip: the upload sheet over the welcome.
    public let openSheet: () -> Void

    public init(music: PhoneMusic, centre: UploadCentre?, quota: CloudQuota?,
                start: @escaping @MainActor ([QueuedTrack], [QueuedPlaylist]) async -> Void,
                seen: @escaping @MainActor ([RPMUpload.LibraryItem]) -> Void,
                openSheet: @escaping () -> Void) {
        self.music = music
        self.centre = centre
        self.quota = quota
        self.start = start
        self.seen = seen
        self.openSheet = openSheet
    }
}

/// The upload strip of the steps after the music step, and what a tap on it does.
struct WelcomeStrip {
    let centre: UploadCentre
    let open: () -> Void
}

/// The upload strip over a step's keys, while the upload has something to show. A view of its own,
/// because it reads the upload's progress: only it is drawn again as the progress moves.
private struct WelcomeStripSlot: View {
    let strip: WelcomeStrip

    var body: some View {
        if StripFace.of(strip.centre.snapshot) != nil {
            UploadStrip(centre: strip.centre, widest: .infinity, open: strip.open)
                .padding(.bottom, 14)
        }
    }
}

/// Passes on whether a song of the person's is on its way (``WelcomeWait/songComing(_:)``). The
/// upload's snapshot changes many times a second while a track is sent; read here, the welcome's body
/// runs only when the answer changes.
private struct UploadWatch: View {
    let centre: UploadCentre?
    @Binding var coming: Bool

    var body: some View {
        let now = centre.map { WelcomeWait.songComing($0.snapshot) } ?? false
        Color.clear
            .onChange(of: now, initial: true) { _, now in coming = now }
    }
}

/// The last step while the person's first song is still being uploaded: the empty sleeve with a ring
/// for the track in progress, and its name.
private struct WelcomeWaiting: View {
    let centre: UploadCentre

    private static let edge: Double = 200
    private static let ring: Double = 120

    var body: some View {
        let s = centre.snapshot
        let fraction = WelcomeWait.fraction(s) ?? 0
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(spacing: 12) {
            ZStack {
                shape.fill(Color.black.opacity(0x22 / 255))

                Circle()
                    .stroke(RPMInk.white(0.12), lineWidth: 4)
                    .frame(width: Self.ring, height: Self.ring)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(RPMInk.cyan, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: Self.ring, height: Self.ring)
                    .animation(.easeOut(duration: 0.3), value: fraction)

                Text(Glyph.record)
                    .font(RPMFont.icon(44))
                    .foregroundStyle(RPMInk.white(0x3A / 255))
            }
            .frame(width: Self.edge, height: Self.edge)
            .overlay { shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
            .accessibilityHidden(true)

            Text(Loc.get("Upload_SpinWaitingCover"))
                .font(RPMFont.displayBold(20))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            if let line = WelcomeWait.trackLine(s) {
                Text(line)
                    .font(RPMFont.display(15))
                    .foregroundStyle(RPMInk.white(0xB3 / 255))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The music step's choices: the music library of the phone, picked unless the person taps it away,
/// and other audio files from the system's file picker. Under them the storage after the upload, and
/// that the upload goes on in the background. The songs are measured while the step shows, so the
/// sizes grow to the real ones.
private struct WelcomeMusic: View {
    let music: PhoneMusic
    let quota: CloudQuota?
    @Binding var leavesLibraryOut: Bool

    @Environment(\.openURL) private var openURL
    @State private var importing = false
    @State private var readingFiles = false
    /// Why the last file pick added nothing.
    @State private var filesProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            library
            files

            VStack(alignment: .leading, spacing: 8) {
                if let used = SetupText.usedAfter(quota: quota, adding: adding) {
                    note(Glyph.cloud, used)
                }
                note(Glyph.clock, Loc.get("Upload_ContinuesLine"))
            }
            .padding(.top, 6)
        }
        .task(id: music.listing) { await music.measure() }
        .fileImporter(isPresented: $importing, allowedContentTypes: AddMusicSheet.fileTypes,
                      allowsMultipleSelection: true) { picked($0) }
    }

    private var granted: Bool { music.access == .granted }

    private var includesLibrary: Bool { granted && !leavesLibraryOut }

    /// The size the upload adds to rpm cloud: the library's songs measured so far, and the files.
    private var adding: Int64 {
        (includesLibrary ? music.bytes ?? 0 : 0) + (music.files?.bytes ?? 0)
    }

    // ── the music library ──

    private var library: some View {
        let lines = SetupText.libraryLines(count: music.count, bytes: music.bytes, access: music.access)
        let reading = granted && music.count == nil && !music.unreadable
        let picked = includesLibrary && (music.count?.readable ?? 0) > 0

        return WelcomeTile(glyph: Glyph.library, title: Loc.get("Upload_LibraryTile"),
                           line: libraryLine(lines), mark: granted ? (reading ? .busy : .tick(picked)) : .none,
                           picked: picked,
                           onTap: {
                               if granted { leavesLibraryOut.toggle() } else { Task { await music.allowAccess() } }
                           }) {
            if !granted {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Loc.get("Upload_LibraryAccess"))
                        .font(RPMFont.display(12.5))
                        .foregroundStyle(RPMInk.white(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                    Button(Loc.get("Upload_AllowAccess")) { Task { await music.allowAccess() } }
                        .buttonStyle(RPMGlassButton(.primary, stretches: false, inset: 22))
                }
                .padding(.leading, 60)
                .padding(.top, 14)
            } else if lines.count > 1 {
                extras(Array(lines.dropFirst()))
            }
        }
    }

    /// The line under the title: what can be uploaded, or what keeps the library from being read.
    private func libraryLine(_ lines: [String]) -> String {
        guard granted else { return Loc.get("Upload_LibraryTileLine") }
        if music.count == nil, music.unreadable { return Loc.get("Upload_LibraryUnreadable") }
        return lines.first ?? Loc.get("Upload_LibraryTileLine")
    }

    /// The lines about songs that cannot be uploaded, under a rule, with Open Music by the one about
    /// songs that are not downloaded. They come in the order of ``SetupText/libraryLines``.
    private func extras(_ lines: [String]) -> some View {
        let count = music.count
        let glyphs = [(count?.protected ?? 0) > 0 ? Glyph.about : nil,
                      (count?.notDownloaded ?? 0) > 0 ? Glyph.download : nil].compactMap { $0 }

        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(zip(glyphs, lines).enumerated()), id: \.offset) { _, pair in
                HStack(alignment: .top, spacing: 8) {
                    Text(pair.0)
                        .font(RPMFont.icon(12))
                        .foregroundStyle(RPMInk.white(0.53))
                        .padding(.top, 2)
                    Text(pair.1)
                        .font(RPMFont.display(12.5))
                        .foregroundStyle(RPMInk.white(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if SetupText.showsOpenMusic(count), let music = URL(string: "music://") {
                Button {
                    openURL(music)
                } label: {
                    Label { Text(Loc.get("Upload_OpenMusic")) } icon: { Text(Glyph.outward).font(RPMFont.icon(12)) }
                }
                .buttonStyle(RPMGlassButton(.ghost, stretches: false, inset: 18))
            }
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { Rectangle().fill(RPMInk.white(0.12)).frame(height: 1) }
        .padding(.leading, 60)
        .padding(.top, 14)
    }

    // ── other files ──

    private var files: some View {
        let picked = !(music.files?.tracks.isEmpty ?? true)
        let line = filesProblem ?? SetupText.filesLine(music.files) ?? Loc.get("Upload_FilesTileLine")

        return WelcomeTile(glyph: Glyph.folder, title: Loc.get("Upload_FilesTile"), line: line,
                           mark: readingFiles ? .busy : picked ? .tick(true) : .into,
                           picked: picked, onTap: { importing = true }) {
            EmptyView()
        }
    }

    /// The files and folders picked are added to those picked before. They are uploaded with Upload.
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
            await music.pickFiles(urls)
            readingFiles = false
            if music.filesUnreadable {
                filesProblem = Loc.get("Upload_FilesUnreadable")
            } else if music.files?.tracks.isEmpty ?? true {
                filesProblem = Loc.get("Upload_FilesNone")
            } else {
                filesProblem = nil
            }
        }
    }

    private func note(_ glyph: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(glyph)
                .font(RPMFont.icon(13))
                .foregroundStyle(RPMInk.white(0.53))
                .frame(width: 16)
                .padding(.top, 2)
            Text(text)
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0.70))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A tile of the music step: a choice as ``WelcomeChoice`` draws one, with a cyan edge while it is
/// picked, and room under its head for lines and keys of its own. Only the head is the tile's button,
/// so the keys under it can be pressed on their own.
private struct WelcomeTile<Extras: View>: View {
    enum Mark { case tick(Bool), into, busy, none }

    let glyph: String
    let title: String
    let line: String
    let mark: Mark
    let picked: Bool
    let onTap: () -> Void
    let extras: () -> Extras

    init(glyph: String, title: String, line: String, mark: Mark, picked: Bool, onTap: @escaping () -> Void,
         @ViewBuilder extras: @escaping () -> Extras) {
        self.glyph = glyph
        self.title = title
        self.line = line
        self.mark = mark
        self.picked = picked
        self.onTap = onTap
        self.extras = extras
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.pick()
                onTap()
            } label: {
                head.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(picked ? .isSelected : [])

            extras()
        }
        .padding(EdgeInsets(top: 16, leading: 6, bottom: 16, trailing: 16))
        .background { shape.fill(RPMInk.white(0x13 / 255)) }
        .overlay { shape.strokeBorder(picked ? accent : RPMInk.white(0x2B / 255), lineWidth: 2) }
    }

    private var head: some View {
        HStack(spacing: 16) {
            Text(glyph)
                .font(RPMFont.icon(30))
                .foregroundStyle(accent)
                .frame(width: 44)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(RPMFont.text(16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(line)
                    .font(RPMFont.display(12.5))
                    .foregroundStyle(RPMInk.white(0x8C / 255))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            switch mark {
            case .tick(let on): PickTick(on: on)
            case .into:
                Text(Glyph.into)
                    .font(RPMFont.icon(13))
                    .foregroundStyle(RPMInk.white(0.53))
            case .busy: ProgressView().tint(.white)
            case .none: EmptyView()
            }
        }
    }
}
