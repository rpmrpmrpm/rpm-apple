import Testing
import Foundation
@testable import RPMKit

// ── "Show less from this user" (RPMFeedThinning) ──

@Test func nobodySeenLessLeavesTheFeedAlone() {
    let feed = ["a1", "b1", "a2"]
    #expect(RPMFeedThinning.thinned(feed, less: [], author: { String($0.prefix(1)) }) == feed)
}

@Test func onlyOneInFourOfAPersonSeenLessStaysCountedFromTheNewest() {
    let feed = (1...9).map { "i\($0)" } + ["m1"]
    let kept = RPMFeedThinning.thinned(feed, less: ["i"], author: { String($0.prefix(1)) })
    #expect(kept == ["i1", "i5", "i9", "m1"])
}

@Test func theOthersKeepEveryEntryInOrder() {
    let feed = ["i1", "m1", "i2", "j1", "m2"]
    let kept = RPMFeedThinning.thinned(feed, less: ["i"], author: { String($0.prefix(1)) })
    #expect(kept == ["i1", "m1", "j1", "m2"])
}

/// Posts and reviews by the same person are counted together, by the post's owner and the review's author.
@Test func theSampleFeedKeepsOneInFourOfInesPostsAndReviews() throws {
    let sample = try #require(RPMProfileSample.load(now: Date(timeIntervalSince1970: 2_000_000_000)))
    let kept = sample.everyone.thinned(less: ["u-ines"])
    let ines = kept.filter { $0.authorId == "u-ines" }
    #expect(ines.map(\.id) == ["post:e-1"])
    #expect(kept.count == sample.everyone.count - 2)
    #expect(kept.filter { $0.authorId == "u-mara" }.count == sample.everyone.filter { $0.authorId == "u-mara" }.count)
}

@Test func thePeopleSeenLessAreKeptOnePerLine() {
    #expect(RPMFeedThinning.stored(["u-mara", "u-ines"]) == "u-ines\nu-mara")
    #expect(RPMFeedThinning.people(stored: "u-ines\n\nu-mara\n") == ["u-ines", "u-mara"])
    #expect(RPMFeedThinning.people(stored: nil).isEmpty)
    #expect(RPMFeedThinning.people(stored: RPMFeedThinning.stored([])).isEmpty)
}

// ── the sample people ──

/// The sample people have usernames and backgrounds of their own, as on the Android app, and the first post on the
/// Feed tab mentions one of them.
@Test func theSamplePeopleHaveUsernamesAndBackgrounds() throws {
    let sample = try #require(RPMProfileSample.load(now: Date(timeIntervalSince1970: 2_000_000_000)))
    #expect(sample.people["u-ines"]?.username == "inesonwax")
    #expect(sample.people["u-mara"]?.username == "marafm")
    #expect(sample.people["u-jonas"]?.username == "jonas.k")
    #expect(sample.people["u-ines"]?.displayName == "Ines Duarte")
    #expect(sample.people["u-ines"]?.pageGround == "backdrop:cocoa")
    #expect(sample.people["u-mara"]?.pageGround == "backdrop:aero")
    #expect(sample.people["u-jonas"]?.pageGround == "backdrop:vinyl")

    guard case .post(let first)? = sample.everyone.first else {
        Issue.record("the Feed tab's first sample entry is not a post")
        return
    }
    #expect(RPMMentions.find(in: first.body).map(\.username) == ["marafm"])
}
