import Foundation

/// What the rpm API says about an answer: whether it is only part of one, and how long to wait
/// before asking again.
///
/// A partial answer carries `X-RPM-Partial` and `Retry-After`; a whole answer carries neither. The
/// API also lists the pending parts in the body (`pending`). It sets that list exactly when it sets
/// the header, so the header alone is read. The matching code on the other heads is `AnswerMarks` in
/// RPM.Core and in the Android core.
public struct AnswerMarks: Sendable, Equatable {
    public static let partialHeader = "X-RPM-Partial"

    /// The wait when the API names none, or names one that cannot be read.
    public static let defaultWait: TimeInterval = 5

    /// The shortest wait: a zero or a date in the past must not make a loop of requests.
    public static let minWait: TimeInterval = 1

    /// The longest wait. Play counts say 31 seconds; nothing the API asks takes longer.
    public static let maxWait: TimeInterval = 60

    public let partial: Bool
    public let retryAfter: TimeInterval

    public init(partial: Bool, retryAfter: TimeInterval) {
        self.partial = partial
        self.retryAfter = retryAfter
    }

    public static func of(_ http: HTTPURLResponse, now: Date = Date()) -> AnswerMarks {
        AnswerMarks(partial: http.value(forHTTPHeaderField: partialHeader) != nil,
                    retryAfter: wait(http.value(forHTTPHeaderField: "Retry-After"), now: now))
    }

    /// The Retry-After header as a wait: seconds, or an HTTP date. Kept between ``minWait`` and
    /// ``maxWait``.
    public static func wait(_ header: String?, now: Date) -> TimeInterval {
        var named: TimeInterval?
        if let text = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
            if let seconds = Int(text) {
                named = TimeInterval(seconds)
            } else if let date = httpDate.date(from: text) {
                named = date.timeIntervalSince(now)
            }
        }
        return min(max(named ?? defaultWait, minWait), maxWait)
    }

    private static let httpDate: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return format
    }()
}

/// An answer from the rpm API that may be only part of one.
///
/// Show ``value`` at once. Keep it (in memory, on disk) only when ``partial`` is false: a partial
/// answer kept as whole would hide the rest for as long as it is kept. ``later`` is the one re-ask
/// after the wait the API names. It is not cancelled with the screen that caused it, so its answer can
/// be kept for the next screen. It gives nil when the re-ask was not answered.
public struct Marked<Value: Sendable>: Sendable {
    public let value: Value
    public let partial: Bool

    /// The re-ask, for a first partial answer. Nil for a whole answer and for the re-ask's own answer:
    /// there is only one re-ask.
    public let later: Task<Marked<Value>?, Never>?

    public init(value: Value, partial: Bool, later: Task<Marked<Value>?, Never>?) {
        self.value = value
        self.partial = partial
        self.later = later
    }

    /// The value changed by `change`, with the same marks, and the re-ask changed too.
    public func map<U: Sendable>(_ change: @escaping @Sendable (Value) -> U) -> Marked<U> {
        Marked<U>(value: change(value), partial: partial,
                  later: later.map { task in Task { await task.value?.map(change) } })
    }
}

/// Ids of rpm's own records. The API gives them only to an app that sends `X-RPM-Entries: rpm`.
/// They start with ``rpmPrefix`` and are not MusicBrainz ids: they never go into a MusicBrainz tag
/// or field. They may be sent back to the rpm API, which knows them.
public enum EntryIds {
    public static let header = "X-RPM-Entries"
    public static let rpmPrefix = "rpm-"

    public static func isRpm(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(rpmPrefix)
    }

    /// `id` where it may stand in a MusicBrainz field, else nil.
    public static func musicBrainzOnly(_ id: String?) -> String? {
        isRpm(id) ? nil : id
    }
}
