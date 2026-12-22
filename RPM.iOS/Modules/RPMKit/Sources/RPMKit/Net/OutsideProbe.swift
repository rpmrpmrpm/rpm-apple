import Foundation

/// Asks hosts outside rpm whether the internet carries traffic.
///
/// The path that `NWPathMonitor` reports only says that an interface is up. With weak mobile
/// reception, or on Wi-Fi whose line is down, the path says `.satisfied` and nothing gets through.
/// A failed request to rpm cannot tell the two apart either: rpm's own service can be down while the
/// internet works. So the question "does the internet work?" is asked of somebody else.
///
/// A protocol so that a test can decide the answer. ``NetworkReach`` asks it only after a request
/// failed, and when the player waits for the network: never while everything works.
public protocol OutsideProbe: Sendable {
    /// Whether any of the hosts answered. **It never throws**: a probe that failed is a probe that
    /// said no.
    func anyoneAnswers() async -> Bool
}

/// What one probe found, and when.
public struct Sighting: Sendable, Equatable {
    /// When the answer arrived.
    public let at: ContinuousClock.Instant

    /// Whether anybody outside answered.
    public let answered: Bool

    public init(at: ContinuousClock.Instant, answered: Bool) {
        self.at = at
        self.answered = answered
    }
}

/// The pages iOS itself loads to check a network for a sign-in page. The phone already asks them,
/// so using them tells no new company that the phone exists.
///
/// The two are asked at the same time and the first answer wins. **Any HTTP answer counts**, even
/// an error page: an answer means the internet carried the request there and back. Only a failure
/// to get any answer within ``limit`` means it did not.
public struct ApplePages: OutsideProbe {
    static let pages = [
        URL(string: "https://captive.apple.com/hotspot-detect.html")!,
        URL(string: "https://www.apple.com/library/test/success.html")!,
    ]

    /// The longest one page may take. A network that is going to answer does so well inside this,
    /// and the player is waiting for the answer.
    static let limit: TimeInterval = 3

    private let session: URLSession

    public init() {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = Self.limit
        settings.timeoutIntervalForResource = Self.limit
        settings.waitsForConnectivity = false
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        TestProxy.apply(to: settings)
        session = URLSession(configuration: settings)
    }

    public func anyoneAnswers() async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            for page in Self.pages {
                group.addTask { await answers(page) }
            }
            for await answered in group where answered {
                group.cancelAll()
                return true
            }
            return false
        }
    }

    private func answers(_ page: URL) async -> Bool {
        let request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: Self.limit)
        do {
            let (_, response) = try await session.data(for: request)
            return response is HTTPURLResponse
        } catch {
            return false
        }
    }
}
