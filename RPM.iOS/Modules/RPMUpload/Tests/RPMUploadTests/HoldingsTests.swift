import Foundation
import Testing
import RPMKit
import RPMMedia
@testable import RPMUpload

private func track(_ id: String, sha: String, title: String? = "Jóga", artist: String? = "Björk",
                   album: String? = "Homogenic", seconds: Double = 305, source: TrackSource = .blob) -> CloudTrack {
    var tags = CloudTrackTags()
    tags.durationSeconds = seconds
    tags.trackNumber = 3
    return CloudTrack(rpmId: id, sha256: sha, title: title, artist: artist, album: album, tags: tags, source: source)
}

@Test func indexesCopiesByHash() {
    let holdings = Holdings(tracks: [track("a", sha: "s1"), track("b", sha: "s1", album: "Greatest Hits"), track("c", sha: "s2")])
    #expect(holdings.holds("s1"))
    #expect(!holdings.holds("s3"))
    #expect(holdings.copies(of: "s1").map(\.rpmId) == ["a", "b"])
    #expect(holdings.copies(of: "s1").first == StoredCopy(rpmId: "a", release: "tags:björk|homogenic", track: 3, disc: 0))
    #expect(holdings.copies(of: "s3").isEmpty)
}

@Test func addsWhatTheRunCompleted() {
    var holdings = Holdings(tracks: [])
    let copy = StoredCopy(rpmId: "new", release: "tags:björk|homogenic", track: 3, disc: 0)
    holdings.add(rpmId: "new", sha256: "s9", copy: copy,
                 song: SongKey(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 305))
    #expect(holdings.copies(of: "s9") == [copy])
    #expect(holdings.sameSong(title: "jóga ", artist: "BJÖRK", album: "homogenic", duration: 305.4, track: 0, disc: 0) == "new")
}

@Test func findsTheSameSongWithinOneSecond() {
    let holdings = Holdings(tracks: [track("a", sha: "s1", seconds: 305), track("b", sha: "s2", album: "", seconds: 200)])
    #expect(holdings.sameSong(title: " Jóga", artist: "björk", album: "HOMOGENIC", duration: 306, track: 0, disc: 0) == "a")
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 306.5, track: 0, disc: 0) == nil)
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: "", duration: 200, track: 0, disc: 0) == nil)
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: nil, duration: 200, track: 0, disc: 0) == nil)
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 0, track: 0, disc: 0) == nil)
}

@Test func anotherTrackNumberOnTheRecordIsNotTheSameSong() {
    var holdings = Holdings(tracks: [])
    let three = StoredCopy(rpmId: "three", release: "tags:björk|homogenic", track: 3, disc: 1)
    holdings.add(rpmId: "three", sha256: "s3", copy: three,
                 song: SongKey(title: "Interlude", artist: "Björk", album: "Homogenic", duration: 32))

    let interlude = { (track: Int, disc: Int) in
        holdings.sameSong(title: "Interlude", artist: "Björk", album: "Homogenic", duration: 32, track: track, disc: disc)
    }
    #expect(interlude(9, 1) == nil)
    #expect(interlude(3, 2) == nil)
    #expect(interlude(3, 1) == "three")
    #expect(interlude(0, 0) == "three")
    // From the listing: the stored track is number 3.
    let listed = Holdings(tracks: [track("a", sha: "s1")])
    #expect(listed.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 305, track: 4, disc: 0) == nil)
    #expect(listed.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 305, track: 3, disc: 0) == "a")
}

@Test func aStoredTrackWithNoLengthIsNeverTheSameSong() {
    let holdings = Holdings(tracks: [track("a", sha: "s1", seconds: 0)])
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 0.5, track: 0, disc: 0) == nil)
}

@Test func ignoresLinkedTracksForTheSameSong() {
    let holdings = Holdings(tracks: [track("a", sha: "s1", source: .linked)])
    #expect(holdings.sameSong(title: "Jóga", artist: "Björk", album: "Homogenic", duration: 305, track: 0, disc: 0) == nil)
    #expect(holdings.holds("s1"))
}

private let plain = CanonicalCopy(url: URL(fileURLWithPath: "/plain.mp3"), sha256: "plain", size: 10)
private let trimmed = CanonicalCopy(url: URL(fileURLWithPath: "/trimmed.mp3"), sha256: "trimmed", size: 10)

@Test func picksTheCopyTheAccountHolds() {
    let holdsPlain = Holdings(tracks: [track("a", sha: "plain")])
    #expect(CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: 576, holdings: holdsPlain) == plain)
    let holdsTrimmed = Holdings(tracks: [track("a", sha: "trimmed")])
    #expect(CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: 528, holdings: holdsTrimmed) == trimmed)
    let holdsBoth = Holdings(tracks: [track("a", sha: "trimmed"), track("b", sha: "plain")])
    #expect(CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: 576, holdings: holdsBoth) == plain)
}

@Test func picksTheTrimmedCopyForALameDelay() {
    let none = Holdings(tracks: [])
    #expect(CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: 576, holdings: none) == trimmed)
    #expect(CopyChoice.pick(plain: plain, trimmed: trimmed, startTrim: 528, holdings: none) == plain)
    #expect(CopyChoice.pick(plain: plain, trimmed: nil, startTrim: 576, holdings: none) == plain)
}
