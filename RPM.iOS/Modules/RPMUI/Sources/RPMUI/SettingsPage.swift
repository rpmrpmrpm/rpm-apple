import SwiftUI
import RPMKit
import RPMArt
import RPMAudio
import RPMUpload

/// The parts of the settings page, one tab each in the row under its header.
public enum SettingsSection: String, CaseIterable, Sendable, PageTab {
    /// The languages, the downloads and the cover cache, what happens at startup, and About.
    case general

    /// The app's background, colour and night mode, then the look of the player and the library.
    case appearance

    /// The streaming rates, volume levelling and the equaliser.
    case playback

    /// The account, its cloud storage and its plan.
    case account

    /// Where the section that was open last is saved, so the page opens on it again.
    static let key = "settings.section"

    public var label: String {
        switch self {
        case .general: Loc.get("Rpm_Settings_General")
        case .appearance: Loc.get("Rpm_Settings_Appearance")
        case .playback: Loc.get("Rpm_Profile_Playback")
        case .account: Loc.get("Rpm_Settings_Account")
        }
    }

    var mark: some View {
        Text(glyph).font(RPMFont.icon(14))
    }

    private var glyph: String {
        switch self {
        case .general: Glyph.general
        case .appearance: Glyph.picture
        case .playback: Glyph.speaker
        case .account: Glyph.profile
        }
    }
}

/// The settings tab: the account, and all the app settings that are choices and not records.
///
/// Ported from `RPM.Mobile/Presentation/ProfilePage.xaml`. It is a tab and not a gear button in a
/// corner, because it holds more than settings: how much cloud storage is used, the plan of the
/// account, and the way to sign out. Users look for these, so they should be easy to find.
///
/// It is laid out like the library tab: the title, a row of tabs (``SettingsSection``), and the
/// cards of the chosen section under them. Send feedback is the round key beside the title.
///
/// Every card has the same shape: a glyph and a kicker, then the current value, then the
/// actions.
///
/// One card of the desktop app is not here: sharing is arranged between two computers on one
/// network, and a phone cannot be either of them. It will be added together with the feature it
/// controls.
public struct SettingsPage: View {
    private let name: String
    private let email: String
    private let quota: CloudQuota?
    /// The upload's switches under rpm cloud, or nil while there is no upload (no account).
    private let upload: SettingsUpload?
    private let onWifi: Binding<Int>
    private let onCellular: Binding<Int>

    /// The bit rate that downloads ask for, on any network.
    private let onDownload: Binding<Int>

    /// Whether records are levelled (volume levelling), and by album or by track.
    private let levelling: Binding<NormalizeMode>

    /// Whether records marked as classical are levelled too.
    private let levelsClassical: Binding<Bool>

    /// The state of the network connection. This screen reads it for one purpose: to check
    /// whether the two menu values are the rates that the player will really ask for. **There is
    /// no default.** A screen that assumed an unrestricted network would show a setting of 320
    /// to a user whose phone is streaming at 128, without any explanation.
    private let reach: Reach

    private let cached: Int64

    /// How many albums, playlists and songs on their own are downloaded to this phone, and what
    /// they take.
    private let downloaded: (albums: Int, playlists: Int, songs: Int, bytes: Int64)
    private let onDownloads: () -> Void

    private let version: String
    private let onClearCache: () -> Void
    private let onSignOut: () -> Void

    /// Deletes the account on the server and signs out. Returns nil when done, and an error
    /// message when it failed.
    private let onDeleteAccount: () async -> String?

    /// Opens the subscription sheet.
    private let onSupport: () -> Void

    /// Opens the App Store's page for the account's subscription.
    private let onManageSubscription: () -> Void

    /// A line under the supporter card, such as "This subscription belongs to another rpm account."
    private let supporterNote: String?

    /// The Send crash reports switch.
    private let crashReports: Binding<Bool>

    /// The Feed notifications switch. Nil hides the card: signed out, there is no Feed.
    private let push: SettingsPush?

    /// Opens Send feedback. Every build offers it.
    private let onFeedback: () -> Void

    /// Whether the profile shows what is playing. Nil hides the switch.
    private let sharesListening: Binding<Bool>?

    /// Whether the dot beside the name on the profile shows when the reader is online. Nil hides the switch.
    private let sharesPresence: Binding<Bool>?

    /// Whether a supporter's photo sparkles on their profile. Nil hides the switch: only a supporter has the glow.
    private let profileGlow: Binding<Bool>?

    /// Raised by one each time the Settings key in the tab bar is tapped while this page is shown.
    /// The section shown is then built again, so it is back at its top.
    private let backToTop: Int

    /// The section that is shown. It is saved, so the page opens on the section used last.
    @AppStorage(SettingsSection.key) private var section: SettingsSection = .general

    /// Whether the delete-account panel is shown.
    @State private var deletingAccount = false

    /// Whether the acknowledgements are shown.
    @State private var credits = false

    /// The id of the chosen backdrop. The background on every page reads the same key, so writing
    /// it here changes the whole app and not only this card. See ``VinylGround``.
    @AppStorage(Backdrop.key) private var backdropId = ""

    /// - Parameter upload: the upload's switches. There is no default: a page built without them would
    ///   hide them from an account that uploads.
    /// - Parameter push: the Feed notifications switch. There is no default, for the same reason.
    public init(name: String, email: String, quota: CloudQuota?,
                upload: SettingsUpload?,
                push: SettingsPush?,
                onWifi: Binding<Int>, onCellular: Binding<Int>, onDownload: Binding<Int>,
                levelling: Binding<NormalizeMode>,
                levelsClassical: Binding<Bool>,
                reach: Reach,
                cached: Int64,
                downloaded: (albums: Int, playlists: Int, songs: Int, bytes: Int64),
                onDownloads: @escaping () -> Void,
                version: String,
                onClearCache: @escaping () -> Void,
                onSignOut: @escaping () -> Void,
                onDeleteAccount: @escaping () async -> String?,
                onSupport: @escaping () -> Void,
                onManageSubscription: @escaping () -> Void,
                supporterNote: String?,
                crashReports: Binding<Bool>,
                onFeedback: @escaping () -> Void,
                sharesListening: Binding<Bool>? = nil,
                sharesPresence: Binding<Bool>? = nil,
                profileGlow: Binding<Bool>? = nil,
                backToTop: Int = 0) {
        self.name = name
        self.email = email
        self.quota = quota
        self.upload = upload
        self.push = push
        self.onWifi = onWifi
        self.onCellular = onCellular
        self.onDownload = onDownload
        self.levelling = levelling
        self.levelsClassical = levelsClassical
        self.reach = reach
        self.cached = cached
        self.downloaded = downloaded
        self.onDownloads = onDownloads
        self.version = version
        self.onClearCache = onClearCache
        self.onSignOut = onSignOut
        self.onDeleteAccount = onDeleteAccount
        self.onSupport = onSupport
        self.onManageSubscription = onManageSubscription
        self.supporterNote = supporterNote
        self.crashReports = crashReports
        self.onFeedback = onFeedback
        self.sharesListening = sharesListening
        self.sharesPresence = sharesPresence
        self.profileGlow = profileGlow
        self.backToTop = backToTop
    }

    /// The bit rates that this account may choose between.
    ///
    /// It uses the quota that the storage meter already fetches, because the phone has no
    /// separate supporter service to ask. A nil quota means it is not known yet, and then the
    /// whole ladder is offered. Telling a supporter that they are on the free plan because a
    /// request timed out is the worse of the two possible mistakes.
    private var offer: AudioLadder.RateOffer {
        guard let quota else { return .unread }
        return .of(isSupporter: quota.supporter)
    }

    public var body: some View {
        // The header stays fixed over the scroll view, as in the desktop app. It is the name of
        // the page, and the user should not have to scroll back to see it. Every other page
        // here is built the same way.
        //
        // The sections slide across under the header as the app's tabs do, in the order of the row
        // (``SlidingPages``). The header and its row stay.
        SlidingPages(section) { shown in sectionScroll(shown) }
            .scrollsUnder {
                VStack(spacing: 0) {
                    header
                    PageTabs($section)
                }
            }
            .background { VinylGround() }
            .overlay {
                if deletingAccount {
                    DeleteAccountSheet(email: email, commit: onDeleteAccount,
                                       onClose: { deletingAccount = false })
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: deletingAccount)
    }

    /// One section's cards, in a scroll of its own, so each section opens at its top.
    private func sectionScroll(_ shown: SettingsSection) -> some View {
        DissolvingScroll {
            VStack(alignment: .leading, spacing: 14) {
                switch shown {
                case .general:
                    languages
                    if let push { pushCard(push) }
                    downloads
                    startup
                    about
                case .appearance:
                    appInterface
                    playerAndLibrary
                case .playback:
                    playback
                    loudness
                    EqualizerCard()
                case .account:
                    account
                    sharing
                    storage
                    plan
                }
            }
            .padding(.horizontal, RPMLayout.margin)
            .padding(.top, 4)
            .padding(.bottom, RPMLayout.foot)
        }
        .scrollIndicators(.hidden)
        // A new scroll, at its top, for each tap on the tab that is already shown.
        .id(backToTop)
    }

    private var header: some View {
        // The key is drawn over the title's line and not in a row with it, as on the library
        // tab: a 40-point key is taller than the letters and would set the height of the line.
        PageTitle(Loc.get("Settings_Title"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) { feedbackKey }
            .padding(.horizontal, RPMLayout.margin)
            // No top padding: in the Uno phone app, SafeArea.Insets replaces the ten points that
            // its markup asks for, so its headers start at the safe area. See
            // `LibraryPage.header`.
            .padding(.bottom, 10)
    }

    /// Send feedback: one round glass key, the same size as the library tab's header keys.
    private var feedbackKey: some View {
        Button(action: onFeedback) {
            Text(Glyph.feedback)
                .font(RPMFont.icon(16))
                .foregroundStyle(RPMInk.white(0xB8 / 255))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .rpmGlass(Circle())
        .accessibilityLabel(Loc.get("Shell_Feedback"))
    }

    // ── account ──

    private var account: some View {
        card(Glyph.profile, Loc.get("Rpm_Profile_Account")) {
            // No supporter badge here. It is shown in the Supporter card instead.
            VStack(alignment: .leading, spacing: 2) {
                // A supporter's name is in gold, as on their profile page.
                Text(name.isEmpty ? email : name)
                    .font(RPMFont.display(17))
                    .foregroundStyle(quota?.wearsMark == true ? RPMInk.gold : .white)
                    .lineLimit(1)

                if !name.isEmpty {
                    Text(email)
                        .font(RPMFont.display(13))
                        .foregroundStyle(RPMInk.white(0x88 / 255))
                        .lineLimit(1)
                }
            }

            // One row: Sign out takes two thirds and Delete takes one third, so the action that
            // users need most is the larger key, and the destructive one is still on the card.
            // The app must make account deletion easy to find (App Store guideline 5.1.1(v)), so
            // it is not hidden. The panel it opens asks for the email address, so a tap on Delete
            // deletes nothing by itself.
            GeometryReader { row in
                let third = (row.size.width - Self.keysApart) / 3

                HStack(spacing: Self.keysApart) {
                    key(Loc.get("Login_SignOut"), stretches: true, action: onSignOut)
                        .frame(width: third * 2)

                    Button { deletingAccount = true } label: {
                        // One word, because a third of the row is too narrow for "Delete account" in
                        // English or in French. The card says what is deleted.
                        Text(Loc.get("Rpm_Profile_DeleteAccount"))
                            .foregroundStyle(RPMInk.red)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(RPMGlassButton(.ghost, radius: 9, height: Self.keyHeight,
                                                stretches: true, inset: 12, size: 13))
                    .frame(width: third)
                    .accessibilityLabel(Loc.get("Account_Delete"))
                }
            }
            .frame(height: Self.keyHeight)
        }
    }

    /// The profile's switches: "listening to", the online dot, and for a supporter the sparkles around the photo. They
    /// apply to every device of the account, because the server keeps them.
    @ViewBuilder
    private var sharing: some View {
        if sharesListening != nil || sharesPresence != nil || profileGlow != nil {
            card(Glyph.play, Loc.get("Rpm_Tab_Profile")) {
                if let sharesListening {
                    profileSwitch(Loc.get("Rpm_Settings_ShareListening"), sharesListening)
                }
                if let sharesPresence {
                    profileSwitch(Loc.get("Rpm_Settings_ShowOnline"), sharesPresence)
                }
                if let profileGlow {
                    profileSwitch(Loc.get("Rpm_Settings_ProfileGlow"), profileGlow)
                }
            }
        }
    }

    /// One of the profile's switches.
    private func profileSwitch(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            Text(title)
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0xB3 / 255))
        }
        .rpmControlTint()
        .onChange(of: on.wrappedValue) { _, _ in Haptics.pick() }
    }

    /// The space between two keys on one row.
    private static let keysApart: Double = 10

    // ── cloud storage ──

    private var storage: some View {
        card(Glyph.cloud, Loc.get("Cloud_Heading")) {
            if let quota {
                Text(CloudUsage.said(quota))
                    .font(RPMFont.display(17))
                    .foregroundStyle(.white)

                if !quota.unlimited, quota.quotaBytes > 0 {
                    meter(Double(quota.usedBytes) / Double(quota.quotaBytes))
                }

                Text(quota.fileCount == 1 ? Loc.get("Rpm_Profile_TracksOne")
                                              : Loc.get("Rpm_Queue_Count", quota.fileCount))
                    .font(RPMFont.display(11))
                    .foregroundStyle(RPMInk.white(0x66 / 255))
            } else {
                Text(Loc.get("Rpm_Profile_QuotaUnknown"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0x88 / 255))
            }

            if let upload {
                MobileDataSwitch(centre: upload.centre)
                profileSwitch(Loc.get("Upload_NewWithoutAsking"), upload.withoutAsking)
            }
        }
    }

    /// The usage bar. It uses the same white as the seek knob and the playing mark, on a dark
    /// track in the card's own tone.
    private func meter(_ full: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0x22 / 255))
                Capsule()
                    .fill(full > 0.9 ? RPMInk.red : RPMInk.white(0xE6 / 255))
                    .frame(width: geometry.size.width * min(1, max(0, full)))
            }
        }
        .frame(height: 4)
        .padding(.vertical, 2)
    }

    // ── on this phone ──

    /// What the app keeps on the phone: the covers it has cached, the albums and playlists
    /// downloaded for listening offline with the way to the list of them, and the rate that
    /// downloads ask for.
    private var downloads: some View {
        card(Glyph.download, Loc.get("Rpm_Downloads_Title")) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    label(Loc.get("Rpm_Settings_CachedArtwork"))

                    Text(bytes(cached))
                        .font(RPMFont.display(17))
                        .foregroundStyle(.white)
                }

                Spacer()

                key(Loc.get("Catalog_FanartClear"), stretches: false, action: onClearCache)
            }

            item(Loc.get("Rpm_Downloads_Title")) {
                Text(DownloadsPage.summary(albums: downloaded.albums, playlists: downloaded.playlists,
                                           songs: downloaded.songs, bytes: downloaded.bytes))
                    .font(RPMFont.display(17))
                    .foregroundStyle(.white)

                key(Loc.get("Rpm_Downloads_Manage"), stretches: true, action: onDownloads)
            }

            // A download asks for this rate on any network, so it is not with the streaming
            // rates on Playback.
            rate(Loc.get("Rpm_Profile_QualityDownload"), onDownload)

            capped
        }
    }

    // ── supporter status ──

    /// The string for this account's standing: a closed beta tester, a paying supporter, or free.
    static func planKey(_ quota: CloudQuota, supporter: String, tester: String, free: String) -> String {
        quota.tester ? tester : quota.supporter ? supporter : free
    }

    /// Shows only this account's status. It is hidden until the quota has been read, so a request
    /// that timed out does not show "Not a supporter" to a supporter.
    @ViewBuilder
    private var plan: some View {
        if let quota {
            card(Glyph.heart, Loc.get("Rpm_Profile_Plan")) {
                VStack(alignment: .leading, spacing: 4) {
                    // A supporter gets the gold badge, which contains the word "Supporter". The free
                    // plan and a closed beta tester are named in cyan: a tester has the supporter
                    // features but does not pay, so does not wear the badge.
                    if quota.wearsMark {
                        SupporterMark()
                            .padding(.vertical, 2)
                    } else {
                        Text(Loc.get(quota.tester ? "Rpm_Profile_PlanTester" : "Rpm_Profile_PlanFree"))
                            .font(RPMFont.display(17))
                            .foregroundStyle(RPMInk.cyan)
                    }

                    switch quota.supporterOffer {
                    case .become:
                        key(Loc.get("Cloud_BecomeSupporter"), stretches: true, action: onSupport)
                            .padding(.top, 6)
                    case .manageInAppStore:
                        Text(Loc.get("Supporter_ThroughAppStore"))
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.white(0xCC / 255))
                        key(Loc.get("Supporter_Manage"), stretches: true, action: onManageSubscription)
                            .padding(.top, 6)
                    case .nothing:
                        EmptyView()
                    }

                    if let supporterNote {
                        Text(supporterNote)
                            .font(RPMFont.display(13))
                            .foregroundStyle(RPMInk.gold)
                    }
                }
            }
        }
    }

    // ── how much of a track comes down ──

    /// Two settings for listening, not one. A user often wants the original quality at home and a
    /// lower quality on a train. A single setting would need to be changed often, and in practice
    /// it would often be wrong. A third setting is for downloads, which is a choice about space
    /// on the phone and not about the network.
    private var playback: some View {
        card(Glyph.speaker, Loc.get("Rpm_Profile_PlaybackQuality")) {
            rate(Loc.get("Rpm_Profile_QualityWifi"), onWifi)
            rate(Loc.get("Rpm_Profile_QualityCellular"), onCellular)

            // The note is shown next to the settings, and only while it applies. Low Data Mode
            // overrides both menus. A menu that shows 320 while the stream is 128, with no
            // reason on the screen, looks like a setting that does nothing.
            if reach.isConstrained {
                Text(Loc.get("Rpm_Profile_QualityLowData"))
                    .font(RPMFont.display(11))
                    .foregroundStyle(RPMInk.white(0x88 / 255))
            }

            capped
        }
    }

    /// Why some rates are greyed out, and the way to become a supporter. It goes directly under
    /// the rate menus, on Playback and on Downloads, because a greyed-out control needs its reason
    /// next to it.
    @ViewBuilder
    private var capped: some View {
        if offer.capped {
            Text(Loc.get("Rpm_Profile_QualityCapped"))
                .font(RPMFont.display(11))
                .foregroundStyle(RPMInk.white(0x88 / 255))

            key(Loc.get("Cloud_BecomeSupporter"), stretches: true, action: onSupport)
        }
    }

    /// Karaoke lyrics. Shown to everyone and switchable only by a supporter, with the reason under
    /// it for everyone else, as the quality menus are. Hidden until the quota is read, so a
    /// supporter does not see it greyed out for a moment.
    @ViewBuilder
    private var karaokeSwitch: some View {
        if let quota {
            // Off for anyone else, whatever is stored: a switch that shows on and does nothing
            // says the wrong thing.
            Toggle(isOn: quota.supporter ? $karaoke : .constant(false)) {
                Text(Loc.get("Tv_SettingsKaraoke"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0xB3 / 255))
            }
            .rpmControlTint()
            .disabled(!quota.supporter)
            .onChange(of: karaoke) { _, _ in Haptics.pick() }

            if !quota.supporter {
                Text(Loc.get("Supporters_Karaoke"))
                    .font(RPMFont.display(11))
                    .foregroundStyle(RPMInk.white(0x88 / 255))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Whether the sung line lights letter by letter. See ``KaraokeSetting``.
    @AppStorage(KaraokeSetting.key) private var karaoke = KaraokeSetting.initial

    private func rate(_ label: String, _ chosen: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(RPMFont.display(13))
                .foregroundStyle(RPMInk.white(0xB3 / 255))

            // A menu and not a segmented control: six steps across a phone would leave about
            // four characters for each, and the labels are words.
            Menu {
                Picker(label, selection: chosen) {
                    ForEach(offer.rungs, id: \.self) { rung in
                        Text(named(rung)).tag(rung)
                    }
                }
            } label: {
                closedMenu(named(offer.settles(on: chosen.wrappedValue)), dimmed: offer.capped)
            }
            // Shown but disabled. The one step that a free account has is still useful to see,
            // and a hidden control would make the user ask where it went.
            .disabled(offer.capped)
        }
    }

    private func named(_ rung: Int) -> String {
        rung == AudioLadder.original ? Loc.get("Rpm_Playback_Original")
                                     : Loc.get("Rpm_Profile_QualityKbps", rung)
    }

    /// How a menu on this screen looks while it is closed: the current choice in a dark field,
    /// with the up-down mark that shows it can be opened.
    private func closedMenu(_ text: String, dimmed: Bool) -> some View {
        HStack {
            Text(text)
                .font(RPMFont.display(15))
            Spacer()
            Text(Glyph.sort).font(RPMFont.icon(11))
        }
        .foregroundStyle(dimmed ? RPMInk.white(0x59 / 255) : RPMInk.white(0xF0 / 255))
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background {
            let well = RoundedRectangle(cornerRadius: 8, style: .continuous)
            well.fill(RPMInk.white(0x14 / 255))
                .overlay { well.strokeBorder(RPMInk.white(0x1A / 255), lineWidth: 1) }
        }
    }

    // ── how loud ──

    /// Volume levelling, with the three choices of the desktop app in the same order: off, match
    /// albums, match tracks. It is a card of its own and not a row in Playback, because Playback
    /// is about how much of a track is downloaded, and this is about how it sounds.
    ///
    /// "Level classical recordings too" is the same option as in the desktop app, and it reads
    /// the classical mark that the desktop app syncs. An album's own Always/Never setting is not
    /// here: it is kept in the desktop app's local library and never reaches the phone, so it
    /// would have no effect.
    private var loudness: some View {
        card(Glyph.levelling, Loc.get("Settings_Normalize")) {
            item(Loc.get("Rpm_Settings_HowToMatch")) {
                Menu {
                    Picker(Loc.get("Rpm_Settings_HowToMatch"), selection: levelling) {
                        ForEach(NormalizeMode.allCases, id: \.self) { mode in
                            Text(named(mode)).tag(mode)
                        }
                    }
                } label: {
                    closedMenu(named(levelling.wrappedValue), dimmed: false)
                }
            }

            // Hidden while levelling is off, as in the desktop app, because there is nothing to
            // level.
            if levelling.wrappedValue != .off {
                Toggle(isOn: levelsClassical) {
                    Text(Loc.get("Settings_NormalizeClassical"))
                        .font(RPMFont.display(13))
                        .foregroundStyle(RPMInk.white(0xB3 / 255))
                }
                .rpmControlTint()
            }
        }
    }

    private func named(_ mode: NormalizeMode) -> String {
        switch mode {
        case .off: Loc.get("Settings_NormalizeOff")
        case .album: Loc.get("Settings_NormalizeAlbum")
        case .track: Loc.get("Settings_NormalizeTrack")
        }
    }

    // ── general ──

    /// The Feed notifications switch. Its value is what the system and the account say now, so a refused prompt
    /// puts it back by itself. When iOS Settings say no, a line says so, with a key that opens them.
    private func pushCard(_ push: SettingsPush) -> some View {
        card(Glyph.bell, Loc.get("Rpm_Push_Card")) {
            Toggle(isOn: push.on) {
                Text(Loc.get("Rpm_Push_Switch"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0xB3 / 255))
            }
            .rpmControlTint()

            Text(Loc.get("Rpm_Push_Detail"))
                .font(RPMFont.display(11))
                .foregroundStyle(RPMInk.white(0x66 / 255))

            if push.denied {
                label(Loc.get("Rpm_Push_Denied_iOS"))
                key(Loc.get("Rpm_Push_OpenSettings"), stretches: false, action: push.onOpenSettings)
            }
        }
    }

    /// The two languages: the app's own (``AppLanguageMenu``), and the one of the Wikipedia texts
    /// on the artist and album pages (``ArticleLanguageMenu``).
    private var languages: some View {
        card(Glyph.globe, Loc.get("Rpm_Settings_Language")) {
            item(Loc.get("Settings_AppLanguage")) { AppLanguageMenu() }
            item(Loc.get("Rpm_Settings_DescriptionLanguage")) { ArticleLanguageMenu() }
        }
    }

    /// What happens when the app starts: the opening sound, and the key that shows the welcome and
    /// the first-run hints again.
    private var startup: some View {
        card(Glyph.speaker, Loc.get("Rpm_Settings_Startup")) {
            OpeningSoundSwitch()
            item(Loc.get("Settings_Hints")) { HintsKey() }
        }
    }

    // ── about ──

    private var about: some View {
        card(Glyph.about, Loc.get("Rpm_Profile_About")) {
            label(Loc.get("Rpm_Profile_Version", version))

            // A sheet and not a push: this tab is not inside a `NavigationStack`, because a stack
            // paints its own opaque background over the app's background.
            key(Loc.get("Rpm_Settings_Credits"), stretches: true) { credits = true }

            Toggle(isOn: crashReports) {
                Text(Loc.get("Settings_CrashReports"))
                    .font(RPMFont.display(13))
                    .foregroundStyle(RPMInk.white(0xB3 / 255))
            }
            .rpmControlTint()
        }
        .sheet(isPresented: $credits) {
            AboutPage(version: version) { credits = false }
        }
    }

    // ── appearance ──

    /// The look of the whole app: the background, the colour of the buttons and cards, and night
    /// mode.
    ///
    /// The backdrops are **a row of the real pictures**, as in the desktop app's settings. The
    /// supporter backdrop is shown to everybody and is not greyed out, so that users can see what
    /// it looks like. A tap on it without support opens the page that explains it.
    private var appInterface: some View {
        card(Glyph.picture, Loc.get("Rpm_Settings_AppInterface")) {
            item(Loc.get("Settings_Background")) {
                // Clipped at the card's inner margin, so the tiles stay inside the card.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Backdrop.Choice.allCases, id: \.self) { choice in
                            tile(choice)
                        }
                    }
                    .padding(.vertical, 2)
                }

                // Right under the backdrops, so the picture and how it is quietened are read
                // together.
                BackdropVeilSliders()
            }

            item(Loc.get("Rpm_Settings_ButtonColours")) { AppColourBubbles() }

            // It changes the other kind of background, the photograph a page stands on. See
            // ``NightMode``.
            Toggle(isOn: $night) {
                label(Loc.get("Settings_NightMode"))
            }
            .rpmControlTint()
        }
    }

    /// The look of the player and the library: how round the covers are, the bars beside the
    /// player's cover, karaoke lyrics, what spins for a record with no disc picture, and how the
    /// player looks with the phone on its side.
    private var playerAndLibrary: some View {
        card(Glyph.play, Loc.get("Rpm_Settings_PlayerAndLibrary")) {
            item(Loc.get("Settings_CoverCorners")) { CoverCornerSlider() }

            PlayerBarsSwitch()

            karaokeSwitch

            // What spins for a record with no disc picture. See ``BlankDisc``.
            item(Loc.get("Rpm_Settings_DefaultDiscArt")) {
                Menu {
                    Picker(Loc.get("Rpm_Settings_DefaultDiscArt"), selection: $discStandIn) {
                        ForEach(DiscStandIn.allCases, id: \.self) { choice in
                            Text(named(choice)).tag(choice)
                        }
                    }
                } label: {
                    closedMenu(named(discStandIn), dimmed: false)
                }
                .onChange(of: discStandIn) { _, _ in Haptics.pick() }
            }

            item(Loc.get("Rpm_Settings_LandscapeView")) { LandscapePlayerPicker() }
        }
    }

    /// Whether the pages that stand on a photograph are drawn darker. See ``NightMode``.
    @AppStorage(NightMode.key) private var night = false

    /// What spins for a record with no disc picture. It applies from the next record that is put on
    /// or opened. See ``BlankDisc``.
    @AppStorage(BlankDisc.key) private var discStandIn = BlankDisc.initial

    private func named(_ choice: DiscStandIn) -> String {
        switch choice {
        case .cd: Loc.get("Settings_DiscStandInCd")
        case .vinyl: Loc.get("Settings_DiscStandInVinyl")
        }
    }

    /// The tile that is selected. It shows what is actually in use and not what is stored, so the
    /// gold tile cannot be selected while the app's own background is on the screen. See
    /// ``Backdrop/standing(stored:gold:)``.
    private var standing: Backdrop.Choice {
        Backdrop.standing(stored: backdropId, gold: SupporterGround.isGold)
    }

    /// A tile has the shape of the phone screen. It is small enough that five tiles and part of a
    /// sixth fit on a narrow screen, so the row shows that there is more to the right.
    private static let tileWide: Double = 62
    private static let tileTall: Double = 116

    private func tile(_ choice: Backdrop.Choice) -> some View {
        let picked = choice == standing
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Button {
            Haptics.pick()

            // The check uses the same value that the background reads (`SupporterGround.isGold`),
            // not the quota that this screen shows. The two are known at different times. A tile
            // that was selected for a picture that the background would not show would be wrong.
            if choice.isSupporters && !SupporterGround.isGold {
                onSupport()
            } else {
                backdropId = choice.rawValue
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    shape.fill(Color.black.opacity(0x22 / 255))

                    BackdropTile(choice: choice, width: Self.tileWide, height: Self.tileTall)
                        .clipShape(shape)

                    if picked {
                        // On the picture and not beside the name: the tile is the thing that was
                        // chosen, and a mark under it would look like a caption.
                        shape.fill(Color.black.opacity(0.45))

                        Text(Glyph.check)
                            .font(RPMFont.icon(14))
                            .foregroundStyle(.white)
                    } else if choice.isSupporters && !SupporterGround.isGold {
                        Text(Glyph.heart)
                            .font(RPMFont.icon(11))
                            .foregroundStyle(RPMInk.white(0xCC / 255))
                            .padding(4)
                            .background(Color.black.opacity(0.55), in: Circle())
                            .frame(maxWidth: .infinity, maxHeight: .infinity,
                                   alignment: .bottomTrailing)
                            .padding(5)
                    }
                }
                .frame(width: Self.tileWide, height: Self.tileTall)
                .overlay {
                    // The selected tile has a white edge, and the others have the card's own border,
                    // which is a gradient. These are two separate shapes and not one with a
                    // ternary, because the two strokes use different kinds of paint.
                    if picked {
                        shape.strokeBorder(RPMInk.white(0xDD / 255), lineWidth: 1.5)
                    } else {
                        shape.strokeBorder(RPMInk.cardBorder, lineWidth: 1)
                    }
                }

                // A name a little wider than the tile ("Sheet music") is made smaller rather than cut.
                Text(Loc.get(choice.nameKey))
                    .font(RPMFont.text(11, weight: picked ? .semibold : .regular))
                    .foregroundStyle(picked ? .white : Color.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: Self.tileWide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Loc.get(choice.nameKey))
    }

    // ── the shape of every card ──

    /// The cards kept in files of their own draw the same shape with `SettingsCardFrame`; change both.
    private func card<Content: View>(
        _ glyph: String, _ kicker: String, @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // The glyph has the same faint white as the kicker beside it and a small size, so
                // it works as a quiet mark and does not draw attention as an icon would.
                Text(glyph)
                    .font(RPMFont.icon(12))
                    .foregroundStyle(RPMInk.white(0x66 / 255))

                Text(kicker).rpmKicker()
            }

            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .rpmSection()
    }

    /// The name of one setting in a card, over its control.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(RPMFont.display(13))
            .foregroundStyle(RPMInk.white(0xB3 / 255))
    }

    /// One setting in a card: its name, then its controls under it.
    private func item<Content: View>(_ name: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(name)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The keys on this screen are smaller than the app's standard glass button. None of them is
    /// the main action of a screen, as "Play album" is. They are inside cards, next to the text
    /// they belong to, and a full-height key there would be too prominent.
    private func key(_ title: String, stretches: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(RPMGlassButton(.ghost, radius: 9, height: Self.keyHeight,
                                        stretches: stretches, inset: 16, size: 13))
    }

    /// The height of a key on this screen.
    private static let keyHeight: Double = 34

    // ── the words ──

    private func bytes(_ count: Int64) -> String { DownloadsPage.size(count) }
}

/// The Feed notifications switch in Settings.
public struct SettingsPush {
    let on: Binding<Bool>

    /// Whether iOS Settings say no for rpm. A line then says so, with a key that opens them.
    let denied: Bool
    let onOpenSettings: () -> Void

    public init(on: Binding<Bool>, denied: Bool, onOpenSettings: @escaping () -> Void) {
        self.on = on
        self.denied = denied
        self.onOpenSettings = onOpenSettings
    }
}
