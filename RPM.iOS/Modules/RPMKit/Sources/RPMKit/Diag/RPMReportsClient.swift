import Foundation

/// What a person wrote in the Send feedback window, before it is sent.
public struct FeedbackDraft: Sendable, Equatable {
    /// "problem", "idea" or "question" (`FeedbackChoices.kinds`).
    public var kind: String
    /// One of the values in `FeedbackAreas`.
    public var area: String
    public var message: String
    /// The screen as it was when the window opened, PNG. Nil when the person turned it off.
    public var screenshotPng: Data?
    /// The address an answer goes to, when the person is signed out and typed one.
    public var replyTo: String?

    public init(kind: String, area: String, message: String, screenshotPng: Data?, replyTo: String?) {
        self.kind = kind
        self.area = area
        self.message = message
        self.screenshotPng = screenshotPng
        self.replyTo = replyTo
    }

    /// Only a report with words in it can be sent: the server refuses an empty one.
    public var isSendable: Bool { !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The typed address trimmed, or nil when it is not one. The server's own rule
    /// (`ReplyAddress.Clean`): the server drops an address without this shape, and then nobody can
    /// answer by email.
    public static func replyAddress(typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 254, text.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]{2,}/) != nil
        else { return nil }
        return text
    }
}

/// One crashed run, kept on disk by `CrashOutbox` until it is sent.
public struct CrashDraft: Codable, Sendable, Equatable {
    /// "crash_" and 24 hex digits, the server's shape. Made when the crash is recorded, so a second
    /// send of the same crash is recognised as a duplicate.
    public let crashId: String
    public let crashedAt: Date
    /// The build that crashed, which may not be the build that sends the report.
    public let appVersion: String
    public let exception: String?
    public let systemReport: String?
    /// "metrickit", or nil for a run that only ended without going to the background.
    public let systemReportKind: String?
    /// The crashed run's log, when a full-scope build had one.
    public let recent: String?

    public init(crashId: String, crashedAt: Date, appVersion: String, exception: String?,
                systemReport: String?, systemReportKind: String?, recent: String?) {
        self.crashId = crashId
        self.crashedAt = crashedAt
        self.appVersion = appVersion
        self.exception = exception
        self.systemReport = systemReport
        self.systemReportKind = systemReportKind
        self.recent = recent
    }

    public static func newId() -> String {
        var bytes = [UInt8](repeating: 0, count: 12)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return "crash_" + bytes.map { String(format: "%02x", $0) }.joined()
    }
}

public enum ReportsError: Error, Equatable {
    /// A feedback report is already on its way. A second press of Send waits for that one instead
    /// of sending the same words twice.
    case busy
}

/// The ticket a feedback report became. The ticket page is
/// `https://rpmrpmrpm.com/tickets/<ticketId>`.
public struct SentTicket: Sendable, Equatable {
    public let ticketId: String
    /// The number staff and the emails use. 0 when the server did not send one.
    public let number: Int

    public init(ticketId: String, number: Int) {
        self.ticketId = ticketId
        self.number = number
    }

    public var page: URL { URL(string: "https://rpmrpmrpm.com/tickets/\(ticketId)")! }
}

/// One of the signed-in person's tickets, from `GET /tickets`, newest first.
public struct TicketSummary: Decodable, Sendable, Equatable, Identifiable {
    public let ticketId: String
    public let number: Int
    public let title: String
    /// "new", "answered" or "closed".
    public let status: String
    /// ISO 8601, as the server sends it. The list shows the status, not the time.
    public let updatedAt: String

    public var id: String { ticketId }
    public var page: URL { SentTicket(ticketId: ticketId, number: number).page }

    public init(ticketId: String, number: Int, title: String, status: String, updatedAt: String) {
        self.ticketId = ticketId
        self.number = number
        self.title = title
        self.status = status
        self.updatedAt = updatedAt
    }

    /// The string key for the status, or nil for a status this build does not know. The list then
    /// shows the ticket without one.
    public var statusKey: String? {
        switch status {
        case "new": "Feedback_TicketNew"
        case "answered": "Feedback_TicketAnswered"
        case "closed": "Feedback_TicketClosed"
        default: nil
        }
    }
}

/// `POST /errors/feedback`, `POST /errors/crash` and `GET /tickets`. The two posts take the app key
/// alone, so a person whose sign-in is the broken thing can still report it; the token is sent when
/// there is one.
///
/// Feedback asks for an answer, so it is always sent whole: log, screenshot and reply address. A
/// crash takes the `ReportScope`, and an anonymous crash has its log removed here, before anything
/// is encoded.
public actor RPMReportsClient {
    private let transport: Transport
    private let facts: DeviceFacts
    private let installId: String
    private var sendingFeedback = false

    public init(transport: Transport, facts: DeviceFacts, installId: String) {
        self.transport = transport
        self.facts = facts
        self.installId = installId
    }

    /// Sends one feedback report and returns the ticket it became. Throws `ReportsError.busy` while
    /// another is on its way, and the transport's error when the server did not take it.
    public func sendFeedback(_ draft: FeedbackDraft, recent: String?, at: Date) async throws -> SentTicket {
        guard !sendingFeedback else { throw ReportsError.busy }
        sendingFeedback = true
        defer { sendingFeedback = false }

        let answer = try await transport.send(
            "POST", "errors/feedback", body: Self.feedbackBody(draft, recent: recent, at: at,
                                                              facts: facts, installId: installId),
            as: Filed.self)
        // A server without tickets answers only the report's id.
        guard let id = answer.ticketId ?? answer.errorId, !id.isEmpty else {
            throw RPMError.decoding(Filed.NoId())
        }
        return SentTicket(ticketId: id, number: answer.number ?? 0)
    }

    /// The signed-in person's tickets. Nil when they could not be read, which the sheet shows as an
    /// error and not as an empty list.
    public func tickets() async -> [TicketSummary]? {
        try? await transport.get("tickets", as: [TicketSummary].self)
    }

    /// Sends one crash. Throws the transport's error when the server did not take it; the caller
    /// (`CrashOutbox`) decides from the error whether to keep the file.
    public func sendCrash(_ crash: CrashDraft, scope: ReportScope) async throws {
        try await transport.sendVoid(
            "POST", "errors/crash", body: Self.crashBody(crash, scope: scope, facts: facts, installId: installId))
    }

    struct Filed: Decodable {
        let errorId: String?
        let ticketId: String?
        let number: Int?

        struct NoId: Error {}
    }

    /// The server's `FeedbackReportRequest`.
    struct FeedbackBody: Encodable, Equatable {
        let kind, area, message, head, appVersion, platform, architecture, installId: String
        let recent: String?
        let screenshotPng: String?
        let atUtcTicks: Int64
        let replyTo: String?
        let scope: String
    }

    /// The server's `CrashReportRequest`.
    struct CrashBody: Encodable, Equatable {
        let crashId, head, appVersion, platform, architecture: String
        let crashedAtUtcTicks: Int64
        let installId: String
        let exception, systemReport, systemReportKind, recent, scope: String?
    }

    static func feedbackBody(_ d: FeedbackDraft, recent: String?, at: Date,
                             facts: DeviceFacts, installId: String) -> FeedbackBody {
        FeedbackBody(
            kind: d.kind, area: d.area, message: d.message, head: facts.head, appVersion: facts.appVersion,
            platform: facts.platform, architecture: facts.architecture, installId: installId,
            recent: recent,
            screenshotPng: d.screenshotPng?.base64EncodedString(),
            atUtcTicks: ticks(at),
            replyTo: d.replyTo,
            scope: "full")
    }

    static func crashBody(_ c: CrashDraft, scope: ReportScope, facts: DeviceFacts,
                          installId: String) -> CrashBody {
        CrashBody(
            crashId: c.crashId, head: facts.head, appVersion: c.appVersion, platform: facts.platform,
            architecture: facts.architecture, crashedAtUtcTicks: ticks(c.crashedAt), installId: installId,
            exception: c.exception, systemReport: c.systemReport, systemReportKind: c.systemReportKind,
            recent: scope.isFull ? c.recent : nil, scope: scope.wire)
    }

    /// .NET ticks (100 ns since 0001-01-01 UTC), which is how the server reads times from clients.
    static func ticks(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 10_000_000).rounded()) + 621_355_968_000_000_000
    }
}
