import Foundation
import RPMMedia

/// Reads a picked file in place, through its bookmark.
public struct FileReader: TrackReader {
    public init() {}

    public func prepare(_ track: QueuedTrack, in folder: URL, media: any UploadMedia) async throws -> PreparedTrack {
        guard case .file(let bookmark) = track.origin else {
            throw FileReadError(description: "The track is not a picked file.")
        }
        var stale = false
        let base = try URL(resolvingBookmarkData: bookmark.data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        let accessing = base.startAccessingSecurityScopedResource()
        let close: @Sendable () -> Void = { if accessing { base.stopAccessingSecurityScopedResource() } }
        do {
            let file = bookmark.child.map { base.appendingPathComponent($0) } ?? base
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw FileReadError(description: "The file is no longer there.")
            }
            let read = try await media.tags(of: file)
            // No title is made up here: without one, Filing uses the file name.
            return PreparedTrack(audio: .file(file, extension: "." + file.pathExtension.lowercased()),
                                 originalSize: Int64(size), tags: FileTagReader.tags(read), cover: read.picture,
                                 close: close)
        } catch {
            close()
            throw error
        }
    }
}

public struct FileReadError: Error, CustomStringConvertible {
    public let description: String
}
