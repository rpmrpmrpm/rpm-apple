import Foundation

/// Hands each track to the reader for where it comes from.
public struct AnyReader: TrackReader {
    let library: any TrackReader
    let files: any TrackReader

    public init(library: any TrackReader, files: any TrackReader) {
        self.library = library
        self.files = files
    }

    public func prepare(_ track: QueuedTrack, in folder: URL, media: any UploadMedia) async throws -> PreparedTrack {
        switch track.origin {
        case .library: try await library.prepare(track, in: folder, media: media)
        case .file: try await files.prepare(track, in: folder, media: media)
        }
    }
}
