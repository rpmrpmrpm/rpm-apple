import Foundation

/// The pick's tracks that wait to be uploaded, for the sheet. Only the first rows are kept, because a
/// pick can hold thousands of tracks; `count` is of all of them.
public struct UploadWaiting: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let trackId: String
        public let title: String?
        public let artist: String?
        /// The estimated size of the audio.
        public let bytes: Int64

        public init(trackId: String, title: String?, artist: String?, bytes: Int64) {
            self.trackId = trackId
            self.title = title
            self.artist = artist
            self.bytes = bytes
        }
    }

    /// The first waiting tracks, in the order they are sent.
    public let rows: [Row]
    public let count: Int

    public static let none = UploadWaiting(rows: [], count: 0)

    public init(rows: [Row], count: Int) {
        self.rows = rows
        self.count = count
    }

    /// Without the track in progress, which the sheet shows on its own row. The track in progress is
    /// always one of the waiting tracks, because a track stays waiting until it is done or failed.
    public func without(_ current: String?) -> UploadWaiting {
        guard let current else { return self }
        return UploadWaiting(rows: rows.filter { $0.trackId != current }, count: max(0, count - 1))
    }
}
