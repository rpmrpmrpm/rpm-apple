import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// The texts of the upload sheet.

private func snapshot(sent: Int64, left: Int64, failed: [UploadSnapshot.Failed] = []) -> UploadSnapshot {
    UploadSnapshot(phase: .uploading, total: 10, uploaded: 4, known: 0, failed: failed, current: nil, sentBytes: 0,
                   pickSentBytes: sent, bytesLeft: left, quota: nil, continuing: false, overMobileData: false, source: .library)
}

private func failed(_ n: Int, _ reason: String, permanent: Bool) -> [UploadSnapshot.Failed] {
    (0..<n).map { .init(trackId: "\(reason)\($0)", title: "\(reason) \($0)", reason: reason, permanent: permanent) }
}

@Test func theProgressLineCountsThePick() {
    #expect(SheetText.progress(snapshot(sent: 0, left: 0)) == Loc.get("CloudChip_CountUpload", "4", "10"))
}

@Test func sizesWithoutARateLeaveTheTimeOut() {
    let gb: Int64 = 1 << 30
    #expect(SheetText.sizes(snapshot(sent: 2 * gb, left: 4 * gb), secondsLeft: nil)
            == Loc.get("Upload_SizeOf", SizeText.of(2 * gb), SizeText.of(6 * gb)))
}

@Test func sizesWithARate() {
    #expect(SheetText.sizes(snapshot(sent: 100, left: 200), secondsLeft: 2100)
            == Loc.get("Upload_SizeLeft", SizeText.of(100), SizeText.of(300), SheetText.time(2100)))
}

@Test func theTimeIsInWholeMinutesAndAtMostTwoUnits() {
    #expect(SheetText.time(2100) == SheetText.time(2100 - 59))
    #expect(SheetText.time(10) == SheetText.time(60))
    #expect(SheetText.time(3 * 3600 + 600).contains("3"))
    #expect(!SheetText.time(3 * 3600 + 600 + 7).contains("7"))
}

@Test func failuresGroupByReasonPermanentFirst() {
    let groups = SheetText.groups(failed(2, "Cloud_FailUnknown", permanent: false)
                                  + failed(7, "Cloud_FailUnreadable", permanent: true)
                                  + failed(3, "Cloud_FailChannels", permanent: true))

    #expect(groups.map(\.reason) == ["Cloud_FailUnreadable", "Cloud_FailChannels", "Cloud_FailUnknown"])
    #expect(groups[0].title == Loc.get("Upload_ReasonCount", Loc.get("Cloud_FailUnreadable"), "7"))
    #expect(groups[0].titles == ["Cloud_FailUnreadable 0", "Cloud_FailUnreadable 1"])
    #expect(groups[0].more == Loc.get("Upload_AndMore", "5"))
    #expect(groups[0].line == nil)
    #expect(groups[2].more == nil)
}

@Test func theChannelsGroupHasItsLine() {
    let groups = SheetText.groups(failed(3, "Cloud_FailChannels", permanent: true))
    #expect(groups.first?.line == Loc.get("Upload_ChannelsLine"))
    #expect(groups.first?.tryAgain == false)
}

@Test func onlyANonPermanentGroupOffersTryAgain() {
    let groups = SheetText.groups(failed(2, "Cloud_FailUnknown", permanent: false))
    #expect(groups.first?.tryAgain == true)
    #expect(groups.first?.line == Loc.get("Upload_TryAgainLine"))
}

@Test func aFailedTrackWithoutATitleIsLeftOutOfTheTitles() {
    let groups = SheetText.groups([.init(trackId: "x", title: nil, reason: "Cloud_FailUnknown", permanent: false)])
    #expect(groups.first?.titles == [])
    #expect(groups.first?.title == Loc.get("Upload_ReasonCount", Loc.get("Cloud_FailUnknown"), "1"))
}

@Test func aFullStoreShowsTheUploadsQuotaBeforeTheAccounts() {
    let account = CloudQuota.used(400, of: 100_000)
    let upload = CloudQuota.used(100_000, of: 100_000)
    var s = snapshot(sent: 0, left: 0)

    #expect(SheetText.storeQuota(s, account: account) == account)
    s = UploadSnapshot(phase: .storageFull, total: 10, uploaded: 4, known: 0, failed: [], current: nil, sentBytes: 0,
                       pickSentBytes: 0, bytesLeft: 0, quota: upload, continuing: false, overMobileData: false, source: .library)
    #expect(SheetText.storeQuota(s, account: account) == upload)
    #expect(SheetText.storeQuota(s, account: nil) == upload)
}

@Test func theSheetSaysWhyNothingIsSent() {
    func status(_ phase: UploadSnapshot.Phase) -> String? {
        SheetText.status(UploadSnapshot(phase: phase, total: 10, uploaded: 4, known: 0, failed: [], current: nil,
                                        sentBytes: 0, pickSentBytes: 0, bytesLeft: 0, quota: nil, continuing: false,
                                        overMobileData: false, source: .library))
    }
    #expect(status(.checking) == Loc.get("CloudChip_SummaryPreparingUpload"))
    #expect(status(.waiting(.wifi)) == Loc.get("Upload_WaitingWifi"))
    #expect(status(.waiting(.network)) == Loc.get("Upload_WaitingNetwork"))
    #expect(status(.waiting(.listing)) == Loc.get("Upload_WaitingService"))
    #expect(status(.waiting(.service)) == Loc.get("Upload_WaitingService"))
    #expect(status(.uploading) == nil)
    #expect(status(.paused(.person)) == nil)
}
