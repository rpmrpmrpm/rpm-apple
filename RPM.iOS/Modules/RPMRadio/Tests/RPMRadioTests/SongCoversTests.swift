import Testing
import Foundation
import RPMKit
@testable import RPMRadio

private let song = SongAsk(artist: "Govinda", title: "Myself")
private let cover = URL(string: "https://img.example.com/c.jpg")!

/// The answers the API gives, in order, and the waits asked for, so a test does not sleep.
private final class Script: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [SongCoverAnswer]
    private(set) var asked = 0
    private(set) var waits: [TimeInterval] = []

    init(_ answers: [SongCoverAnswer]) { self.answers = answers }

    func next() -> SongCoverAnswer {
        lock.withLock {
            asked += 1
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
    }

    func wait(_ seconds: TimeInterval) { lock.withLock { waits.append(seconds) } }
    var counts: (asked: Int, waits: [TimeInterval]) { lock.withLock { (asked, waits) } }
}

private func covers(_ script: Script) -> SongCovers {
    SongCovers(ask: { _ in script.next() }, wait: { script.wait($0) })
}

/// A busy answer is asked once more after the API's own Retry-After, and a cover found then is kept.
@Test func aBusySongIsAskedOnceMoreAfterTheNamedWait() async {
    let script = Script([.busy(retryAfter: 9), .found(cover)])
    let store = covers(script)

    #expect(await store.cover(song) == cover)
    #expect(script.counts.asked == 2)
    #expect(script.counts.waits == [9])
    #expect(await store.cover(song) == cover)
    #expect(script.counts.asked == 2)
}

/// Busy twice is not kept as "no cover": the next play of the song asks again.
@Test func aSongStillBusyAfterTheReAskIsNotKept() async {
    let script = Script([.busy(retryAfter: 2)])
    let store = covers(script)

    #expect(await store.cover(song) == nil)
    #expect(script.counts.asked == 2)
    #expect(await store.cover(song) == nil)
    #expect(script.counts.asked == 4)
}

/// "No cover" from a whole answer is kept.
@Test func noCoverIsKept() async {
    let script = Script([.none])
    let store = covers(script)

    #expect(await store.cover(song) == nil)
    #expect(await store.cover(song) == nil)
    #expect(script.counts.asked == 1)
    #expect(script.counts.waits.isEmpty)
}
