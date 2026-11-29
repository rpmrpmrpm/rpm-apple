import Foundation

/// Why the reader reports something: the one choice the report sheet asks for before it can be sent. The raw value
/// is the `reason` sent to `POST reports`, as the server lists them (`ReportReasons` in the cloud API); the order of
/// the cases is the order on the sheet. The Android app's list is the same; change both.
public enum RPMReportReason: String, CaseIterable, Sendable, Identifiable {
    case spam
    case harassment
    case hate
    case sexual
    case violence
    case impersonation
    case selfHarm = "selfharm"
    case other

    public var id: String { rawValue }

    /// The string key of the choice on the sheet. A key, not a sentence, so a test can read it without the string
    /// table, as ``RPMNameTrouble`` does.
    public var key: String {
        switch self {
        case .spam: "Report_ReasonSpam"
        case .harassment: "Report_ReasonHarassment"
        case .hate: "Report_ReasonHate"
        case .sexual: "Report_ReasonSexual"
        case .violence: "Report_ReasonViolence"
        case .impersonation: "Report_ReasonImpersonation"
        case .selfHarm: "Report_ReasonSelfHarm"
        case .other: "Report_ReasonOther"
        }
    }

    /// The longest note the server takes with a report, in characters.
    public static let longestNote = 2_000

    /// The reader's note as it is sent: trimmed, at most ``longestNote`` characters, and nil when nothing is left,
    /// so the report carries no `note` at all.
    public static func note(_ typed: String) -> String? {
        let note = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longestNote))
        return note.isEmpty ? nil : note
    }
}
