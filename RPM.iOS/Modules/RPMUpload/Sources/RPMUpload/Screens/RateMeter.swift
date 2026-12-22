import Foundation

/// The rate the audio was sent at lately, for "about 35 minutes left".
///
/// It is fed the snapshot's `sentBytes`, which counts from the start of a run. The rate is taken over
/// the last 60 seconds. A stretch of more than 30 seconds without a byte (a pause, a wait for Wi-Fi)
/// starts it again, so a pause does not make the time left grow; so does a count that goes down, which
/// is a new run. There is no rate until 10 seconds of sending have been seen.
public struct RateMeter: Sendable {
    private struct Sample: Sendable {
        let sent: Int64
        let at: Duration
    }

    private var samples: [Sample] = []
    /// When the count last grew.
    private var lastGrowth: Duration?

    static let window: Duration = .seconds(60)
    static let gap: Duration = .seconds(30)
    static let least: Duration = .seconds(10)

    public init() {}

    public mutating func note(sent: Int64, at time: Duration) {
        if let last = samples.last {
            if sent < last.sent {
                samples = []
                lastGrowth = nil
            } else if sent > last.sent {
                if let grew = lastGrowth, time - grew > Self.gap {
                    // The bytes before this sample were sent before the stretch without any.
                    samples = [last]
                }
                lastGrowth = time
            }
        }
        samples.append(Sample(sent: sent, at: time))
        samples.removeAll { time - $0.at > Self.window }
    }

    /// The seconds the bytes left take at the rate seen, or nil when there is no rate yet or nothing is
    /// left.
    public func secondsLeft(_ bytesLeft: Int64) -> Double? {
        guard bytesLeft > 0, let first = samples.first, let last = samples.last, last.at - first.at >= Self.least,
              last.sent > first.sent else { return nil }
        let seconds = Self.seconds(last.at - first.at)
        let rate = Double(last.sent - first.sent) / seconds
        return Double(bytesLeft) / rate
    }

    private static func seconds(_ duration: Duration) -> Double {
        let (whole, fraction) = duration.components
        return Double(whole) + Double(fraction) / 1e18
    }
}
