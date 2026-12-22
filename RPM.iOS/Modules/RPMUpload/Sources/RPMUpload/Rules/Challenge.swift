import CryptoKit
import Foundation
import RPMKit

/// The answer to the store's challenge: SHA-256 over the nonce and then the bytes of each range. Only
/// someone who holds the file can answer, which is what stops the shared store from handing out music
/// for knowing a hash.
public enum Challenge {
    public struct OutsideFile: Error, Equatable {}

    /// Lower-case hex, one answer per range. The ranges are read from the file one at a time, so a large
    /// file is never loaded whole.
    public static func answers(file: URL, nonce: Data, ranges: [ByteRange]) throws -> [String] {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = Int64(try handle.seekToEnd())

        return try ranges.map { range in
            guard range.offset >= 0, range.length > 0, range.offset + range.length <= size else {
                throw OutsideFile()
            }
            var hash = SHA256()
            hash.update(data: nonce)
            try handle.seek(toOffset: UInt64(range.offset))
            var left = range.length
            while left > 0 {
                let part = try handle.read(upToCount: Int(min(left, 1 << 20))) ?? Data()
                // The file became shorter while it was read.
                guard !part.isEmpty else { throw OutsideFile() }
                hash.update(data: part)
                left -= Int64(part.count)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }
}
