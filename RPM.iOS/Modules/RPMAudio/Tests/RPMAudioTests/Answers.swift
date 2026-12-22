import Foundation
import RPMKit

/// An outside probe with a fixed answer, so no test in this package asks a real host whether the
/// internet works.
struct Answers: OutsideProbe {
    let answered: Bool

    func anyoneAnswers() async -> Bool { answered }
}

/// An outside probe whose answer a test changes while the player runs: the network going away
/// and coming back, as the probe sees it.
final class OutsideSwitch: OutsideProbe, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: Bool
    private var asked = 0

    init(answering: Bool) { answers = answering }

    var answering: Bool {
        get { lock.withLock { answers } }
        set { lock.withLock { answers = newValue } }
    }

    /// How many times the probe was asked.
    var timesAsked: Int { lock.withLock { asked } }

    func anyoneAnswers() async -> Bool {
        lock.withLock {
            asked += 1
            return answers
        }
    }
}
