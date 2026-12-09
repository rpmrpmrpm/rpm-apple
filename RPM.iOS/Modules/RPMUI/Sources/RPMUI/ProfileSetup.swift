import SwiftUI
import RPMKit
import RPMDesign

/// How a save from the profile setup went (``ProfileSetup``).
public enum SetupSave {
    /// Everything changed was saved. The profile as it reads now, so the next change is measured against what was
    /// saved; nil when it could not be read again.
    case saved(RPMProfile?)

    /// The save failed, and the words say why (the page's own trouble line shows them too). A username taken in the
    /// meantime, or a name the server refused, sends the setup back to the name step.
    case failed(String?)
}

/// The profile setup, opened from the last page of the Feed tab's introduction: the edit page's cards
/// (``ProfileEditCards``) one step at a time, with the welcome's "Step 2 of 5", its dots and its key that goes on
/// (``ProfileSetupStep``). It is the Android app's `ProfileSetup`.
///
/// 1. **Name**: the @username, chosen once and checked with the server as it is typed, the display name and the
///    description. The key that goes on waits for a username that is free (or could not be checked) and a display
///    name the server takes.
/// 2. **Pictures**: the profile photo and the banner.
/// 3. **Badge**: the badge under the name and its colour.
/// 4. **Background**: what the page is drawn on. Every step stands on the background chosen, so a choice shows at
///    once.
/// 5. **Online**: one switch for the dot beside the name that shows when the reader is online. Off unless it is on
///    already; going on with it changed saves it (`PUT profile/presence-sharing`).
/// 6. **First post**: the post box without its own Post key, and three first words to start from (``SetupIdeas``).
///    The key at the foot posts and ends the setup; Skip for now ends it without posting.
///
/// Going on from the background saves the steps before it (the edit page's save), so the first post goes out under
/// the new name; a username or a name the server refuses goes back to the first step. A first post the server finds
/// may offend asks first, as on the reader's own page. Closing with changes not saved asks first, as the edit page
/// does.
public struct ProfileSetup: View {
    private let profile: RPMProfile?
    private let readTrouble: String?
    private let isSample: Bool
    private let photo: URL?
    private let banner: URL?
    private let unlocked: [String]
    private let trouble: String?
    private let saving: Bool
    private let sending: Bool
    @Binding private var draft: String
    @Binding private var withSong: Bool
    private let playing: RPMSong?
    private let artistPhoto: @MainActor (_ artist: String, _ album: String) async -> URL?
    private let checkUsername: (String) async -> RPMNameAvailability?
    private let save: @MainActor (ProfileEdit) async -> SetupSave
    private let post: @MainActor (_ ask: Bool) async -> PostResult
    private let sharesPresence: Bool
    private let setSharesPresence: @MainActor (Bool) async -> Void
    private let onClearTrouble: () -> Void
    private let onDone: (_ finished: Bool) -> Void

    /// What is changed and not saved yet. Made once the reader's page is read, and made again after each save.
    @State private var edit: ProfileEdit?
    @State private var step: ProfileSetupStep = .name
    @State private var asking = false
    @State private var pictureFailed = false

    /// The first post, found to be one that may offend, waiting on the writer.
    @State private var offending = false

    /// A photo of the artist the reader is playing, for a banner that follows what they play.
    @State private var playingPhoto: URL?

    /// The online step's switch, and what it was when the step was shown: it is saved only when it changed.
    @State private var online = false
    @State private var onlineAtStart = false
    @State private var savingOnline = false

    /// - Parameters:
    ///   - profile: the reader's own profile; nil while it is read. ``readTrouble`` says why it could not be.
    ///   - isSample: the page shows the sample, as the edit page is told.
    ///   - unlocked: the badge ids unlocked, from the server and from this phone's own count.
    ///   - trouble: why the last save or post failed, from the reader's page.
    ///   - saving: a save is on its way; sending: the first post is.
    ///   - draft: the post box's words, the same draft as the Feed tab's box and the reader's own page.
    ///   - playing: the song on this phone now, for the post box's switch.
    ///   - artistPhoto: finds a photo of an artist (and the record playing), for the banner card.
    ///   - save: saves what was changed (the edit page's save).
    ///   - post: posts the draft; with `ask`, a post the server finds may offend is held back.
    ///   - sharesPresence: whether the reader shows when they are online now, for the online step's switch.
    ///   - setSharesPresence: saves the online step's switch, when it was changed.
    ///   - onClearTrouble: forgets ``trouble``, as a step is left.
    ///   - onDone: ends the setup; true when it was gone through to the end, false when it was closed early.
    public init(profile: RPMProfile?, readTrouble: String?, isSample: Bool, photo: URL?, banner: URL?,
                unlocked: [String], trouble: String?, saving: Bool, sending: Bool,
                draft: Binding<String>, withSong: Binding<Bool>, playing: RPMSong?,
                artistPhoto: @escaping @MainActor (_ artist: String, _ album: String) async -> URL?,
                checkUsername: @escaping (String) async -> RPMNameAvailability?,
                save: @escaping @MainActor (ProfileEdit) async -> SetupSave,
                post: @escaping @MainActor (_ ask: Bool) async -> PostResult,
                sharesPresence: Bool = false,
                setSharesPresence: @escaping @MainActor (Bool) async -> Void = { _ in },
                onClearTrouble: @escaping () -> Void,
                onDone: @escaping (_ finished: Bool) -> Void) {
        self.profile = profile
        self.readTrouble = readTrouble
        self.isSample = isSample
        self.photo = photo
        self.banner = banner
        self.unlocked = unlocked
        self.trouble = trouble
        self.saving = saving
        self.sending = sending
        self._draft = draft
        self._withSong = withSong
        self.playing = playing
        self.artistPhoto = artistPhoto
        self.checkUsername = checkUsername
        self.save = save
        self.post = post
        self.sharesPresence = sharesPresence
        self.setSharesPresence = setSharesPresence
        self.onClearTrouble = onClearTrouble
        self.onDone = onDone
    }

    public var body: some View {
        ZStack {
            if let edit, profile != nil {
                steps(edit)
            } else {
                waiting
            }
        }
        .background(Color.black.ignoresSafeArea())
        // Every touch stops here: the app under the setup is not in play.
        .contentShape(Rectangle())
        .task(id: profile?.userId) {
            if edit == nil, let profile { edit = ProfileEdit(profile: profile, isSample: isSample) }
        }
        .task(id: profile?.listening?.artist) {
            guard let listening = profile?.listening else { playingPhoto = nil; return }
            playingPhoto = await artistPhoto(listening.artist, listening.album)
        }
    }

    // ── while the page is read ──

    /// The wheel, or why the reader's page could not be read, and the cross to leave.
    private var waiting: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                CloseKey { onDone(false) }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)

            Spacer()
            if let readTrouble {
                Text(readTrouble)
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0x88 / 255))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
            } else {
                ProgressView().tint(.white)
            }
            Spacer()
        }
    }

    // ── the steps ──

    private func steps(_ edit: ProfileEdit) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(Loc.get("Wizard_StepOf", step.number, ProfileSetupStep.count).uppercased())
                    .rpmKicker()
                Spacer()
                CloseKey { close(edit) }
            }
            .padding(.leading, 24)
            .padding(.trailing, 8)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Loc.get(step.titleKey))
                        .font(RPMFont.displayBold(28))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(Loc.get(step.bodyKey))
                        .font(RPMFont.display(14))
                        .lineSpacing(3)
                        .foregroundStyle(RPMInk.white(0xC4 / 255))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)

                    content(edit)

                    if let said = pictureFailed ? Loc.get("Rpm_Profile_PictureFailed") : trouble {
                        Text(said)
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .padding(.bottom, 16)
                .id(step)
                .transition(.opacity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)

            foot(edit)
        }
        // On a phone on its side the content keeps to a column in the middle, and the ground still
        // fills the screen. See ``SwiftUI/View/sheetColumn()``.
        .sheetColumn()
        .background { PageGroundView(wire: edit.ground.wire) }
        .alert(Loc.get("Rpm_Profile_UnsavedTitle"), isPresented: $asking) {
            Button(Loc.get("Rpm_Profile_Discard"), role: .destructive) { onDone(false) }
            Button(Loc.get("Rpm_Profile_ApplyChanges")) {
                // A name the server would refuse stays on its step, to be put right first.
                if edit.nameValid && edit.usernameOk {
                    Task {
                        if case .saved = await saveChanges(edit) { onDone(false) }
                    }
                } else {
                    go(to: .name)
                }
            }
        }
        // A first post that may offend: post it anyway, or go back and change it.
        .confirmationDialog(Loc.get("Feed_MayOffendTitle"), isPresented: $offending, titleVisibility: .visible) {
            Button(Loc.get("Feed_PostAnyway"), role: .destructive) {
                Task {
                    if await post(false) == .posted { onDone(true) }
                }
            }
            Button(Loc.get("Feed_EditPost"), role: .cancel) {}
        } message: {
            Text(Loc.get("Feed_MayOffendBody"))
        }
    }

    /// The step's own cards: the edit page's, a few at a time, or on the last step the post box and the ideas.
    @ViewBuilder
    private func content(_ edit: ProfileEdit) -> some View {
        switch step {
        case .name: cards(edit, [.username, .name, .bio])
        case .pictures: cards(edit, [.photo, .banner])
        case .badge: cards(edit, [.badges])
        case .background: cards(edit, [.background])
        case .online: onlineSwitch
        case .post: firstPost
        }
    }

    private func cards(_ edit: ProfileEdit, _ parts: [ProfileEditPart]) -> some View {
        ProfileEditCards(edit: edit, profile: profile, photo: photo, banner: banner, playingPhoto: playingPhoto,
                         unlocked: unlocked, checkUsername: checkUsername, parts: parts,
                         pictureFailed: $pictureFailed)
    }

    /// The online step: one switch in a card, as the edit page's cards are drawn.
    private var onlineSwitch: some View {
        Toggle(isOn: $online) {
            Text(Loc.get("Rpm_Settings_ShowOnline"))
                .font(RPMFont.display(15))
                .foregroundStyle(.white)
        }
        .rpmControlTint()
        .onChange(of: online) { _, _ in Haptics.pick() }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(RPMInk.white(0x12 / 255)) }
    }

    /// The last step: the post box, and the first words to start from. A tap on one puts it in the box.
    private var firstPost: some View {
        VStack(alignment: .leading, spacing: 12) {
            PostBox(draft: $draft, withSong: $withSong, playing: playing, sending: sending, onSend: nil)

            FlowRow(spacing: 8, lineSpacing: 8) {
                ForEach(SetupIdeas.keys, id: \.self) { key in
                    let words = Loc.get(key)
                    let chip = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    Button { draft = words } label: {
                        Text(words.trimmingCharacters(in: .whitespaces))
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.white(0xDD / 255))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background { chip.fill(RPMInk.white(0x14 / 255)) }
                            .overlay { chip.strokeBorder(RPMInk.white(0x2A / 255), lineWidth: 1) }
                            .contentShape(chip)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // ── the foot ──

    /// The dots, lit up to the step showing, and the key that goes on. The name step's key waits for a name the
    /// server takes; the last step's says whether it posts, and has Skip for now under it.
    private func foot(_ edit: ProfileEdit) -> some View {
        let last = step == .post
        let busy = saving || sending || savingOnline
        let label = last ? Loc.get(SetupIdeas.finishKey(draft: draft)) : Loc.get("Wizard_Next")
        let ready = step != .name || (edit.nameValid && edit.usernameChosen)

        return VStack(spacing: 4) {
            HStack(spacing: 10) {
                dots
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button { forward(edit) } label: {
                    HStack(spacing: 8) {
                        if busy {
                            ProgressView().tint(.white).scaleEffect(0.7)
                        }
                        Text(label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(RPMGlassButton(.primary, stretches: false, inset: 22))
                .disabled(busy || !ready)
            }

            if last {
                Button(action: skip) {
                    Text(Loc.get("Wizard_SkipForNow"))
                        .font(RPMFont.display(14))
                        .foregroundStyle(RPMInk.white(0xB3 / 255))
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, last ? 4 : 16)
    }

    private var dots: some View {
        HStack(spacing: 9) {
            ForEach(ProfileSetupStep.allCases, id: \.self) { dot in
                Circle()
                    .fill(dot.rawValue <= step.rawValue ? RPMInk.cyan : RPMInk.white(0x38 / 255))
                    .frame(width: 9, height: 9)
            }
        }
        .accessibilityHidden(true)
    }

    // ── going on ──

    private func go(to next: ProfileSetupStep) {
        // The online switch starts where the reader's switch stands: off, or on when it is on already.
        if next == .online, step != .online {
            online = sharesPresence
            onlineAtStart = sharesPresence
        }
        Haptics.pick()
        withAnimation(.easeInOut(duration: 0.25)) { step = next }
    }

    /// The key at the foot: the next step; from the background, a save first; on the last step, the first post.
    private func forward(_ edit: ProfileEdit) {
        onClearTrouble()
        pictureFailed = false
        let from = step
        if from.saves {
            Task {
                switch await saveChanges(edit) {
                case .saved:
                    if let next = from.next { go(to: next) }
                case .failed(let said):
                    // A username taken in the meantime, or a name refused: back to the step that has it.
                    let names = ProfileSetupStep.nameTroubleKeys.map { Loc.get($0) }
                    if let said, names.contains(said) { go(to: .name) }
                }
            }
        } else if from.savesOnline {
            let chosen = online
            let changed = chosen != onlineAtStart
            Task {
                if changed {
                    savingOnline = true
                    await setSharesPresence(chosen)
                    savingOnline = false
                    onlineAtStart = chosen
                }
                if let next = from.next { go(to: next) }
            }
        } else if from == .post {
            Task {
                if SetupIdeas.isBlank(draft) {
                    onDone(true)
                    return
                }
                switch await post(true) {
                case .posted: onDone(true)
                case .mayOffend: offending = true
                case .failed, .nothing: break
                }
            }
        } else if let next = from.next {
            go(to: next)
        }
    }

    /// Saves what changed. Nothing to save counts as saved.
    private func saveChanges(_ edit: ProfileEdit) async -> SetupSave {
        guard edit.changed else { return .saved(nil) }
        let said = await save(edit)
        if case .saved(let now?) = said { self.edit = ProfileEdit(profile: now, isSample: isSample) }
        return said
    }

    /// Closing with changes not saved asks first. The online switch, changed on its step, is saved as the step is left.
    private func close(_ edit: ProfileEdit) {
        if step.savesOnline, online != onlineAtStart {
            let chosen = online
            onlineAtStart = chosen
            Task { await setSharesPresence(chosen) }
        }
        if edit.changed { asking = true } else { onDone(false) }
    }

    /// Skip for now: ends the setup without posting. An idea tapped and left as it was is not kept: the Feed tab's
    /// post box would hold it after the setup.
    private func skip() {
        draft = SetupIdeas.draftAfterSkip(draft, ideas: SetupIdeas.keys.map { Loc.get($0) })
        onDone(true)
    }
}
