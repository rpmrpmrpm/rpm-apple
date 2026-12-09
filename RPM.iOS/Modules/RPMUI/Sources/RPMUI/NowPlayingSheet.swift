import SwiftUI
import RPMSharedUI
import QuartzCore
import RPMKit
import RPMLibrary
import RPMAudio
import RPMRadio
import RPMArt
import RPMDesign
import RPMStages
import RPMSession

/// The player, shown over whatever the phone was already showing.
///
/// Ported from `RPM.Mobile/Presentation/NowPlayingSheet.xaml`. It shows the record, the text
/// about it (title, artist and lyrics), the seek bar, the transport keys, and the spectrum
/// that extends from both sides of the cover.
///
/// **Behind the cover is the room**, the same as in the desktop app and the Uno phone app,
/// drawn here in Metal (see ``RoomView``). The room is the background once it is shown, and
/// two backgrounds on top of each other would be too much, so the blurred cover underneath is
/// hidden. Where the room cannot be drawn, the blurred cover is the background.
///
/// The background is the same as on the album page, on purpose: the player and the album page
/// are two views of the same record, and a player with a different colour from the page it
/// opened from would look like a different app.
public struct NowPlayingSheet: View {
    let player: Player
    private let art: CoverArt?

    /// The lyrics of what is playing, or `.empty` when there are none, which greys out the lyrics
    /// key. The owner of the record looks them up, and this view only draws them.
    let lyrics: LyricSheet

    /// Whether the lyrics lookup is still running. This is the one state where the lyrics key
    /// is neither lit nor greyed out.
    private let lookingUpLyrics: Bool

    /// Requests the lyrics. It is called when the player is shown and when the record changes.
    /// **Nothing is requested while the player is hidden**, so normal listening sends no record
    /// name to any service.
    private let onNeedLyrics: () async -> Void

    /// Whether the sung line lights letter by letter: the setting, for a supporter. See
    /// ``LyricView``.
    let karaoke: Bool

    /// The words of the playing song as the cloud measured them, or none.
    let measured: [MeasuredLine]

    /// Reads the measured words of what is playing, and asks for them to be measured where none
    /// fit. It is called while the player is shown and karaoke is on, and again when the record
    /// or its lyrics change.
    private let onNeedTiming: () async -> Void

    /// Has the words of the song after this one measured ahead, so its karaoke is ready when it
    /// starts. It is called while the player is shown and karaoke is on, and again when the next
    /// song changes.
    private let onWarmNext: () async -> Void

    private let marked: Bool
    private let onMark: (Bool) -> Void

    /// The long-press menu on the queue's rows. Its play next is replaced by each row's own
    /// move up: see ``QueueOverlay``.
    private let songMenu: TrackMenu

    /// ``songMenu`` with the player put away before the playlist picker opens. The picker is
    /// drawn under the player, as for the Add to playlist key on this sheet.
    private var queueMenu: TrackMenu {
        let menu = songMenu
        let pull = $pull
        return TrackMenu(isMarked: menu.isMarked, isMine: menu.isMine, upNext: menu.upNext,
                         onMark: menu.onMark,
                         onFile: { track in pull.wrappedValue.putAway(); menu.onFile(track) })
    }

    /// **Whether the player is shown, and its current position.** One value is used for both
    /// opening and closing the player, and the owner of the sheet holds it. See ``ScreenPull``,
    /// which explains why it is not two values. Not private: the player on its side has a key that
    /// puts it away (`NowPlayingSheet+Sideways.swift`).
    @Binding var pull: ScreenPull

    /// The two actions for what is playing. Nil when the caller has nowhere to send them.
    ///
    /// **The queue is not one of them.** It belongs to what is already on this screen, so it
    /// opens over the sheet and does not navigate to another screen.
    private let onFile: (() -> Void)?
    private let onAlbum: (() -> Void)?

    /// Opens the page of the artist that is playing. Nil when the library has no page for them.
    private let onArtist: (() -> Void)?

    /// Reads the music for the room and for the spectrum next to the cover. It belongs to this
    /// sheet, and it runs only while something on the screen moves with the music
    /// (``readsTheMusic``). The reader holds the audio engine's tap, and a tap that keeps running
    /// while nobody sees the picture only heats the phone. The room's colours do not need it:
    /// ``RoomReader/paint(tint:glow:shade:)`` works while it is stopped.
    @State var room = RoomReader()

    /// The spectrum beside the cover as it is drawn, smoothed by time. See ``RunFollower``.
    @State var runShown = RunFollower()

    /// The colours of the station's square while a station is playing. See ``stationWears(_:)``.
    @State private var stationColours: SleeveColours?

    /// The colours of the cover of the song the station announces, while it is shown over the
    /// station's square. Nil while the logo shows.
    @State private var songColours: SleeveColours?

    /// This sheet, among the pages that colour the glass. See ``PageColour``.
    @State private var colourPage = UUID()

    /// Whether the sheet is on the screen. The room's clock depends only on this. A shader that
    /// keeps drawing behind a hidden sheet only heats the phone.
    @State var showing = false

    /// Whether the room and the spectrum rest: set by the app while the music is paused.
    @Environment(\.roomsRest) var roomsRest

    /// Recommend in the menu, while the reader can recommend. See ``Holds/recommend``.
    @Environment(Holds.self) private var holds: Holds?

    /// What moves and how much is drawn. While the phone saves power the plan can hold the room
    /// still, and the spectrum then carries the music alone. See ``RPMDesign/MotionPlan``.
    @Environment(\.motionPlan) var motionPlan

    /// Whether the room behind the player moves with the music: it is drawn, the plan does not
    /// hold it still, and on the player's side no stage look is drawn in its place.
    var roomMoves: Bool {
        RoomView.works
            && motionPlan.stageRoom != .still
            && !(sideways && LandscapeVisual.look(visual) != nil)
    }

    /// Whether the reader runs: while the sheet is shown, the music has not rested, and the bars
    /// or the room move with it.
    ///
    /// **Stopping the reader does not stop a stage look.** `Player.draw` is one flag and not a
    /// count, so `RoomReader.stop` clears it while a look's ``RPMSharedUI/StageClock`` may still
    /// run. That is safe: each of them takes the engine's sound when it starts and keeps it until
    /// it stops, and nothing reads the flag after that. Each one sets the flag again when it
    /// starts.
    var readsTheMusic: Bool {
        showing && !roomsRest && ((bars && !lyricsUp) || roomMoves)
    }

    /// The sound the room is lit by. A room the plan holds still is given silence that does not
    /// change: it draws a frame only when its input changes, and the readings change forty times
    /// a second, so a still room handed the readings would draw the whole screen forty times a
    /// second.
    var roomSound: RoomRamp {
        motionPlan.stageRoom == .still ? .still : room.ramp
    }

    /// The y position of the bottom edge of the cover, in the sheet's own points. The room is
    /// dimmed below this line, because the text is there.
    ///
    /// It is measured and not calculated: the cover is centred in the space that the grip and
    /// the other controls leave, so only the layout knows where it ends. The Uno phone app gives
    /// its room the same value for the same reason (`PushCover`).
    @State private var foot: Double = 0

    /// The name of the coordinate space that the cover's box is measured in.
    private static let sheet = "sheet"

    /// The queue drawer: whether it is shown, and how far it has been pulled down. It is the same
    /// kind of value as the one that holds the player itself, one level further in.
    @State private var queue = ScreenPull()

    /// Whether the user asked for the lyrics in place of the cover. What is shown is
    /// ``lyricsUp``, which also asks whether this record has lyrics.
    ///
    /// In debug builds a script can open it through `Harness`, as it can open the player itself.
    /// The simulator cannot receive synthetic taps, so otherwise a screen behind a key can only
    /// be reached by hand. See `RootView.openWhereTheScriptAsked`.
    @State private var showingLyrics = Harness.opensLyrics

    /// Whether the lyrics are shown in place of the cover. See ``LyricsLookup/shows(asked:sheet:looking:)``.
    var lyricsUp: Bool {
        LyricsLookup.shows(asked: showingLyrics, sheet: lyrics, looking: lookingUpLyrics)
    }
    @State private var showingSpeakers = false

    /// Whether the user asked for the sleep timer drawer. It is shown only while a timer is
    /// running, so the drawer closes when the timer ends.
    @State private var showingSleepTimer = false

    /// How far a finger has pushed the cover sideways, and in which direction it will go.
    ///
    /// **Gesture state, not view state.** SwiftUI does not call `onEnded` when a drag is
    /// cancelled: the screen locks during the touch, the app goes to the background, or the
    /// sheet's pull takes the touch over. A value that only `onEnded` sets back to zero would keep
    /// the cover and the spectrum pushed to one side. Gesture state goes back to zero on both the
    /// end and a cancel, with the same spring as the drag.
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.3)))
    private var flick: CGFloat = 0

    /// The name of the room the sound is going to, or nil for the phone itself.
    let playingOn: String?

    /// The speaker picker, built by the owner of the speakers. Nil when casting is not offered,
    /// and then the key is not shown on the sheet.
    let onSpeakers: ((@escaping () -> Void) -> AnyView)?

    /// Whether the phone is on its side and the player is laid out for that: the Modern style of
    /// ``LandscapePlayer``. The owner of the sheet decides, because it also decides whether the
    /// stage is shown instead. See `NowPlayingSheet+Sideways.swift`.
    let sideways: Bool

    /// What the player on its side draws behind its cover and keys: the room or one of the stage's
    /// looks. See ``LandscapeVisual``.
    @AppStorage(LandscapeVisual.key) var visual = LandscapeVisual.room

    public init(player: Player, art: CoverArt?, marked: Bool,
                lyrics: LyricSheet = .empty, lookingUpLyrics: Bool = false,
                onNeedLyrics: @escaping () async -> Void = {},
                karaoke: Bool, measured: [MeasuredLine],
                onNeedTiming: @escaping () async -> Void,
                onWarmNext: @escaping () async -> Void = {},
                onMark: @escaping (Bool) -> Void, songMenu: TrackMenu,
                pull: Binding<ScreenPull>,
                onFile: (() -> Void)? = nil,
                onAlbum: (() -> Void)? = nil,
                onArtist: (() -> Void)?,
                playingOn: String? = nil,
                onSpeakers: ((@escaping () -> Void) -> AnyView)? = nil,
                sideways: Bool = false) {
        self.player = player
        self.art = art
        self.lyrics = lyrics
        self.lookingUpLyrics = lookingUpLyrics
        self.onNeedLyrics = onNeedLyrics
        self.karaoke = karaoke
        self.measured = measured
        self.onNeedTiming = onNeedTiming
        self.onWarmNext = onWarmNext
        self.marked = marked
        self.onMark = onMark
        self.songMenu = songMenu
        self._pull = pull
        self.onFile = onFile
        self.onAlbum = onAlbum
        self.onArtist = onArtist
        self.playingOn = playingOn
        self.onSpeakers = onSpeakers
        self.sideways = sideways
    }

    /// What the timing read is for: the record, whether karaoke is on, and how many lines its
    /// lyrics have.
    private struct TimingAsk: Equatable {
        let rpmId: String?
        let karaoke: Bool
        let lines: Int
    }

    /// What the read ahead is for: the song after this one, and whether karaoke is on.
    private struct WarmAsk: Equatable {
        let next: String?
        let karaoke: Bool
    }

    /// The song after the one playing, or nil at the end of the queue.
    private var nextUp: String? {
        guard let at = player.index, player.queue.indices.contains(at + 1) else { return nil }
        return player.queue[at + 1].rpmId
    }

    public var body: some View {
        // **One sheet for both ways up.** The phone on its side shows the same player with the
        // same state (the lyrics, the queue, the room's reader), laid out for landscape. See
        // `NowPlayingSheet+Sideways.swift`.
        Group {
            if sideways { sidewaysLayout } else { upright }
        }
        // **The two layouts change over in one frame, with no fade.** The layout changes during
        // the system's animation of the turn, and a change made then is animated with it. A fade
        // would leave both layouts half transparent for the length of the turn, and the pages
        // under the player would show through them.
        .transaction(value: sideways) { change in
            change.animation = nil
            change.disablesAnimations = true
        }
        // Requested when the player is shown and again when the record changes. **Only while it
        // is shown**: normal listening sends no record name to any service.
        .task(id: player.current?.rpmId) {
            await onNeedLyrics()
        }
        // The measured words, once the lyrics are in. Keyed on the sheet too, because the sheet
        // arrives after the record changes, and the request names its lines.
        .task(id: TimingAsk(rpmId: player.current?.rpmId, karaoke: karaoke,
                            lines: lyrics.lines.count)) {
            if karaoke { await onNeedTiming() }
        }
        // The next song's words, measured while this one plays. Only while the player is shown,
        // like the lyrics themselves.
        .task(id: WarmAsk(next: nextUp, karaoke: karaoke)) {
            if karaoke, nextUp != nil { await onWarmNext() }
        }
        // Always present: the drawer has its own `if`, next to its transitions. See
        // ``QueueOverlay``.
        .overlay { QueueOverlay(player: player, songMenu: queueMenu, pull: $queue) }
        .overlay {
            if showingSpeakers, let onSpeakers {
                onSpeakers { showingSpeakers = false }
            }
        }
        .overlay {
            if showingSleepTimer, player.sleepTimer.isOn {
                SleepTimerSheet(player: player) { showingSleepTimer = false }
            }
        }
        .coordinateSpace(name: Self.sheet)
        .onPreferenceChange(SleeveFoot.self) { where_ in foot = where_ }
        // The reader runs only while something shown moves with the music (``readsTheMusic``):
        // it starts when the sheet appears and stops when the music rests, the bars are hidden
        // while the room is still, or the sheet goes. `stop` is the only way to release the tap,
        // because the reader cannot do it in a `deinit`, so the stop on disappearing is required
        // and is not only for convenience.
        .onAppear {
            showing = true
            paintRoom()
        }
        .onDisappear {
            showing = false
            room.stop(player)
        }
        .onChange(of: readsTheMusic) { _, reads in
            if reads { room.start(with: player) } else { room.stop(player) }
        }
        // The colours arrive after the sheet: a cover is decoded off the main thread, so it often
        // arrives a moment later, and it arrives again on every track change. The room changes
        // gradually to the new colours, so the change is a dissolve.
        .onChange(of: art?.colours) { _, _ in paintRoom() }
        // A station's songs bring their own covers, and the room follows each one.
        .onChange(of: songColours) { _, _ in paintRoom() }
        // A station has no cover, so the room uses the colours of the station's square, including
        // its generated background, and this gives the room something to react to. The colours
        // are cleared when the station ends, so they do not mix with the next record's cover.
        .onChange(of: player.station?.uuid) { _, now in
            if now == nil { stationColours = nil }
            songColours = nil
        }
        // The glass takes the colours of what is playing while the player is on screen: the
        // record's cover, or the cover of the song a station plays, or the station's square.
        .coloursGlass(lit?.glass, page: colourPage)
    }

    /// The player held upright: the grip, the cover (or the lyrics) and the controls under it.
    private var upright: some View {
        VStack(spacing: 0) {
            grip

            // **The lyrics take the place of the cover**, as in the Uno phone app. The room behind
            // them stays, because its colours come from the record and the lyrics are read
            // against it.
            ZStack {
                if lyricsUp {
                    // **No part of the cover is shown during the intro.** A fade that depends
                    // on the playback position (which changes four times a second) would show the
                    // artwork on the lyrics screen and then remove it in steps. A user who opens
                    // the lyrics wants to see lyrics, and the intro shows what the intro IS. See
                    // `LyricView.opening`.
                    LyricView(sheet: lyrics, player: player, karaoke: karaoke, measured: measured)
                } else {
                    cover
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)

            chrome
        }
        .animation(.easeOut(duration: 0.25), value: lyricsUp)
        // **The background and overlays are modifiers and not siblings in a stack**, which is the
        // same rule as on the album page and for the same reason. The background ignores the
        // safe area. As a sibling it would make the whole STACK extend to the screen edges, so
        // the grip would be laid out behind the sheet's own top edge and the transport under the
        // home indicator. A background has the size of the view it belongs to and takes no part
        // in its layout.
        .background {
            // **Square against the top of the screen, and rounded as soon as it moves away from
            // it**, like every card that is put down on this phone. The corners are cut on the
            // background and not on the sheet, because the background is the only part that is
            // drawn to the screen edges. A clip on the sheet would use its layout frame, which is
            // inside the safe area. It is a mask and not a clip for the same reason: the shape
            // must be allowed to extend past the safe area to meet the corners that it rounds.
            ground.mask {
                UnevenRoundedRectangle(topLeadingRadius: rounding, topTrailingRadius: rounding,
                                       style: .continuous)
                    .ignoresSafeArea()
            }
        }
        // **The player is full screen, so closing it is handled by this app.** A system sheet
        // has its own swipe to close. Here the player covers the whole shell, including the tab
        // bar, and the grip at the top puts it away. So the grip handles the gesture.
        //
        // **The whole screen moves with the finger**, as `SheetShift` does in the Uno phone app,
        // and the background moves with it: see ``SwiftUI/View/pulledDown(_:)``.
        // **Every touch on the player stops at the player**, including the edges past the safe
        // area. Without this, only the controls would take a touch, and a touch between them
        // (beside the title, around the cover) would go through to the page underneath. A tap
        // there would start that page's track row, and a long press would open the row's menu.
        .background {
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
        }
        .pulledDown(pull)
    }

    /// The colours the room and the glass are lit from: the record's cover; for a station, the
    /// cover of the song it plays, else its square.
    private var lit: SleeveColours? {
        art?.colours ?? songColours ?? stationColours
    }

    private func paintRoom() {
        let colours = lit
        room.paint(tint: colours?.dominant, glow: colours?.highlight, shade: colours?.shade)
    }

    /// The station's square shows its logo, with a generated background where it needs one. This
    /// colours the room with those colours while no cover is shown.
    private func stationWears(_ colours: SleeveColours) {
        stationColours = colours
        paintRoom()
    }

    /// The spectrum, extending from both sides of the cover.
    ///
    /// **It is measured against the cover as it is drawn**, including the paused scale. The cover
    /// is drawn a tenth smaller when playback stops, and a spectrum that kept the playing size
    /// would be separated from the cover. The Uno phone app gives its room the same rectangle for
    /// the same reason (`PushCover`).
    func spectrum(edge: CGFloat) -> some View {
        // **Drawn at the screen's refresh rate, measured at the reader's rate.** A new spectrum
        // arrives forty times a second, because that is what the shortest analysis window
        // detects. This clock asks `RoomRamp` for the spectrum at the moment each frame is drawn,
        // so a 120 Hz screen draws 120 frames per second. The clock is paused when the sheet is
        // hidden, like the room behind it, because a clock that keeps running while nobody sees
        // the picture only heats the phone.
        //
        // **Every frame of the display, also while the phone saves power.** A lower rate does not
        // divide the display's rate evenly: 15 a second on a 60 Hz screen lands on every fourth
        // or fifth frame, and the bars then move in steps of uneven length.
        //
        // **The ramp is not drawn as it is.** `runShown` follows it by the time since the last
        // frame, so the bars' speed does not change at once forty times a second. See
        // ``RunFollower``.
        TimelineView(.animation(paused: !showing || roomsRest)) { _ in
            let now = CACurrentMediaTime()

            // **A sheet opened on music that has rested shows the resting line.** The reader
            // does not run then (``readsTheMusic``), so it has no run to give. While the sound
            // plays in another room the phone hears nothing, and no bars are drawn at all.
            let heard = room.ramp.read(now).run
            let run = heard.isEmpty && playingOn == nil ? Self.restingRun : heard

            SpectrumRunView(run: runShown.follow(run, at: now),
                            side: edge * (player.isPlaying ? 1 : Self.pausedScale),
                            shift: flick, sides: .both,
                            tint: RGB(room.palette.tint), glow: RGB(room.palette.glow))
                // The same two animations as the cover, repeated exactly. The spectrum is
                // measured against the cover as it is DRAWN, so it must use the same springs.
                // See `SpectrumRunView.animatableData`.
                .animation(.spring(duration: 0.35), value: player.isPlaying)
                .animation(.spring(duration: 0.3), value: flick)
        }
    }

    // ── the background ──

    @ViewBuilder
    private var ground: some View {
        if RoomView.works {
            // The room IS the background once it is shown, and two backgrounds on top of each
            // other would be too much. It runs while the sheet is shown and stops with it.
            //
            // The foot is converted to a fraction of the sheet's own height, which is the height
            // that the cover was measured in. The room draws past that into the safe area
            // insets, so the line is a few per cent too low. The line is under a ramp about a
            // quarter of the screen deep, so measuring both exactly would give no visible
            // benefit.
            GeometryReader { geo in
                RoomView(colours: room.colours,
                         sound: roomSound,
                         foot: foot > 0 ? foot / geo.size.height : 1,
                         running: showing,
                         // This is the one room in the app that IS the record being played, so
                         // the record lights it and it does not breathe on its own.
                         breathes: false, zero: .whenShown, seed: "stage")
            }
        } else {
            fallbackGround
        }
    }

    /// The background used where the room cannot be drawn: the app's grooves, the blurred cover
    /// over them, and the desktop app's ink colour down the frame.
    var fallbackGround: some View {
        ZStack {
            // The app's own background under it. A sheet is its own window and cannot see what
            // is behind the app, so it draws the grooves itself.
            VinylGround()

            if let art {
                Color.clear
                    .overlay {
                        Image(decorative: art.image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .blur(radius: 60, opaque: true)
                    }
                    .clipped()
                    .overlay(art.accent?.base.color.opacity(0.18) ?? .clear)
            }

            LinearGradient(
                stops: [.init(color: .black.opacity(0x59 / 255), location: 0),
                        .init(color: .black.opacity(0x8C / 255), location: 0.42),
                        .init(color: .black.opacity(0xBF / 255), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.25), value: art?.image.width)
    }

    /// The radius of the top corners: **square against the top of the screen, and rounded as soon
    /// as it moves away from it**, like every card that is put down on this phone. The radius is
    /// full while the sheet is leaving, whether the user dragged it away or tapped to close it.
    /// See ``ScreenPull/putDown``.
    private var rounding: CGFloat { pull.putDown * 44 }

    /// The whole strip takes the tap, not only the bar drawn in it. A bar five points high is
    /// too small to touch.
    private var grip: some View {
        Color.clear
            .frame(height: 44)
            .overlay { Grabber().coachTarget(.playerGrip) }
            // Pull it down to put the player away, or tap it. All of the behaviour is in
            // ``SwiftUI/View/pullGrip(_:)``.
            .pullGrip($pull)
            // The key is over the grip and not in a row of its own. The grip already takes
            // forty-four points of height, and a second bar at the top of a sheet would use the
            // full width of the phone for one key.
            //
            // **It is hidden while the sheet is being put away.** A sheet that is leaving shows
            // only its own edge and the grip, not a key that nobody will press. The finger is
            // already on the grip, and a key with square corners inside a corner that is being
            // rounded would look inconsistent.
            .overlay(alignment: .trailing) {
                speakerKey(scale: 1, margin: 12)
                    .opacity(1 - pull.putDown)
                    .allowsHitTesting(pull.putDown == 0)
            }
    }

    /// Shows where the sound is going. It is lit when the sound goes to another device.
    ///
    /// **The key shows only that**, and the room's name is not on it. The Uno phone app puts
    /// "Playing on Kitchen" in the status line over the seek bar, where buffering and errors are
    /// also shown, and a name beside the key would show the same information twice. See
    /// `PlayerNeedle`.
    ///
    /// `scale` sizes it, for the player on its side (``SidewaysLayout/scale``), and `margin` is the
    /// room after it.
    @ViewBuilder
    func speakerKey(scale s: CGFloat, margin: CGFloat) -> some View {
        if onSpeakers != nil {
            Button { showingSpeakers = true } label: {
                // The Cast mark and not a speaker glyph, as in the Uno phone app and the desktop
                // app. A speaker glyph shows what makes the sound, and this key is about where
                // the sound goes. The screen shape is filled when a room is playing the sound,
                // and the colour changes to white. The Uno phone app draws the same two states.
                CastMark(live: playingOn != nil)
                    .fill(playingOn == nil ? RPMInk.white(0xB8 / 255) : .white)
                    .frame(width: 17 * s, height: 17 * s)
            }
            // The same key as in the Uno phone app: 40 by 40 points, 12 points from the edge.
            .buttonStyle(RPMGlassKey(edge: 40 * s))
            .coachTarget(.playerSpeakers)
            .padding(.trailing, margin)
            .accessibilityLabel(playingOn.map { Loc.get("Rpm_Cast_Playing", $0) }
                                ?? Loc.get("Rpm_Cast_PlayOn"))
        }
    }

    // ── the record ──

    /// The size of the cover, and the scale it shrinks to when the record is not playing. They
    /// are named constants and not written into the frame, because the spectrum next to the
    /// cover is measured against both.
    private static let sleeveEdge: CGFloat = 260
    private static let pausedScale: CGFloat = 0.9

    /// A run of silence: every bar at its resting line.
    private static let restingRun = [Float](repeating: 0, count: RoomBands.bands)

    /// The cover in the space it is given, with the spectrum drawn in the margins on both sides.
    /// It uses the full width because the spectrum needs those margins. The cover keeps its own
    /// size and stays centred, so the centre line that the spectrum is mirrored about is still
    /// the cover's.
    var cover: some View {
        sleeve(edge: Self.sleeveEdge)
            .coachTarget(.playerCover)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // The setting can turn the moving bars off. The room behind the sheet stays.
                if bars { spectrum(edge: Self.sleeveEdge) }
            }
    }

    /// Whether the bars beside the cover move with the music. See ``PlayerBars``.
    @AppStorage(PlayerBars.key) var bars = PlayerBars.initial

    /// The cover, square and centred. It has full size while the record is playing and is drawn a
    /// tenth smaller when paused, so a stopped record is a smaller object on the screen and the
    /// room around it becomes more visible.
    ///
    /// A swipe across it goes to the next track or the previous one. `edge` is its side: 260 points
    /// upright, and the layout's on its side.
    func sleeve(edge: CGFloat) -> some View {
        ZStack {

            // No cover and no card: show the record disc, not spinning. A record without a cover
            // wears the plain CD, unless the listener chose the vinyl (``BlankDisc``). **Nothing
            // playing at all also comes here**, so an idle screen shows a waiting vinyl and not an
            // empty frame with a glyph in it.
            if art == nil && player.station == nil {
                RecordDisc(diameter: edge, halo: .round, spinning: false,
                           disc: player.current != nil ? BlankDisc.standIn() : nil)
            } else {
                RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)
                    .fill(Color.black.opacity(0x22 / 255))
                    .overlay {
                        RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)
                            .strokeBorder(RPMInk.cardBorder, lineWidth: 1)
                    }
            }

            if let art {
                Sleeve(image: Image(decorative: art.image, scale: 1))
                    .frame(width: edge, height: edge)
                    .clipShape(RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous))
            } else if let station = player.station {
                // The station's own logo, as the desktop app draws it here, inset so it sits ON the
                // card and does not fill it. The logo is a square mark on its own background, not
                // a cover.
                //
                // The call sign is shown instead for stations whose logo address no longer works.
                // These are the letters that the radio dial is printed with, and an empty field of
                // 260 points would look like a hole and not like a placeholder.
                StationFace(station: station, edge: edge, inset: edge * 0.16,
                            onWearing: stationWears) {
                    VStack(spacing: 10) {
                        Text(Glyph.radio)
                            .font(RPMFont.icon(48))
                            .foregroundStyle(RPMInk.white(0x3A / 255))

                        Text(StationSign.of(station.display))
                            .font(RPMFont.text(34, weight: .semibold))
                            .tracking(4)
                            .foregroundStyle(RPMInk.cyan.opacity(0.85))
                    }
                }
                // The cover of the song the station plays, over its logo, as on the desktop.
                .overlay {
                    SongCoverPicture(player.reconnecting ? nil : announcement?.coverAsk, edge: edge,
                                     onColours: { songColours = $0 })
                }
                // The background behind a transparent logo fills the card, so it is clipped to the
                // card and the edge is drawn again over it.
                .clipShape(RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: CoverCorner.radius(edge), style: .continuous)
                        .strokeBorder(RPMInk.cardBorder, lineWidth: 1)
                }
            }
        }
        .frame(width: edge, height: edge)
        .background {
            // Where the room's dimming starts: under the record. When the record is drawn a tenth
            // smaller, the line moves with it.
            GeometryReader { geo in
                // **The box measured here is the box as drawn**, including the paused scale.
                // `scaleEffect` is a geometry effect and `frame(in:)` reports the cover through
                // it, so a cover that is drawn a tenth smaller is already measured at that size.
                // Its bottom edge is therefore its own `maxY`, and the scale must not be applied
                // a second time.
                Color.clear.preference(key: SleeveFoot.self,
                                       value: geo.frame(in: .named(Self.sheet)).maxY)
            }
        }
        .scaleEffect(player.isPlaying ? 1 : Self.pausedScale)
        .offset(x: flick)
        .animation(.spring(duration: 0.35), value: player.isPlaying)
        .animation(.spring(duration: 0.3), value: flick)
        // A station has no next or previous track to go to, because it has no queue.
        .gesture(
            DragGesture(minimumDistance: 12)
                .updating($flick) { drag, flick, _ in
                    if !player.onTheRadio { flick = drag.translation.width }
                }
                .onEnded { thrown in
                    let far = abs(thrown.translation.width) > 80
                    guard far, !player.onTheRadio else { return }

                    Task {
                        if thrown.translation.width < 0 { await player.next() }
                        else { await player.previous() }
                    }
                })
    }

    // ── all text and controls on the screen ──

    var chrome: some View {
        VStack(spacing: 4) {
            wordsShown(scale: 1)

            // The bar, the clocks and the bit rate are in a separate view. The position changes
            // four times a second, and every view that reads it is rebuilt that often. See
            // `PlayerNeedle`: an open menu in this column would be rebuilt four times a second,
            // which makes it flicker.
            PlayerNeedle(player: player, playingOn: playingOn)

            transport(scale: 1)
                .padding(.top, 8)
                .padding(.bottom, 4)
            below(scale: 1)
                .padding(.top, 2)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    /// The words, hidden while the lyrics show. The title, the artist and the heart key are all
    /// about the RECORD. While the lyrics are shown, the lyrics are the content, and two sets of
    /// text over one room would force the user to choose which to read.
    func wordsShown(scale s: CGFloat) -> some View {
        words(scale: s)
            .opacity(lyricsUp ? 0 : 1)
            .allowsHitTesting(!lyricsUp)
            .animation(.easeOut(duration: 0.25), value: lyricsUp)
    }

    /// Title and artist, with the heart key beside them. The heart is about the **record** and
    /// not about how it is played. Apple's player puts it in the same place for the same reason.
    /// `scale` sizes all of it, for the player on its side (``SidewaysLayout/scale``).
    private func words(scale s: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 8 * s) {
            // A tap on either line opens the album page, the same as the menu item. It is
            // disabled when the menu item is missing: for a station, or an album that the
            // library does not have.
            Button { pull.putAway(); onAlbum?() } label: {
                VStack(alignment: .leading, spacing: 2 * s) {
                    // Both lines scroll when they do not fit, as in the desktop app. A title that
                    // ends in an ellipsis cannot be read in full.
                    Marquee(title, font: RPMFont.displayBold(22 * s), height: 28 * s, ink: .white)

                    Marquee(said, font: RPMFont.display(15 * s), height: 20 * s,
                            ink: RPMInk.white(0xB3 / 255))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onAlbum == nil)
            .accessibilityHint(onAlbum == nil ? "" : Loc.get("AlbumMenu_AlbumPage"))

            // The heart is filled or hollow, and never changes colour.
            Button { onMark(!marked) } label: {
                Text(Glyph.heart)
                    .font(marked ? RPMFont.icon(15 * s) : RPMFont.iconOutline(15 * s))
                    .foregroundStyle(RPMInk.white(0xE6 / 255))
                    .frame(width: 40 * s, height: 40 * s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .coachTarget(.playerHeart, shown: canMark)
            .padding(.trailing, -12 * s)
            // A station is not a song, so it cannot be marked as a favourite. The key is hidden and
            // not greyed out, because a heart that cannot be pressed raises the question of what
            // it would do.
            .opacity(canMark ? 1 : 0)
            .disabled(!canMark)
        }
    }

    /// Whether the heart shows: a song is playing, and it is not a starter track, which the cloud
    /// does not hold and so keeps no mark for (``StarterTracks``). While it is hidden, its hint
    /// waits for a song that shows it.
    private var canMark: Bool {
        guard let current = player.current else { return false }
        return !StarterTracks.isStarter(current.rpmId)
    }

    /// What the station playing announces (``StationSaid``), or nil for a record.
    private var announcement: StationSaid? {
        guard let station = player.station else { return nil }
        return StationSaid.of(player.announced, station: station.display)
    }

    /// A station reports what it is playing in the same two fields: the song that it announced,
    /// otherwise its own name.
    private var title: String {
        guard let station = player.station else { return player.current?.title ?? Loc.get("Rpm_NowPlaying_Nothing") }
        return announcement?.title ?? station.display
    }

    /// The artist a station announced; nothing for a song announced without one. Only while it
    /// announces no song, its country and quality, never its name: that is the title then.
    private var said: String {
        guard let station = player.station else { return player.current?.artist ?? "" }
        if let song = announcement, song.title != nil { return song.artist ?? "" }
        return station.detail
    }

    /// How long the play key must be held before letting go stops playback instead of pausing.
    /// This is the system's long-press threshold, so the key responds to the same hold as every
    /// other long press on the phone.
    private static let holdsForStop: Duration = .milliseconds(500)

    /// How far a finger may move and still count as being on the key.
    private static let holdSlip: CGFloat = 40

    /// A press on the play key, from the touch down to the lift.
    ///
    /// **The lift reads this value and nothing else.** A tap and a hold are one gesture here, so
    /// what the lift means depends on the state of the press and not on which recogniser fired
    /// first. The glyph is read from the same value, so there is no second flag to keep in step
    /// with it.
    private enum Press {
        /// The finger is down but has not been held long enough. Letting go toggles play.
        case brief(watch: Task<Void, Never>)

        /// Held longer than ``holdsForStop``. The key shows stop, and letting go stops playback.
        case held

        /// The finger moved away from the key. Letting go does nothing, so the user can cancel a
        /// stop that they did not intend.
        case away
    }

    /// The current press on the play key, or nil while no finger is on it.
    @State private var press: Press?

    /// Whether there is anything for the key to act on. When nothing is playing, the key would do
    /// nothing. The app cannot reach this state, because this screen is shown only over
    /// something that is playing, but the debug harness can open the screen with nothing
    /// playing.
    private var hasSomethingOn: Bool { player.current != nil || player.station != nil }

    /// What the menu's Recommend names: the station playing, else the song.
    private var playingItem: RPMRecommend? {
        if let station = player.station { return RPMRecommend.of(station) }
        return player.current.flatMap { RPMRecommend.of($0) }
    }

    /// The glyph on the play key: stop once the hold is long enough that letting go would stop
    /// playback, and otherwise the state that the transport was asked for.
    private var playGlyph: String {
        if case .held = press { return Glyph.stop }

        return player.wantsToPlay ? Glyph.pause : Glyph.play
    }

    /// Tap to pause or play, hold to stop.
    ///
    /// This is one gesture and not a `Button` with a separate long press. A button also runs its
    /// own action on the lift, so a hold that turned the key into stop would also toggle play
    /// when the finger lifts.
    private var playKey: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { touch in
                // This is called when the finger goes down and again on every move. The timer
                // starts on the first call and stops when the finger is too far from the key to
                // be holding it.
                if press == nil {
                    press = .brief(watch: Task { @MainActor in
                        try? await Task.sleep(for: Self.holdsForStop)
                        guard !Task.isCancelled else { return }

                        Haptics.commit()
                        press = .held
                    })
                }

                if hypot(touch.translation.width, touch.translation.height) > Self.holdSlip {
                    cancelTheHold()
                    press = .away
                }
            }
            .onEnded { _ in
                let was = press
                cancelTheHold()
                press = nil

                switch was {
                case .brief: player.toggle()
                case .held: player.stop()
                case .away, nil: break
                }
            }
    }

    /// Cancels the timer of a press that will not become a stop.
    private func cancelTheHold() {
        if case .brief(let watch) = press { watch.cancel() }
    }

    /// The play key is in the exact centre of the screen, where a thumb can find it without
    /// looking, with the previous and next keys on either side. Nothing else is in this row: stop
    /// is a hold of the play key, not a separate key. `scale` sizes the keys and their gaps.
    ///
    /// On a station the previous and next keys are not shown, because a station has no queue.
    /// The play key stays in the centre. The upright player and the player on its side both draw
    /// this row.
    func transport(scale s: CGFloat) -> some View {
        HStack(spacing: 24 * s) {
            if !player.onTheRadio {
                key(Glyph.backward, 22 * s, edge: 56 * s) { Task { await player.previous() } }
            }

            // **The glyph shows what was requested, not what is coming out.** During the second
            // that a track needs to open the engine, nothing is playing yet, so `isPlaying` is
            // false. That would turn a pause that the user just pressed back into a play key.
            // See `Transport`.
            //
            // **Stop is a hold of this key**, which is how the phone gives a button a second
            // action. Pause keeps the position, but stop removes the record: it empties the
            // queue, so the app has nothing playing, the strip at the bottom is removed, and this
            // screen closes. See ``playKey`` for the hold and `Player.stop` for what it does.
            BusyKey(busy: player.isBusy, ring: 24 * s) {
                Text(playGlyph)
                    .font(RPMFont.icon(26 * s))
                    .foregroundStyle(.white)
                    .frame(width: 68 * s, height: 68 * s)
                    .contentShape(Circle())
                    .gesture(playKey, including: hasSomethingOn ? .gesture : .none)
                    // The key is a `Text` and not a `Button`, so the traits and both actions are
                    // set here. VoiceOver cannot hold a key, and a glyph is not a name.
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(Loc.get("Transport_PlayPause"))
                    .accessibilityAction { player.toggle() }
                    .accessibilityAction(named: Text(Loc.get("Rpm_NowPlaying_Stop"))) {
                        player.stop()
                    }
            }

            if !player.onTheRadio {
                key(Glyph.forward, 22 * s, edge: 56 * s) { Task { await player.next() } }
                    .opacity(player.hasNext ? 1 : 0.3)
                    .disabled(!player.hasNext)
            }
        }
    }

    /// The row under the transport.
    ///
    /// The desktop app has five items here: the lyrics, the stage, the queue, the speaker and a
    /// menu. In this app the speaker key is on the grip, and stop is a hold of the play key, so
    /// the row has the lyrics key, the queue key and the menu.
    ///
    /// The three share one glass capsule, the same group as the library's search and sort keys,
    /// with the same 40-point square keys inside it. `scale` sizes them.
    func below(scale s: CGFloat) -> some View {
        HStack(spacing: 0) {
            // First in the row, as in the Uno phone app: the lyrics, then what comes next.
            small("\u{f4ad}", scale: s) {
                Haptics.pick()
                showingLyrics.toggle()
            }
            .accessibilityLabel(Loc.get("Details_Lyrics"))
            .coachTarget(.playerLyrics)
            .foregroundStyle(lyricsUp ? .white : RPMInk.white(0x99 / 255))
            // Greyed out when there are no lyrics for this record, and lit while the lookup is
            // still running. A key that turns grey as soon as a record starts and lights up a
            // second later would look unreliable.
            .opacity(lyrics.isSynced || lookingUpLyrics ? 1 : 0.35)
            .disabled(!lyrics.isSynced)

            small("\u{f03a}", scale: s) {
                Haptics.pick()
                queue.raise()
            }
            .accessibilityLabel(Loc.get("Viz_Queue"))
            .coachTarget(.playerQueue)
            .opacity(player.queue.isEmpty ? 0.35 : 1)
            .disabled(player.queue.isEmpty)

            Menu {
                if let onFile {
                    Button { pull.putAway(); onFile() } label: {
                        Label(Loc.get("Playlists_AddToPlaylist"), systemImage: "text.badge.plus")
                    }
                }
                if let onAlbum {
                    Button { pull.putAway(); onAlbum() } label: {
                        Label(Loc.get("AlbumMenu_AlbumPage"), systemImage: "square.stack")
                    }
                }
                if let onArtist {
                    Button { pull.putAway(); onArtist() } label: {
                        Label(Loc.get("Rpm_NowPlaying_ArtistPage"), systemImage: "music.mic")
                    }
                }

                // The song or the station playing, recommended on the reader's page.
                if let recommend = holds?.recommend, let item = playingItem {
                    Button { pull.putAway(); recommend(item) } label: {
                        Label(Loc.get("Rpm_Profile_Recommend"), systemImage: "megaphone")
                    }
                }

                sleepTimerItem
            } label: {
                Text(Glyph.more)
                    .font(RPMFont.icon(16 * s))
                    .foregroundStyle(RPMInk.white(0x99 / 255))
                    .frame(width: 40 * s, height: 40 * s)
                    .contentShape(Rectangle())
            }
            .coachTarget(.playerMenu)
            // The sleep timer is in the menu whenever anything is playing, including a station.
            .opacity(player.isOver ? 0.35 : 1)
            .disabled(player.isOver)
        }
        .rpmGlassGroup()
        .frame(maxWidth: .infinity)
    }

    /// The sleep timer in the menu: the options while it is off, and the drawer with the time left
    /// while it runs.
    ///
    /// The time left is not shown in the menu. It changes every second, and a menu whose contents
    /// change is rebuilt by the system each time, which makes an open menu flicker (see
    /// `PlayerNeedle`).
    @ViewBuilder
    private var sleepTimerItem: some View {
        if player.sleepTimer.isOn {
            Button { showingSleepTimer = true } label: {
                Label(Loc.get("Rpm_Sleep_Title"), systemImage: "moon.zzz.fill")
            }
        } else {
            Menu {
                ForEach(SleepTimer.durations, id: \.self) { wait in
                    Button(SleepWords.after(wait)) { setSleepTimer(.after(wait)) }
                }

                // A station has no end of song to wait for.
                if !player.onTheRadio {
                    Button(Loc.get("Rpm_Sleep_EndOfSong")) { setSleepTimer(.endOfTrack) }
                }
            } label: {
                Label(Loc.get("Rpm_Sleep_Title"), systemImage: "moon.zzz")
            }
        }
    }

    private func setSleepTimer(_ choice: SleepTimer.Choice) {
        Haptics.pick()

        // A drawer that was requested for an earlier timer, which has since ended, must not be
        // shown for this new timer.
        showingSleepTimer = false
        player.setSleepTimer(choice)
    }

    private func small(_ glyph: String, scale s: CGFloat,
                       _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Text(glyph)
                .font(RPMFont.icon(16 * s))
                .foregroundStyle(RPMInk.white(0x99 / 255))
                .frame(width: 40 * s, height: 40 * s)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func key(_ glyph: String, _ size: CGFloat, edge: CGFloat,
                     _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Text(glyph)
                .font(RPMFont.icon(size))
                .foregroundStyle(RPMInk.white(0xB8 / 255))
                .frame(width: edge, height: edge)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// The position of the cover's bottom edge, passed up from the layout to the room drawn behind it.
///
/// It is a preference and not a write from inside a `GeometryReader`, because the cover's box is
/// known during layout, and SwiftUI does not allow state changes there.
///
/// **"The last value wins" is not the same as "the last value that was set wins".** SwiftUI
/// combines every sibling subtree, whether or not it set this key, and a subtree that set nothing
/// contributes ``defaultValue``. With a plain `value = nextValue()`, the controls below the cover
/// would overwrite the cover's value with zero on every pass. The foot would always be zero,
/// which sets ``RoomView/foot`` to one, and then the room would light its whole area. There is
/// only one cover and it is never at the very top of the sheet, so the one value that is not the
/// default is the one that came from the cover.
private struct SleeveFoot: PreferenceKey {
    static let defaultValue: Double = 0

    static func reduce(value: inout Double, nextValue: () -> Double) {
        let next = nextValue()
        if next != defaultValue { value = next }
    }
}

/// Lets a debug script open screens that would otherwise need a finger.
enum Harness {
    static let opensLyrics: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["RPM_OPEN_LYRICS"] != nil
        #else
        return false
        #endif
    }()
}
