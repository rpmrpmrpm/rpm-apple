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
        #expect(refresh.readEnded(now: start + .seconds(3)) == .wait(.seconds(12)))
        #expect(refresh.waited(now: start + .seconds(15)) == .read)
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
        #expect(refresh.landed(finished: false, now: start + .seconds(5)) == .wait(.seconds(10)))
        #expect(refresh.landed(finished: false, now: start + .seconds(6)) == .none)
        #expect(refresh.waited(now: start + .seconds(15)) == .read)
    }

    @Test func aTrackAfterTheGapReadsAtOnce() {
        var refresh = WallRefresh()
        _ = refresh.landed(finished: false, now: start)
        _ = refresh.readEnded(now: start + .seconds(1))
        #expect(refresh.landed(finished: false, now: start + .seconds(20)) == .read)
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
        #expect(refresh.waited(now: start + .seconds(16)) == .none)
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
