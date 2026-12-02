import Foundation

/// A page of the Feed tab's introduction, in the order the pages show. The Android app's introduction has the same
/// pages (`IntroPage` in `FeedIntro.kt`).
///
/// 1. **Welcome**: what the groove is, with the three screens the tour shows, fanned out.
/// 2. to 4. **The feed, reviews and the profile page**: one each, with a picture of that screen in a phone's frame.
/// 5. **Setup**: the key that opens the profile setup, and Maybe later.
public enum FeedIntroPage: Int, CaseIterable, Sendable {
    case welcome, feed, reviews, profile, setup

    /// The page after this one; nil on the last.
    public var next: FeedIntroPage? { FeedIntroPage(rawValue: rawValue + 1) }

    /// Whether this is the last page, the one with the setup key. It has no Skip.
    public var isLast: Bool { next == nil }

    /// Where Skip goes: the last page, so the way to set up a profile is never skipped past without being seen.
    public static var skipped: FeedIntroPage { .setup }

    /// The string keys of the page's title and the words under it.
    public var titleKey: String {
        switch self {
        case .welcome: "FeedIntro_WelcomeTitle"
        case .feed: "FeedIntro_FeedTitle"
        case .reviews: "FeedIntro_ReviewsTitle"
        case .profile: "FeedIntro_ProfileTitle"
        case .setup: "FeedIntro_SetupTitle"
        }
    }

    public var bodyKey: String {
        switch self {
        case .welcome: "FeedIntro_WelcomeBody"
        case .feed: "FeedIntro_FeedBody"
        case .reviews: "FeedIntro_ReviewsBody"
        case .profile: "FeedIntro_ProfileBody"
        case .setup: "FeedIntro_SetupBody"
        }
    }

    /// The words on the key that goes on: "Show me around" on the first page, Next after it. The last page has the
    /// setup key instead.
    public var nextKey: String { self == .welcome ? "FeedIntro_Discover" : "Wizard_Next" }

    /// The picture of a screen the page shows in a phone's frame, by its file name in the resources; nil for the
    /// first and the last page, which draw their own.
    public var shot: String? {
        switch self {
        case .feed: "feed-intro-feed"
        case .reviews: "feed-intro-reviews"
        case .profile: "feed-intro-profile"
        case .welcome, .setup: nil
        }
    }
}

/// A step of the profile setup, in order. The Android app's setup has the same steps (`SetupStep` in
/// `ProfileSetup.kt`).
///
/// 1. **Name**: the @username, the display name and the description.
/// 2. **Pictures**: the profile photo and the banner.
/// 3. **Badge**: the badge under the name and its colour.
/// 4. **Background**: what the page is drawn on. Going on from it saves the steps before it (``saves``).
/// 5. **Online**: whether a dot beside the name shows when the reader is online. Off until they turn it on; going on
///    from it with the switch changed saves the switch (``savesOnline``).
/// 6. **Post**: the first post, with ideas to start from (``SetupIdeas``).
public enum ProfileSetupStep: Int, CaseIterable, Sendable {
    case name, pictures, badge, background, online, post

    /// The number in "Step 2 of 5".
    public var number: Int { rawValue + 1 }

    /// How many steps there are, for "Step 2 of 5" and the dots.
    public static var count: Int { allCases.count }

    /// The step after this one; nil on the last.
    public var next: ProfileSetupStep? { ProfileSetupStep(rawValue: rawValue + 1) }

    /// The step before this one; nil on the first.
    public var previous: ProfileSetupStep? { ProfileSetupStep(rawValue: rawValue - 1) }

    /// Whether going on from this step saves what was changed: the background, the last step of the page's look. The
    /// first post then goes out under the new name.
    public var saves: Bool { self == .background }

    /// Whether going on from this step saves the online switch, when it was changed there.
    public var savesOnline: Bool { self == .online }

    /// The string keys of the step's title and the words under it.
    public var titleKey: String {
        switch self {
        case .name: "ProfileSetup_NameTitle"
        case .pictures: "ProfileSetup_PicturesTitle"
        case .badge: "ProfileSetup_BadgeTitle"
        case .background: "ProfileSetup_BackgroundTitle"
        case .online: "ProfileSetup_OnlineTitle"
        case .post: "ProfileSetup_PostTitle"
        }
    }

    public var bodyKey: String {
        switch self {
        case .name: "ProfileSetup_NameBody"
        case .pictures: "ProfileSetup_PicturesBody"
        case .badge: "ProfileSetup_BadgeBody"
        case .background: "ProfileSetup_BackgroundBody"
        case .online: "ProfileSetup_OnlineBody"
        case .post: "ProfileSetup_PostBody"
        }
    }

    /// The string keys of what a save says when the name step has to be done again: a username taken in the
    /// meantime, or a name or a description the server refused. The setup goes back to ``name`` then.
    public static let nameTroubleKeys = ["Profile_NameTaken", "Profile_NameNotAllowed", "Profile_NameTooSoon"]
}

/// The first words a first post can start from, on the setup's last step, and the rules around them.
public enum SetupIdeas {
    /// The string keys of the ideas, in the order the chips show. Each one's words end with a space, so the writer
    /// can go on typing after them.
    public static let keys = ["ProfileSetup_IdeaHello", "ProfileSetup_IdeaSpinning", "ProfileSetup_IdeaAlways"]

    /// Whether the draft holds nothing to post.
    public static func isBlank(_ draft: String) -> Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The string key of the last step's key: Finish while the draft is empty, Post and finish once it holds words.
    public static func finishKey(draft: String) -> String {
        isBlank(draft) ? "ProfileSetup_Finish" : "ProfileSetup_PostAndFinish"
    }

    /// The draft after Skip for now. An idea tapped and left as it was is not kept: the Feed tab's post box would hold
    /// it after the setup. Anything the writer typed or changed stays.
    ///
    /// - Parameter ideas: the ideas' words, as the chips put them in the draft.
    public static func draftAfterSkip(_ draft: String, ideas: [String]) -> String {
        ideas.contains(draft) ? "" : draft
    }
}

/// How long the bar at the foot of the Feed tab stays (`FeedNoteBar`): longer when it has Undo, so there is time to
/// reach for it. The Android app's `NOTE_MS` and `NOTE_WITH_UNDO_MS`.
public enum FeedNoteTiming {
    public static let plain: Duration = .milliseconds(3_500)
    public static let withUndo: Duration = .seconds(6)

    public static func shown(hasUndo: Bool) -> Duration { hasUndo ? withUndo : plain }
}
