import SwiftUI
import PhotosUI
import UIKit
import RPMKit

/// A part of the reader's page that can be changed, drawn as one card (``ProfileEditCards``).
public enum ProfileEditPart: CaseIterable, Sendable {
    case username, name, bio, photo, banner, background, badges
}

/// The cards that change the reader's page, one under the other, always in the order of ``ProfileEditPart``: the
/// username, the display name, the description, the profile photo, the banner, the background and the badge. The edit
/// page (``EditPage``) shows all of them; the profile setup (``ProfileSetup``) shows a few on each step. Both keep what
/// is changed in the same ``ProfileEdit``.
///
/// A photo or a banner picked from the library is made ready here; when it cannot be, `pictureFailed` is set, and the
/// page that holds the cards says so.
struct ProfileEditCards: View {
    @Bindable private var edit: ProfileEdit
    private let profile: RPMProfile?
    private let photo: URL?
    private let banner: URL?
    private let playingPhoto: URL?
    private let unlocked: [String]
    private let checkUsername: (String) async -> RPMNameAvailability?
    private let parts: [ProfileEditPart]
    @Binding private var pictureFailed: Bool

    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var pickingFor: PickedFor = .photo

    private enum PickedFor { case photo, banner }

    /// - Parameters:
    ///   - photo: the reader's photo now; ``ProfileEdit/photo`` takes its place once one is picked.
    ///   - banner: the reader's banner photo now.
    ///   - playingPhoto: the photo of the artist playing now, for the banner card; nil when nothing plays.
    ///   - unlocked: the badge ids unlocked, from the server and from this phone's own count.
    ///   - checkUsername: asks the server whether a username can be taken; nil when it could not be asked.
    ///   - parts: the cards to show.
    init(edit: ProfileEdit, profile: RPMProfile?, photo: URL?, banner: URL?, playingPhoto: URL?,
         unlocked: [String], checkUsername: @escaping (String) async -> RPMNameAvailability?,
         parts: [ProfileEditPart], pictureFailed: Binding<Bool>) {
        self.edit = edit
        self.profile = profile
        self.photo = photo
        self.banner = banner
        self.playingPhoto = playingPhoto
        self.unlocked = unlocked
        self.checkUsername = checkUsername
        self.parts = parts
        self._pictureFailed = pictureFailed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if parts.contains(.username) { usernameCard }
            if parts.contains(.name) { nameCard }
            if parts.contains(.bio) { bioCard }
            if parts.contains(.photo) { photoCard }
            if parts.contains(.banner) { bannerCard }
            if parts.contains(.background) { backgroundCard }
            if parts.contains(.badges) { badgesCard }
        }
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            let target = pickingFor
            picked = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                let ready = data.flatMap { target == .photo ? PicturePrep.avatar($0) : PicturePrep.banner($0) }
                pictureFailed = ready == nil
                guard let ready else { return }
                switch target {
                case .photo:
                    edit.photo = ready
                    edit.dropPhoto = false
                case .banner:
                    edit.banner = ready
                    edit.dropBanner = false
                    edit.follows = false
                }
            }
        }
    }

    private func pick(_ target: PickedFor) {
        pickingFor = target
        picking = true
    }

    /// One part of the page to change, as the settings draw theirs: a rounded card with its name at the top.
    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).rpmKicker()
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(RPMInk.white(0x12 / 255)) }
    }

    private func smallKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(RPMGlassButton(.ghost, radius: 16, height: 34, stretches: false, inset: 18, size: 13))
    }

    /// The @username. It is chosen once: until then it is a field with "@" in front, checked with the server a
    /// moment after typing stops; after that it is shown with a lock.
    private var usernameCard: some View {
        card(Loc.get("Profile_Username")) {
            if !edit.usernameAtStart.isEmpty {
                HStack(spacing: 10) {
                    Text(Glyph.lock)
                        .font(RPMFont.icon(13))
                        .foregroundStyle(RPMInk.white(0x99 / 255))
                    Text("@" + edit.usernameAtStart)
                        .font(RPMFont.display(17))
                        .foregroundStyle(.white)
                }
                note(Loc.get("Profile_UsernameLocked"))
            } else {
                HStack(spacing: 2) {
                    Text("@")
                        .font(RPMFont.display(17))
                        .foregroundStyle(RPMInk.white(0x99 / 255))
                    TextField("", text: $edit.username)
                        .font(RPMFont.display(17))
                        .foregroundStyle(.white)
                        .tint(.white)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        // Only what a username can hold is kept: lower case, a-z, 0-9, "_" and ".", at most 15.
                        .onChange(of: edit.username) { _, typed in
                            let kept = RPMUsername.typed(typed)
                            if kept != typed { edit.username = kept }
                        }
                }
                .padding(12)
                .background { well }
                // Asked again each time the name changes; a change while waiting cancels the wait.
                .task(id: edit.normalUsername) { await check(edit.normalUsername) }

                usernameSaid
                note(Loc.get("Profile_UsernameForGood"))
            }
        }
    }

    /// The line under the username field: the rules, or what the server said of the name typed.
    private var usernameSaid: some View {
        let name = edit.normalUsername
        let said: String
        let colour: Color
        switch edit.usernameCheck {
        case .unchecked, .unknown:
            said = Loc.get("Profile_UsernameRules")
            colour = RPMInk.white(0x88 / 255)
        case .invalid:
            said = Loc.get("Profile_UsernameRules")
            colour = RPMInk.red
        case .checking:
            said = Loc.get("Profile_UsernameChecking")
            colour = RPMInk.white(0x88 / 255)
        case .free:
            said = Loc.get("Profile_UsernameFree", name)
            colour = RPMInk.developer
        case .taken:
            said = Loc.get("Profile_UsernameTaken", name)
            colour = RPMInk.red
        case .offensive:
            said = Loc.get("Profile_NameNotAllowed")
            colour = RPMInk.red
        }
        return Text(said)
            .font(RPMFont.display(13))
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Checks a username typed: at once when it cannot be one, otherwise with the server once typing has stopped
    /// for a moment.
    private func check(_ name: String) async {
        if name.isEmpty {
            edit.usernameCheck = .unchecked
            return
        }
        guard RPMUsername.isValid(name) else {
            edit.usernameCheck = .invalid
            return
        }
        edit.usernameCheck = .checking
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        let said = await checkUsername(name)
        guard !Task.isCancelled else { return }
        edit.usernameCheck = RPMUsernameCheck(said)
    }

    /// The display name. It can be changed once every two weeks; while it cannot, the field is shown greyed and
    /// says when it can.
    private var nameCard: some View {
        let locked = edit.nameLocked
        return card(Loc.get("Profile_DisplayName")) {
            TextField("", text: $edit.name)
                .font(RPMFont.display(17))
                .foregroundStyle(locked ? RPMInk.white(0x99 / 255) : .white)
                .tint(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(locked)
                .padding(12)
                .background { well }
                .onChange(of: edit.name) { _, typed in
                    if typed.count > 40 { edit.name = String(typed.prefix(40)) }
                }

            note(locked ? Loc.get("Profile_NameNextChange", nextChange) : Loc.get("Profile_NameEvery"))
        }
    }

    /// The description: a few lines about the reader, shown on their page under the badges. What is typed beyond
    /// ``RPMBio/most`` characters or ``RPMBio/lines`` lines is cut. The count under the field is counted as the
    /// server counts it.
    private var bioCard: some View {
        card(Loc.get("Profile_Bio")) {
            TextField("", text: $edit.bio,
                      prompt: Text(Loc.get("Profile_BioPrompt"))
                          .foregroundStyle(RPMInk.white(0x66 / 255)),
                      axis: .vertical)
                .lineLimit(3...6)
                .font(RPMFont.display(15))
                .foregroundStyle(.white)
                .tint(.white)
                .padding(12)
                .background { well }
                .onChange(of: edit.bio) { _, typed in
                    let kept = RPMBio.typed(typed)
                    if kept != typed { edit.bio = kept }
                }

            note(Loc.get("Profile_BioCount", RPMBio.count(edit.bio)))
        }
    }

    /// The day the display name can be changed again, in the long date format.
    private var nextChange: String {
        Date(timeIntervalSince1970: Double(edit.nameNextChangeAt) / 1000).formatted(date: .long, time: .omitted)
    }

    /// The rounded well a field sits in.
    private var well: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return shape.fill(RPMInk.white(0x14 / 255))
            .overlay { shape.strokeBorder(RPMInk.glassEdge, lineWidth: 1) }
    }

    /// A quiet line under a field.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(RPMFont.display(12))
            .foregroundStyle(RPMInk.white(0x88 / 255))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var photoCard: some View {
        let hasPhoto = edit.photo != nil || (!edit.dropPhoto && profile?.hasAvatar == true)
        return card(Loc.get("Rpm_Profile_PhotoTitle")) {
            HStack(spacing: 16) {
                ZStack {
                    if let data = edit.photo, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(Circle())
                    } else {
                        PersonPicture(edit.dropPhoto ? nil : photo, name: profile?.displayName ?? "", size: 72)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    smallKey(Loc.get("Rpm_Profile_BannerPhoto")) { pick(.photo) }
                    if hasPhoto {
                        smallKey(Loc.get("Rpm_Profile_RemovePhoto")) {
                            edit.photo = nil
                            edit.dropPhoto = true
                        }
                    }
                }
            }
        }
    }

    private var bannerCard: some View {
        let own: URL? = edit.dropBanner ? nil : banner
        let hasOwn = edit.banner != nil || own != nil
        let frame = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return card(Loc.get("Rpm_Profile_BannerTitle")) {
            // The pictures are an overlay on the well, so the well alone sets the size. A filled
            // picture reports its scaled size, and a wide photo would make the card wider than the
            // screen.
            frame.fill(RPMInk.white(0x10 / 255))
                .frame(height: 96)
                .overlay {
                    ZStack {
                        Text(Glyph.record).font(RPMFont.icon(22)).foregroundStyle(RPMInk.white(0x33 / 255))
                        if edit.follows {
                            if let playingPhoto {
                                RemotePicture(playingPhoto) { $0.resizable().scaledToFill() }
                            }
                        } else if let data = edit.banner, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else if let own {
                            RemotePicture(own) { $0.resizable().scaledToFill() }
                        }
                    }
                }
                .clipShape(frame)
            .overlay { frame.strokeBorder(RPMInk.white(0x1A / 255), lineWidth: 1) }

            choice(Loc.get("Rpm_Profile_BannerPlaying"), picked: edit.follows) { edit.follows = true }
            choice(Loc.get("Rpm_Profile_BannerOwn"), picked: !edit.follows) { edit.follows = false }

            if !edit.follows {
                HStack(spacing: 10) {
                    smallKey(Loc.get("Rpm_Profile_BannerPhoto")) { pick(.banner) }
                    if hasOwn {
                        smallKey(Loc.get("Rpm_Profile_RemoveBanner")) {
                            edit.banner = nil
                            edit.dropBanner = true
                        }
                    }
                }
            }
        }
    }

    /// A choice of one among several: a round mark, filled when it is the one chosen, and its name.
    private func choice(_ title: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().strokeBorder(RPMInk.white(picked ? 0xF2 / 255 : 0x55 / 255), lineWidth: 2)
                    if picked { Circle().fill(.white).frame(width: 10, height: 10) }
                }
                .frame(width: 20, height: 20)
                Text(title)
                    .font(RPMFont.display(15))
                    .foregroundStyle(RPMInk.white(picked ? 1 : 0xBB / 255))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// What the page is drawn on: one of the app's backgrounds, or a solid colour. The gold background is a
    /// supporter's.
    private var backgroundCard: some View {
        card(Loc.get("Settings_Background")) {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Backdrop.Choice.allCases.filter { $0 != .gold || profile?.supporter == true }, id: \.self) { choice in
                        tile(choice)
                    }
                }
            }
            .scrollIndicators(.hidden)

            Text(Loc.get("Rpm_Profile_Colours")).rpmKicker()

            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(EditPage.colours, id: \.self) { value in
                        let picked = edit.ground == .colour(value)
                        Button { edit.ground = .colour(value) } label: {
                            Circle()
                                .fill(Color(rgb: value))
                                .frame(width: 40, height: 40)
                                .overlay {
                                    Circle().strokeBorder(RPMInk.white(picked ? 0xF2 / 255 : 0x44 / 255),
                                                          lineWidth: picked ? 3 : 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func tile(_ choice: Backdrop.Choice) -> some View {
        let ground: RPMPageGround = choice == .standard ? .standard : .backdrop(choice.rawValue)
        let picked = ground == edit.ground
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button { edit.ground = ground } label: {
            VStack(spacing: 6) {
                BackdropTile(choice: choice, width: 62, height: 116)
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(RPMInk.white(picked ? 0xF2 / 255 : 0x33 / 255), lineWidth: picked ? 2 : 1)
                    }

                Text(Loc.get(choice.nameKey))
                    .font(RPMFont.display(11))
                    .foregroundStyle(RPMInk.white(picked ? 1 : 0x99 / 255))
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Loc.get(choice.nameKey))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The badge under the name and its colour: every badge unlocked to choose from, side by side, and the ones
    /// still to unlock with what unlocks them, greyed, as achievements.
    private var badgesCard: some View {
        let held = Set(unlocked)
        let open = RPMProfileBadges.all.filter { held.contains($0.id) }
        let closed = RPMProfileBadges.all.filter { !held.contains($0.id) }

        return card(Loc.get("Rpm_Badges_Title")) {
            Text(Loc.get("Rpm_Badges_Colour")).rpmKicker()
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(RPMProfileBadges.colours, id: \.self) { value in
                        let wire = RPMProfileBadges.wire(value)
                        let picked = RPMProfileBadges.colour(edit.colour) == value
                        Button { edit.colour = wire } label: {
                            Circle()
                                .fill(Color(rgb: value))
                                .frame(width: 34, height: 34)
                                .overlay {
                                    Circle().strokeBorder(RPMInk.white(picked ? 0xF2 / 255 : 0x44 / 255),
                                                          lineWidth: picked ? 3 : 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)

            Text(Loc.get("Rpm_Badges_Unlocked")).rpmKicker().padding(.top, 4)

            // The badges unlocked side by side, as many on a line as fit. The one shown has a white ring.
            FlowRow(spacing: 8, lineSpacing: 10) {
                noBadge(picked: edit.badge.isEmpty)
                ForEach(open) { badge in
                    let picked = badge.id == edit.badge
                    Button { edit.badge = badge.id } label: {
                        BadgePill(badge: badge, colour: edit.colour)
                            .padding(3)
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(picked ? Color.white : .clear, lineWidth: 2)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(picked ? .isSelected : [])
                }
            }

            if !closed.isEmpty {
                Text(Loc.get("Rpm_Badges_Locked")).rpmKicker().padding(.top, 4)
                ForEach(closed) { badge in
                    VStack(alignment: .leading, spacing: 6) {
                        BadgePill(badge: badge, colour: "#555555").opacity(0.35)
                        Text(badge.need)
                            .font(RPMFont.display(12))
                            .foregroundStyle(RPMInk.white(0x88 / 255))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RPMInk.white(0x0C / 255)) }
                }
            }
        }
    }

    /// "No badge", as a chip among the badges: the choice to show none.
    private func noBadge(picked: Bool) -> some View {
        Button { edit.badge = "" } label: {
            Text(Loc.get("Rpm_Badges_NoBadge"))
                .font(RPMFont.display(14))
                .foregroundStyle(RPMInk.white(0xCC / 255))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(RPMInk.white(picked ? 1 : 0x44 / 255), lineWidth: picked ? 2 : 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
