import SwiftUI
import PhotosUI
import UIKit
import Observation
import RPMKit

/// What the reader has changed on the edit page and not saved yet, beside what the page showed when it opened.
/// Nothing reaches the server until the app saves it. It is the Android app's `PageEdit`.
@MainActor
@Observable
public final class ProfileEdit {
    public let nameAtStart: String
    public var name: String

    /// When the display name may be changed again, in milliseconds; 0 when it may be changed now. See
    /// ``RPMProfile/nameNextChangeAt``.
    public let nameNextChangeAt: Int64

    /// The username as it was. Once it is set it never changes, and the page shows it with a lock instead of a field.
    public let usernameAtStart: String

    /// What is typed in the username field, without the "@". Only used while ``usernameAtStart`` is empty.
    public var username = ""

    /// What the server said of ``username`` while it was typed.
    public var usernameCheck: RPMUsernameCheck = .unchecked

    /// The description as it was (``RPMProfile/bio``), as the server keeps it.
    public let bioAtStart: String

    /// What is typed in the description field. The field keeps it within ``RPMBio/most`` characters and
    /// ``RPMBio/lines`` lines (``RPMBio/typed(_:)``).
    public var bio: String

    /// A new photo, ready to send; nil to keep the one there is.
    public var photo: Data?
    public var dropPhoto = false

    /// A new banner photo, ready to send; nil to keep the one there is.
    public var banner: Data?
    public var dropBanner = false

    /// Whether the banner is the playing artist's photo.
    public let followsAtStart: Bool
    public var follows: Bool

    public let groundAtStart: RPMPageGround
    public var ground: RPMPageGround

    public let badgeAtStart: String
    public var badge: String
    public let colourAtStart: String
    public var colour: String

    /// - Parameter isSample: the page shows the sample, where the banner is the playing artist's unless a photo was
    ///   chosen, as the page itself decides it.
    public init(profile: RPMProfile?, isSample: Bool) {
        nameAtStart = profile?.displayName ?? ""
        name = nameAtStart
        nameNextChangeAt = profile?.nameNextChangeAt ?? 0
        usernameAtStart = profile?.username ?? ""
        bioAtStart = profile?.bio ?? ""
        bio = bioAtStart
        followsAtStart = profile?.bannerFollowsListening == true || (isSample && profile?.bannerSource != "photo")
        follows = followsAtStart
        groundAtStart = RPMPageGround(wire: profile?.pageGround ?? "")
        ground = groundAtStart
        badgeAtStart = profile?.badge ?? ""
        badge = badgeAtStart
        colourAtStart = profile?.badgeColour ?? ""
        colour = colourAtStart
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The server takes a display name of 2 to 40 characters. The name there already always stands.
    public var nameValid: Bool { trimmedName == nameAtStart || (2...40).contains(trimmedName.count) }

    /// The display name was changed less than two weeks ago, and stays as it is until ``nameNextChangeAt``.
    public var nameLocked: Bool { nameNextChangeAt > Int64(Date().timeIntervalSince1970 * 1000) }

    /// The username typed, as it would be sent (``RPMUsername/normal(_:)``).
    public var normalUsername: String { RPMUsername.normal(username) }

    /// A username is typed that can be taken, or that could not be checked: the save then decides.
    public var usernameReady: Bool { RPMUsername.isValid(normalUsername) && usernameCheck.takeable }

    /// The username lets the profile setup go on from its name step: it is set already, or what is typed is ready.
    /// Unlike on the edit page, it is not optional there.
    public var usernameChosen: Bool { !usernameAtStart.isEmpty || usernameReady }

    /// The username does not stop the save: it is set already, nothing is typed (it is optional here), or what is
    /// typed is ready.
    public var usernameOk: Bool { !usernameAtStart.isEmpty || normalUsername.isEmpty || usernameReady }

    /// The description typed, as the server would keep it (``RPMBio/clean(_:)``). Spaces or blank lines added at the
    /// end are no change.
    public var cleanBio: String { RPMBio.clean(bio) ?? bio }

    /// The description is to be saved: it differs from the one there was.
    public var bioChanged: Bool { cleanBio != bioAtStart }

    public var changed: Bool {
        let names = trimmedName != nameAtStart || (usernameAtStart.isEmpty && !normalUsername.isEmpty)
        let pictures = photo != nil || dropPhoto || banner != nil || dropBanner
        let look = follows != followsAtStart || ground != groundAtStart || badge != badgeAtStart || colour != colourAtStart
        return names || bioChanged || pictures || look
    }
}

/// The reader's own page, to change: every part of it is a card on this one screen, one under the other: the
/// username, the display name, the description, the profile photo, the banner, the background and the badge. Save at
/// the foot sends every change at once. The background behind the cards is the one chosen, so a choice can be seen.
/// It is the Android app's `EditPage`.
///
/// Closing with changes not saved asks first: apply them, or discard them.
public struct EditPage: View {
    @Bindable private var edit: ProfileEdit
    private let profile: RPMProfile?
    private let photo: URL?
    private let banner: URL?
    private let playingPhoto: URL?
    private let unlocked: [String]
    private let trouble: String?
    private let saving: Bool
    private let checkUsername: (String) async -> RPMNameAvailability?
    private let onSave: () -> Void
    private let onClose: () -> Void

    @State private var asking = false
    @State private var pictureFailed = false

    /// - Parameters:
    ///   - photo: the reader's photo now; ``ProfileEdit/photo`` takes its place once one is picked.
    ///   - banner: the reader's banner photo now.
    ///   - playingPhoto: the photo of the artist playing now, for the banner card; nil when nothing plays.
    ///   - unlocked: the badge ids unlocked, from the server and from this phone's own count.
    ///   - checkUsername: asks the server whether a username can be taken; nil when it could not be asked.
    ///   - onSave: sends the changes; the caller closes the page once they are saved.
    ///   - onClose: closes the page, the changes left unsaved.
    public init(edit: ProfileEdit, profile: RPMProfile?, photo: URL?, banner: URL?, playingPhoto: URL?,
                unlocked: [String], trouble: String?, saving: Bool,
                checkUsername: @escaping (String) async -> RPMNameAvailability? = { _ in nil },
                onSave: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.edit = edit
        self.profile = profile
        self.photo = photo
        self.banner = banner
        self.playingPhoto = playingPhoto
        self.unlocked = unlocked
        self.trouble = trouble
        self.saving = saving
        self.checkUsername = checkUsername
        self.onSave = onSave
        self.onClose = onClose
    }

    /// The solid colours a page can be drawn on, darkest last. The Android app's `PAGE_COLOURS` holds the same
    /// values, in the same order; change both.
    static let colours: [UInt32] = [
        0x2A0A5E, 0x0B1E4A, 0x0E4B4F, 0x14402A,
        0x4F1028, 0x5A2A0C, 0x2A2F38, 0x0A0A0A,
    ]

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                PageTitle(Loc.get("Rpm_Profile_EditPage"))
                Spacer()
                CloseKey(action: close)
            }
            .padding(.leading, RPMLayout.margin)
            .padding(.trailing, 8)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ProfileEditCards(edit: edit, profile: profile, photo: photo, banner: banner,
                                     playingPhoto: playingPhoto, unlocked: unlocked, checkUsername: checkUsername,
                                     parts: ProfileEditPart.allCases, pictureFailed: $pictureFailed)

                    if let said = pictureFailed ? Loc.get("Rpm_Profile_PictureFailed") : trouble {
                        Text(said)
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.red)
                    }

                    // Save stands under every setting, as the last thing on the page.
                    Button(action: onSave) {
                        if saving { ProgressView().tint(.white) } else { Text(Loc.get("Rpm_Profile_Save")) }
                    }
                    .buttonStyle(RPMGlassButton(.primary, radius: 14, height: 48, stretches: true, inset: 16, size: 16))
                    .disabled(!edit.changed || !edit.nameValid || !edit.usernameOk || saving)
                }
                .padding(.horizontal, RPMLayout.margin)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        // On a phone on its side the content keeps to a column in the middle, and the ground still
        // fills the screen. See ``SwiftUI/View/sheetColumn()``.
        .sheetColumn()
        .background { PageGroundView(wire: edit.ground.wire) }
        .alert(Loc.get("Rpm_Profile_UnsavedTitle"), isPresented: $asking) {
            Button(Loc.get("Rpm_Profile_Discard"), role: .destructive, action: onClose)
            // A name the server would refuse stays on the page, to be put right first.
            Button(Loc.get("Rpm_Profile_ApplyChanges")) { if edit.nameValid && edit.usernameOk { onSave() } }
        }
    }

    private func close() {
        if edit.changed { asking = true } else { onClose() }
    }
}
