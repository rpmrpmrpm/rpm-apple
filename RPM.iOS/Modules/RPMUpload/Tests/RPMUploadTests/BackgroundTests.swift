import Foundation
import Testing
@testable import RPMUpload

// The progress the system shows for a continued upload, and the phases at which it ends.

private func snapshot(uploaded: Int = 0, known: Int = 0, failed: Int = 0, total: Int = 10, fraction: Double? = nil,
                      phase: UploadSnapshot.Phase = .uploading) -> UploadSnapshot {
    UploadSnapshot(phase: phase, total: total, uploaded: uploaded, known: known,
                   failed: (0..<failed).map { .init(trackId: "f\($0)", title: nil, reason: "Cloud_FailUnknown", permanent: false) },
                   current: fraction.map { .init(trackId: "c", title: nil, artist: nil, stage: .uploading, fraction: $0) },
                   sentBytes: 0, bytesLeft: 0, quota: nil, continuing: false, overMobileData: false, source: .library)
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
