import Testing
@testable import RPMDesign

/// The Feed tab's introduction: its pages in order, and Skip going to the last one.
@Suite("The Feed tab's introduction")
struct FeedIntroPageTests {
    @Test("five pages: the welcome, the feed, reviews, the profile page and the setup")
    func order() {
        #expect(FeedIntroPage.allCases == [.welcome, .feed, .reviews, .profile, .setup])
        #expect(FeedIntroPage.welcome.next == .feed)
        #expect(FeedIntroPage.profile.next == .setup)
        #expect(FeedIntroPage.setup.next == nil)
    }

    @Test("Skip goes to the last page, which has no Skip of its own")
    func skip() {
        #expect(FeedIntroPage.skipped == .setup)
        #expect(FeedIntroPage.skipped.isLast)
        #expect(FeedIntroPage.allCases.filter(\.isLast) == [.setup])
    }

    @Test("the first key says Show me around, the ones after it Next")
    func keys() {
        #expect(FeedIntroPage.welcome.nextKey == "FeedIntro_Discover")
        #expect(FeedIntroPage.reviews.nextKey == "Wizard_Next")
    }

    @Test("the three middle pages each show their screen; the first and the last draw their own")
    func shots() {
        #expect(FeedIntroPage.allCases.map(\.shot) == [nil, "feed-intro-feed", "feed-intro-reviews", "feed-intro-profile", nil])
    }
}

/// The profile setup: its steps in order, and the step that saves.
@Suite("The profile setup")
struct ProfileSetupStepTests {
    @Test("six steps, numbered from one: name, pictures, badge, background, online, first post")
    func order() {
        #expect(ProfileSetupStep.allCases == [.name, .pictures, .badge, .background, .online, .post])
        #expect(ProfileSetupStep.count == 6)
        #expect(ProfileSetupStep.name.number == 1)
        #expect(ProfileSetupStep.online.number == 5)
        #expect(ProfileSetupStep.post.number == 6)
    }

    @Test("each step leads to the next and back to the one before")
    func walk() {
        #expect(ProfileSetupStep.name.previous == nil)
        #expect(ProfileSetupStep.name.next == .pictures)
        #expect(ProfileSetupStep.background.next == .online)
        #expect(ProfileSetupStep.online.next == .post)
        #expect(ProfileSetupStep.post.next == nil)
        #expect(ProfileSetupStep.post.previous == .online)
        #expect(ProfileSetupStep.online.previous == .background)
    }

    @Test("only going on from the background saves the page, and only the online step saves its switch")
    func saves() {
        #expect(ProfileSetupStep.allCases.filter(\.saves) == [.background])
        #expect(ProfileSetupStep.allCases.filter(\.savesOnline) == [.online])
    }

    @Test("the online step has its own title and words")
    func onlineWords() {
        #expect(ProfileSetupStep.online.titleKey == "ProfileSetup_OnlineTitle")
        #expect(ProfileSetupStep.online.bodyKey == "ProfileSetup_OnlineBody")
    }

    @Test("a refused name sends the setup back to the name step")
    func nameTroubles() {
        #expect(ProfileSetupStep.nameTroubleKeys.contains("Profile_NameTaken"))
        #expect(ProfileSetupStep.nameTroubleKeys.contains("Profile_NameTooSoon"))
    }
}

/// The ideas on the setup's last step.
@Suite("The first post's ideas")
struct SetupIdeasTests {
    private let ideas = ["Hi everyone! I've just joined the groove. ", "On my turntable today: "]

    @Test("Skip for now clears an idea tapped and left as it was")
    func untouchedIdea() {
        #expect(SetupIdeas.draftAfterSkip("On my turntable today: ", ideas: ideas) == "")
    }

    @Test("Skip for now keeps a draft the writer typed or added to")
    func ownWords() {
        #expect(SetupIdeas.draftAfterSkip("On my turntable today: Blue", ideas: ideas) == "On my turntable today: Blue")
        #expect(SetupIdeas.draftAfterSkip("my own words", ideas: ideas) == "my own words")
        #expect(SetupIdeas.draftAfterSkip("", ideas: ideas) == "")
    }

    @Test("the last key says Finish while the draft is empty, Post and finish once it holds words")
    func finishKey() {
        #expect(SetupIdeas.finishKey(draft: "") == "ProfileSetup_Finish")
        #expect(SetupIdeas.finishKey(draft: "  \n") == "ProfileSetup_Finish")
        #expect(SetupIdeas.finishKey(draft: "hello") == "ProfileSetup_PostAndFinish")
    }

    @Test("three ideas")
    func three() {
        #expect(SetupIdeas.keys.count == 3)
    }
}

/// How long the bar at the foot of the Feed tab stays.
@Suite("The Feed tab's bar")
struct FeedNoteTimingTests {
    @Test("three and a half seconds, six with Undo")
    func timing() {
        #expect(FeedNoteTiming.shown(hasUndo: false) == .milliseconds(3_500))
        #expect(FeedNoteTiming.shown(hasUndo: true) == .seconds(6))
        #expect(FeedNoteTiming.shown(hasUndo: true) > FeedNoteTiming.shown(hasUndo: false))
    }
}
