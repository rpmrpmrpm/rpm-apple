import Foundation
import Testing
@testable import RPMUpload

// The time left: the audio still to send over the rate it went at lately.

@Test func noRateUntilTenSecondsOfSending() {
    var meter = RateMeter()
    meter.note(sent: 0, at: .seconds(0))
    meter.note(sent: 1000, at: .seconds(5))
    #expect(meter.secondsLeft(1000) == nil)

    meter.note(sent: 2000, at: .seconds(10))
    #expect(meter.secondsLeft(1000) == 5)
}

@Test func theRateIsOverTheLastSixtySeconds() {
    var meter = RateMeter()
    meter.note(sent: 0, at: .seconds(0))
    meter.note(sent: 300_000, at: .seconds(30))
    meter.note(sent: 600_000, at: .seconds(60))
    meter.note(sent: 630_000, at: .seconds(90))
    meter.note(sent: 660_000, at: .seconds(120))

    #expect(meter.secondsLeft(60_000) == 60)
}

@Test func aPauseDoesNotCountAsSlow() {
    var meter = RateMeter()
    meter.note(sent: 0, at: .seconds(0))
    meter.note(sent: 100_000, at: .seconds(10))
    meter.note(sent: 100_000, at: .seconds(50))
    meter.note(sent: 200_000, at: .seconds(60))

    #expect(meter.secondsLeft(100_000) == 10)
}

@Test func aNewRunStartsTheMeterAgain() {
    var meter = RateMeter()
    meter.note(sent: 0, at: .seconds(0))
    meter.note(sent: 100_000, at: .seconds(20))
    meter.note(sent: 0, at: .seconds(25))

    #expect(meter.secondsLeft(100) == nil)
}

@Test func nothingLeftIsNoTime() {
    var meter = RateMeter()
    meter.note(sent: 0, at: .seconds(0))
    meter.note(sent: 100_000, at: .seconds(20))
    #expect(meter.secondsLeft(0) == nil)
}
