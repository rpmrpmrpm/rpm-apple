import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// What the upload strip shows in each state, as the spec's table has it.

private func snapshot(_ phase: UploadSnapshot.Phase, total: Int = 1284, uploaded: Int = 400, known: Int = 12,
                      failed: Int = 0, current: UploadSnapshot.Current? = nil, continuing: Bool = false,
                      source: UploadSnapshot.Source = .library) -> UploadSnapshot {
    UploadSnapshot(phase: phase, total: total, uploaded: uploaded, known: known,
                   failed: (0..<failed).map { .init(trackId: "f\($0)", title: "Bad \($0)", reason: "Cloud_FailUnreadable",
                                                    permanent: true) },
                   current: current, sentBytes: 0, pickSentBytes: 0, bytesLeft: 0, quota: nil, continuing: continuing,
                   overMobileData: false, source: source)
}

private let song = UploadSnapshot.Current(trackId: "library:7", title: "Dancing Queen", artist: "ABBA",
                                          stage: .uploading, fraction: 0.5)

private func count(_ through: Int, _ total: Int) -> String {
    Loc.get(total == 1 ? "CloudChip_CountUploadOne" : "CloudChip_CountUpload", through.formatted(), total.formatted())
}

@Test func starting() {
    let face = StripFace.of(snapshot(.checking, uploaded: 0, known: 0), last: nil)
    #expect(face?.sleeve == .upload)
    #expect(face?.line1 == Loc.get("CloudChip_SummaryPreparingUpload"))
    #expect(face?.line2 == Loc.get("Upload_NameCount", Loc.get("Upload_LibraryTile"), 1284.formatted()))
    #expect(face?.key == .pause)
    #expect(face?.band == StripFace.Band.none)
}

@Test func startingFromFilesNamesTheFiles() {
    let face = StripFace.of(snapshot(.idle, total: 1, uploaded: 0, known: 0, source: .files), last: nil)
    #expect(face?.line2 == Loc.get("Upload_NameCountOne", Loc.get("Upload_FilesTile")))
}

@Test func uploading() {
    let face = StripFace.of(snapshot(.uploading, current: song), last: nil)
    #expect(face == StripFace(sleeve: .cover(trackId: "library:7"), line1: count(412, 1284),
                              line2: "Dancing Queen, ABBA", key: .pause, band: .cyan,
                              fraction: (412 + 0.5) / 1284))
}

@Test func uploadingBeforeTheFirstTrackShowsTheSource() {
    let face = StripFace.of(snapshot(.uploading, uploaded: 0, known: 0), last: nil)
    #expect(face?.sleeve == .upload)
    #expect(face?.line2 == Loc.get("Upload_NameCount", Loc.get("Upload_LibraryTile"), 1284.formatted()))
}

@Test func pausedByPerson() {
    let face = StripFace.of(snapshot(.paused(.person), current: song), last: nil)
    #expect(face == StripFace(sleeve: .pause, line1: Loc.get("CloudChip_CountPaused", count(412, 1284)),
                              line2: Loc.get("Upload_TapToContinue"), key: .play, band: .paused,
                              fraction: (412 + 0.5) / 1284))
}

@Test func waitingForWifi() {
    let face = StripFace.of(snapshot(.waiting(.wifi)), last: nil)
    #expect(face == StripFace(sleeve: .wifi, line1: count(412, 1284), line2: Loc.get("Upload_WaitingWifi"),
                              key: .pause, band: .waitingWifi, fraction: 412.0 / 1284))
}

@Test func waitingForNetwork() {
    let face = StripFace.of(snapshot(.waiting(.network)), last: nil)
    #expect(face?.sleeve == .wifi)
    #expect(face?.line2 == Loc.get("Upload_WaitingNetwork"))
    #expect(face?.band == .waitingWifi)
}

@Test func waitingForServiceAndForListingSayTheSame() {
    for wait in [UploadSnapshot.Wait.service, .listing] {
        let face = StripFace.of(snapshot(.waiting(wait)), last: nil)
        #expect(face?.sleeve == .upload)
        #expect(face?.line2 == Loc.get("Upload_WaitingService"))
        #expect(face?.key == .pause)
        #expect(face?.band == .waitingWifi)
    }
}

@Test func continuing() {
    let face = StripFace.of(snapshot(.uploading, current: song, continuing: true), last: nil)
    #expect(face?.sleeve == .cover(trackId: "library:7"))
    #expect(face?.line2 == Loc.get("Upload_Continuing"))
    #expect(face?.band == .cyan)
}

@Test func pausedBySystemAndWaitingForForegroundReadAsContinuing() {
    for phase in [UploadSnapshot.Phase.paused(.system), .waiting(.foreground)] {
        let face = StripFace.of(snapshot(phase, current: song), last: nil)
        #expect(face?.line1 == count(412, 1284))
        #expect(face?.line2 == Loc.get("Upload_Continuing"))
        #expect(face?.key == .pause)
        #expect(face?.band == .cyan)
    }
}

@Test func storageFull() {
    let face = StripFace.of(snapshot(.storageFull), last: nil)
    #expect(face == StripFace(sleeve: .warning, line1: Loc.get("Upload_StorageFullShort"), line2: count(412, 1284),
                              key: .open, band: .red, fraction: 412.0 / 1284))
}

@Test func finishedWithProblems() {
    let face = StripFace.of(snapshot(.finished, total: 1284, uploaded: 1260, known: 12, failed: 12), last: nil)
    #expect(face == StripFace(sleeve: .check, line1: count(1272, 1284), line2: Loc.get("Upload_FailedTap", 12.formatted()),
                              key: .dismiss, band: .full, fraction: 1))
}

@Test func finishedWithOneProblemUsesTheOneKey() {
    let face = StripFace.of(snapshot(.finished, total: 3, uploaded: 2, known: 0, failed: 1), last: nil)
    #expect(face?.line2 == Loc.get("Upload_FailedTapOne"))
}

@Test func finished() {
    let face = StripFace.of(snapshot(.finished, total: 1284, uploaded: 1270, known: 14), last: nil)
    #expect(face == StripFace(sleeve: .check, line1: count(1284, 1284), line2: Loc.get("CloudChip_StageDone"),
                              key: .dismiss, band: .full, fraction: 1))
}

@Test func oneTrackUsesTheOneKey() {
    let face = StripFace.of(snapshot(.uploading, total: 1, uploaded: 0, known: 0, current: song), last: nil)
    #expect(face?.line1 == count(0, 1))
}

@Test func nothingInThePickShowsNoStrip() {
    #expect(StripFace.of(snapshot(.finished, total: 0, uploaded: 0, known: 0), last: nil) == nil)
    #expect(StripFace.of(snapshot(.idle, total: 0, uploaded: 0, known: 0), last: nil) == nil)
}

@Test func leavesOnlyWhenFinishedWithoutProblems() {
    #expect(StripFace.leavesBySelf(snapshot(.finished, total: 2, uploaded: 2, known: 0)))
    #expect(!StripFace.leavesBySelf(snapshot(.finished, total: 2, uploaded: 1, known: 0, failed: 1)))
    #expect(!StripFace.leavesBySelf(snapshot(.uploading)))
    #expect(!StripFace.leavesBySelf(snapshot(.finished, total: 0, uploaded: 0, known: 0)))
}

@Test func theWaitingRingFollowsTheTrackInProgress() {
    let second = UploadSnapshot.Current(trackId: "library:2", title: "Two", artist: nil, stage: .uploading, fraction: 0.4)
    #expect(WelcomeWait.fraction(snapshot(.uploading, total: 2, uploaded: 0, known: 0, failed: 1, current: second)) == 0.4)
    #expect(WelcomeWait.fraction(snapshot(.checking, total: 2, uploaded: 0, known: 0)) == nil)
}

@Test func aSongIsOnItsWayWhileThePickRuns() {
    #expect(WelcomeWait.songComing(snapshot(.uploading, total: 3, uploaded: 0, known: 0)))
    #expect(WelcomeWait.songComing(snapshot(.storageFull, total: 3, uploaded: 0, known: 0)))
}

@Test func noPickBringsNoSong() {
    #expect(!WelcomeWait.songComing(.idle))
}

@Test func aPickThatEndedWithNoTrackInBringsNoSong() {
    #expect(!WelcomeWait.songComing(snapshot(.finished, total: 3, uploaded: 0, known: 0, failed: 3)))
}

@Test func aPickThatEndedWithTracksInStillBringsASong() {
    // The wall is read again at the end of a pick, and the song is picked from it then.
    #expect(WelcomeWait.songComing(snapshot(.finished, total: 3, uploaded: 2, known: 0, failed: 1)))
    #expect(WelcomeWait.songComing(snapshot(.finished, total: 3, uploaded: 0, known: 1, failed: 2)))
}

@Test func theWaitingLineNamesTheTrackInProgress() {
    #expect(WelcomeWait.trackLine(snapshot(.uploading, current: song)) == "Dancing Queen, ABBA")
    #expect(WelcomeWait.trackLine(snapshot(.checking)) == nil)
}

/// Between two tracks the snapshot has no track in progress for a moment. The strip keeps the last
/// track, so its cover does not change to the upload glyph and back.
@Test func betweenTwoTracksTheStripKeepsTheLastTrack() {
    let face = StripFace.of(snapshot(.uploading), last: song)
    #expect(face?.sleeve == .cover(trackId: "library:7"))
    #expect(face?.line2 == "Dancing Queen, ABBA")
}

@Test func theTrackInProgressComesBeforeTheLastTrack() {
    let next = UploadSnapshot.Current(trackId: "library:8", title: "SOS", artist: "ABBA", stage: .preparing, fraction: 0)
    #expect(StripFace.of(snapshot(.uploading, current: next), last: song)?.sleeve == .cover(trackId: "library:8"))
}

@Test func theStripTrackIsForgottenWhenTheUploadSettles() {
    var track = StripTrack()
    track.saw(snapshot(.uploading, current: song))
    track.saw(snapshot(.uploading))
    #expect(track.last == song)

    track.saw(snapshot(.paused(.person)))
    #expect(track.last == nil)
}

/// Tracks the account holds already pass in a moment. Each cover stays at least ``StripFace/coverHold``,
/// so a run of them does not flash past.
@Test func aCoverStaysAtLeastTheHold() {
    let now = ContinuousClock.now
    #expect(StripFace.coverWait(shownAt: nil, now: now) == .zero)
    #expect(StripFace.coverWait(shownAt: now - .milliseconds(300), now: now) == StripFace.coverHold - .milliseconds(300))
    #expect(StripFace.coverWait(shownAt: now - .seconds(5), now: now) == .zero)
}
