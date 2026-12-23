import Foundation
import Testing
@testable import RPMUpload

// The progress the system shows for a continued upload, and the phases at which it ends.

private func snapshot(uploaded: Int = 0, known: Int = 0, failed: Int = 0, total: Int = 10, fraction: Double? = nil,
                      phase: UploadSnapshot.Phase = .uploading, finishing: Bool = false) -> UploadSnapshot {
    UploadSnapshot(phase: phase, total: total, uploaded: uploaded, known: known,
                   failed: (0..<failed).map { .init(trackId: "f\($0)", title: nil, reason: "Cloud_FailUnknown", permanent: false) },
                   current: fraction.map { .init(trackId: "c", title: nil, artist: nil, stage: .uploading, fraction: $0) },
                   sentBytes: 0, pickSentBytes: 0, bytesLeft: 0, quota: nil, overMobileData: false, source: .library,
                   finishing: finishing)
}

@Test func progressCountsTracksAndTheCurrentFraction() {
    let units = ProgressUnits.of(snapshot(uploaded: 3, fraction: 0.5))
    #expect(units.completed == 3500)
    #expect(units.total == 10000)
}

@Test func aKnownTrackCountsAsThrough() {
    #expect(ProgressUnits.of(snapshot(uploaded: 1, known: 2)).completed == 3000)
}

@Test func aFailedTrackCountsAsThroughToo() {
    #expect(ProgressUnits.of(snapshot(uploaded: 1, failed: 1, fraction: 0.25)).completed == 2250)
}

@Test func onlyTheseStatesAreSettled() {
    let settled: [UploadSnapshot.Phase] = [.finished, .storageFull, .paused(.person), .idle]
    let going: [UploadSnapshot.Phase] = [.checking, .uploading, .paused(.system), .waiting(.wifi), .waiting(.network),
                                         .waiting(.foreground), .waiting(.listing)]
    #expect(settled.allSatisfy(ProgressUnits.settled))
    #expect(!going.contains(where: ProgressUnits.settled))
}

// The system ends a continued task whose progress appears stalled. A tick in which the units did not
// move still moves what the system is shown.

@Test func aTickWithoutMovementStillMovesTheProgress() {
    var progress = TaskProgress()
    let units = ProgressUnits.of(snapshot(uploaded: 1))
    #expect(progress.tick(units) == TaskProgress.Shown(completed: 1000, total: 10000))
    #expect(progress.tick(units) == TaskProgress.Shown(completed: 1001, total: 10001))
    #expect(progress.tick(units) == TaskProgress.Shown(completed: 1002, total: 10002))
}

@Test func aTickAfterRealMovementAddsNothing() {
    var progress = TaskProgress()
    _ = progress.tick(ProgressUnits.of(snapshot(uploaded: 1)))
    #expect(progress.tick(ProgressUnits.of(snapshot(uploaded: 1, fraction: 0.5)))
            == TaskProgress.Shown(completed: 1500, total: 10000))
}

@Test func theAddedUnitsStayInWhatIsShown() {
    var progress = TaskProgress()
    let units = ProgressUnits.of(snapshot(uploaded: 1))
    _ = progress.tick(units)
    _ = progress.tick(units)
    #expect(progress.shown(ProgressUnits.of(snapshot(uploaded: 2))) == TaskProgress.Shown(completed: 2001, total: 10001))
}

@Test func aTaskIsAskedForWhileAnUploadGoesOnAndNotOnceItSettled() {
    #expect(ProgressUnits.wantsTask(snapshot(phase: .uploading)))
    #expect(ProgressUnits.wantsTask(snapshot(phase: .paused(.system))))
    #expect(ProgressUnits.wantsTask(snapshot(phase: .checking)))
    #expect(!ProgressUnits.wantsTask(snapshot(phase: .paused(.person))))
    #expect(!ProgressUnits.wantsTask(snapshot(phase: .finished)))
    #expect(!ProgressUnits.wantsTask(snapshot(total: 0, phase: .idle)))
}

/// The system shows a task that ends without success as failed. A pause or a stop by the person is not
/// a failure; only a full store, which the person has to act on, is.
@Test func onlyAFullStoreEndsTheTaskAsFailed() {
    #expect(ProgressUnits.endsWell(.finished))
    #expect(ProgressUnits.endsWell(.paused(.person)))
    #expect(ProgressUnits.endsWell(.idle))
    #expect(!ProgressUnits.endsWell(.storageFull))
}

// On iOS 26 the system stops the app's code in a continued task while the phone is locked, so rpm ends
// the task at lock. From iOS 27 the task goes on while the phone is locked, and rpm keeps it.

@Test func onlyIOS26EndsTheTaskAtLock() {
    #expect(ProgressUnits.endsTaskAtLock(systemMajor: 26))
    #expect(!ProgressUnits.endsTaskAtLock(systemMajor: 27))
    #expect(!ProgressUnits.endsTaskAtLock(systemMajor: 28))
}

// The app keeps its background time while a track is in progress or the work after a track's
// `complete` runs, and gives it back otherwise.

@Test func theBackgroundTimeIsHeldWhileATrackIsInProgress() {
    #expect(ProgressUnits.holdsBackgroundTime(snapshot(fraction: 0.5)))
}

@Test func theBackgroundTimeIsHeldWhileTheWorkAfterATrackRuns() {
    #expect(ProgressUnits.holdsBackgroundTime(snapshot(finishing: true)))
}

@Test func theBackgroundTimeIsGivenBackBetweenTracksWithNothingRunning() {
    #expect(!ProgressUnits.holdsBackgroundTime(snapshot(phase: .waiting(.foreground))))
}

@Test func theBackgroundTimeIsGivenBackOnceTheUploadHasSettled() {
    #expect(!ProgressUnits.holdsBackgroundTime(snapshot(fraction: 0.5, phase: .finished, finishing: true)))
}
