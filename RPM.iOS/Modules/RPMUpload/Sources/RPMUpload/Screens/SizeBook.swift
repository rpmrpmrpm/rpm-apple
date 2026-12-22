import Foundation

/// The worked-out sizes of the music library's songs. MediaPlayer gives no file size, so each one is
/// measured (`MusicLibrary.estimatedBytes(of:)` on the phone), which takes a while on a large library.
/// A song is measured once per launch.
public actor SizeBook {
    private let measure: @Sendable (LibraryItem) async -> Int64
    private var sizes: [UInt64: Int64] = [:]

    public init(measure: @escaping @Sendable (LibraryItem) async -> Int64) {
        self.measure = measure
    }

    /// The running total of the readable songs' sizes: the songs measured already at once, then one more
    /// song at a time. Ends when every readable song is measured.
    public func fill(_ items: [LibraryItem]) -> AsyncStream<Int64> {
        let readable = items.filter(\.isReadable)
        let known = readable.reduce(Int64(0)) { $0 + (sizes[$1.persistentID] ?? 0) }
        let missing = readable.filter { sizes[$0.persistentID] == nil }
        let measure = measure
        return AsyncStream { continuation in
            let task = Task {
                var total = known
                if missing.isEmpty || known > 0 { continuation.yield(total) }
                for item in missing {
                    if Task.isCancelled { break }
                    let bytes = max(0, await measure(item))
                    await self.keep(bytes, for: item.persistentID)
                    total += bytes
                    continuation.yield(total)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The songs with their sizes. A song not measured yet gets the mean of those measured, so the time
    /// left is not too short when Upload is pressed before every song is measured; 0 when none is.
    public func sized(_ items: [LibraryItem]) -> [LibraryItem] {
        let mean = sizes.isEmpty ? 0 : sizes.values.reduce(0, +) / Int64(sizes.count)
        return items.map { $0.with(estimatedBytes: sizes[$0.persistentID] ?? mean) }
    }

    private func keep(_ bytes: Int64, for id: UInt64) {
        sizes[id] = bytes
    }
}
