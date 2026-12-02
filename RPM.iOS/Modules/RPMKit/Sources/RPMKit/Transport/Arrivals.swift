import Foundation
import os

/// Tells listeners that a store now holds the whole answer for a key, after it gave out a partial
/// one. A screen that showed the part listens and reads the store again for that key.
///
/// Each ``stream()`` is one listener. A listener that stops iterating is removed.
public final class Arrivals<Key: Sendable>: Sendable {
    private let listeners = OSAllocatedUnfairLock<[UUID: AsyncStream<Key>.Continuation]>(initialState: [:])

    public init() {}

    /// A new listener. Holds the 64 newest keys it has not read yet.
    public func stream() -> AsyncStream<Key> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Key>.makeStream(bufferingPolicy: .bufferingNewest(64))
        continuation.onTermination = { [weak self] _ in
            _ = self?.listeners.withLock { $0.removeValue(forKey: id) }
        }
        listeners.withLock { $0[id] = continuation }
        return stream
    }

    public func send(_ key: Key) {
        for listener in listeners.withLock({ Array($0.values) }) {
            listener.yield(key)
        }
    }
}
