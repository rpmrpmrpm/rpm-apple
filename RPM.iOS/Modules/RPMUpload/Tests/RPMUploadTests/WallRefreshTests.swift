import Testing
@testable import RPMUpload

/// When the wall is read again while an upload lands tracks.
struct WallRefreshTests {
    private let start = ContinuousClock.now

    @Test func theFirstTrackReadsTheWallAtOnce() {
        var refresh = WallRefresh()
        #expect(refresh.landed(finished: false, now: start) == .read)
    }

    @Test func aReadIsNotStartedWhileOneRuns() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        #expect(refresh.landed(finished: false, now: start + .seconds(1)) == .none)
        #expect(refresh.landed(finished: true, now: start + .seconds(2)) == .none)
    }

    @Test func aTrackThatLandedDuringTheReadIsReadAfterTheGap() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.landed(finished: false, now: start + .seconds(1))
        #expect(refresh.readEnded(now: start + .seconds(3)) == .wait(.seconds(57)))
        #expect(refresh.waited(now: start + .seconds(60)) == .read)
    }

    @Test func nothingLandedDuringTheReadGivesNothing() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        #expect(refresh.readEnded(now: start + .seconds(3)) == .none)
    }

    @Test func tracksInsideTheGapShareOneWait() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        #expect(refresh.landed(finished: false, now: start + .seconds(5)) == .wait(.seconds(55)))
        #expect(refresh.landed(finished: false, now: start + .seconds(6)) == .none)
        #expect(refresh.waited(now: start + .seconds(60)) == .read)
    }

    @Test func aTrackInsideTheGapWaitsForIt() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        #expect(refresh.landed(finished: false, now: start + .seconds(20)) == .wait(.seconds(40)))
        #expect(refresh.waited(now: start + .seconds(60)) == .read)
    }

    /// A large account's listing is many pages. Read every few seconds, it takes the line the upload
    /// needs, so the wall is read at most once a minute while tracks land.
    @Test func theWallIsReadAtMostOnceAMinuteWhileTracksLand() {
        #expect(WallRefresh.gap == .seconds(60))
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        #expect(refresh.landed(finished: false, now: start + .seconds(59)) == .wait(.seconds(1)))
    }

    /// The end of the upload is read at once, so its last albums show without a wait.
    @Test func theEndIsNotHeldBackByTheGap() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        #expect(refresh.landed(finished: true, now: start + .seconds(2)) == .read)
    }

    @Test func theEndDuringAWaitReadsAtOnceAndTheWaitThenGivesNothing() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        _ = refresh.landed(finished: false, now: start + .seconds(2))
        #expect(refresh.landed(finished: true, now: start + .seconds(3)) == .read)
        #expect(refresh.readEnded(now: start + .seconds(4)) == .none)
        #expect(refresh.waited(now: start + .seconds(61)) == .none)
    }

    @Test func theEndDuringAReadIsReadWhenItEnds() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.landed(finished: true, now: start + .seconds(1))
        #expect(refresh.readEnded(now: start + .seconds(2)) == .read)
    }
}

struct IdleSnapshotTests {
    @Test func theIdleSnapshotCountsNothing() {
        let idle = UploadSnapshot.idle
        #expect(idle.phase == .idle)
        #expect(idle.total == 0)
        #expect(idle.current == nil)
        #expect(idle.source == .none)
    }
}
