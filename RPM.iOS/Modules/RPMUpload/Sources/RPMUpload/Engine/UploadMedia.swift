import Foundation
import RPMMedia

/// What the engine asks of the media module. `MediaModule` is the real one; the tests use a fake.
public protocol UploadMedia: Sendable {
    func canonical(of source: URL, to output: URL) async throws -> CanonicalCopy
    func canonical(ofRawMP3 source: URL, to output: URL, trims: GaplessTrims) async throws -> CanonicalCopy
    func tags(of file: URL) async throws -> FileTags
    func fingerprint(of file: URL) async throws -> Fingerprint
    func rendition(of file: URL, to output: URL, kilobits: Int, seconds: Double) async throws
    func loudness(of file: URL) async throws -> Loudness?
}

extension MediaModule: UploadMedia {}
