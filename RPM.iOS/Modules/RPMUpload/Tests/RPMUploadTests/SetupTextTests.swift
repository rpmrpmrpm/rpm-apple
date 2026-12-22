import Foundation
import Testing
import RPMKit
@testable import RPMUpload

// The welcome's music step: the tiles' lines, the storage line and the upload key.

private let count = LibraryCount(readable: 1284, protected: 312, notDownloaded: 48, estimatedBytes: 0)

@Test func beforeAccessTheTileAsks() {
    #expect(SetupText.libraryLines(count: nil, bytes: nil, access: .notAsked) == [Loc.get("Upload_LibraryAccess")])
    #expect(SetupText.accessKey(.notAsked) == .ask)
}

@Test func refusedAccessOpensSettings() {
    #expect(SetupText.libraryLines(count: nil, bytes: nil, access: .refused) == [Loc.get("Upload_LibraryAccess")])
    #expect(SetupText.accessKey(.refused) == .openSettings)
    #expect(SetupText.accessKey(.granted) == nil)
}

@Test func grantedShowsCountAndSize() {
    let size: Int64 = 6_657_199_308
    let lines = SetupText.libraryLines(count: LibraryCount(readable: 1284, protected: 0, notDownloaded: 0, estimatedBytes: 0),
                                       bytes: size, access: .granted)
    #expect(lines == [Loc.get("Upload_TracksSize", 1284.formatted(), SizeText.of(size))])
}

@Test func theSizeIsLeftOutUntilItIsKnown() {
    let lines = SetupText.libraryLines(count: LibraryCount(readable: 1284, protected: 0, notDownloaded: 0, estimatedBytes: 0),
                                       bytes: nil, access: .granted)
    #expect(lines == [Loc.get("Upload_CanBeUploaded", 1284.formatted())])
}

@Test func protectedAndNotDownloadedLinesOnlyWhenThereAreSome() {
    let lines = SetupText.libraryLines(count: count, bytes: 100, access: .granted)
    #expect(lines == [Loc.get("Upload_TracksSize", 1284.formatted(), SizeText.of(100)),
                      Loc.get("Upload_ProtectedCount", "312"),
                      Loc.get("Upload_NotDownloadedCount", "48")])
    #expect(SetupText.showsOpenMusic(count))
    #expect(!SetupText.showsOpenMusic(LibraryCount(readable: 1, protected: 1, notDownloaded: 0, estimatedBytes: 0)))
}

@Test func aLibraryThatCannotBeReadSaysNothingAboutCounts() {
    #expect(SetupText.libraryLines(count: nil, bytes: nil, access: .granted) == [])
}

@Test func filesLine() {
    #expect(SetupText.filesLine(nil) == nil)
    #expect(SetupText.filesLine(FilePickResult(tracks: [], refused: 2, bytes: 0)) == nil)
    let picked = FilePickResult(tracks: [QueuedTrack(origin: .file(FileBookmark(data: Data([1]), child: nil)), name: "a.flac",
                                                     facts: nil)], refused: 0, bytes: 2_000_000)
    #expect(SetupText.filesLine(picked) == Loc.get("Upload_TracksSizeOne", SizeText.of(2_000_000)))
}

@Test func usedAfterAddsThePick() {
    let quota = CloudQuota(usedBytes: 1_000, quotaBytes: 25_000, fileCount: 0, unlimited: false, supporter: false,
                           tester: false, store: nil)
    #expect(SetupText.usedAfter(quota: quota, adding: 500) == Loc.get("Upload_UsedAfter", SizeText.of(1_500), SizeText.of(25_000)))
    #expect(SetupText.usedAfter(quota: nil, adding: 500) == nil)
    let unlimited = CloudQuota(usedBytes: 1_000, quotaBytes: 0, fileCount: 0, unlimited: true, supporter: true,
                               tester: false, store: nil)
    #expect(SetupText.usedAfter(quota: unlimited, adding: 500) == nil)
}

@Test func nothingToUploadDimsTheKey() {
    let key = SetupText.uploadKey(tracks: 0)
    #expect(key.label == Loc.get("Upload_UploadCount", "0"))
    #expect(!key.enabled)
}

@Test func oneTrackUsesTheOneUploadKey() {
    #expect(SetupText.uploadKey(tracks: 1).label == Loc.get("Upload_UploadCountOne"))
    #expect(SetupText.uploadKey(tracks: 1284).label == Loc.get("Upload_UploadCount", 1284.formatted()))
    #expect(SetupText.uploadKey(tracks: 1284).enabled)
}
