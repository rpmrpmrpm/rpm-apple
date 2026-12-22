import RPMKit

/// An outside probe with a fixed answer, so no test in this package asks a real host whether the
/// internet works.
struct Answers: OutsideProbe {
    let answered: Bool

    func anyoneAnswers() async -> Bool { answered }
}
