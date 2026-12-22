import Foundation

public struct FilePickResult: Sendable, Equatable {
    public let tracks: [QueuedTrack]
    /// Audio files rpm cloud cannot store, so they were not queued.
    public let refused: Int
    /// The size of the queued files.
    public let bytes: Int64

    public init(tracks: [QueuedTrack], refused: Int, bytes: Int64) {
        self.tracks = tracks
        self.refused = refused
        self.bytes = bytes
    }
}

/// Turns what the document picker gives into queued tracks. The files stay where they are: a queued
/// track holds a bookmark, of the file itself or of the picked folder with the path under it.
public enum FilePick {
    /// The web's list of audio extensions.
    public static let audioExtensions: Set<String> = [".mp3", ".m4a", ".aac", ".flac", ".ogg", ".oga", ".opus", ".wav",
                                                      ".aif", ".aiff", ".wma", ".alac", ".ape", ".wv", ".mpc"]
    /// Audio that the store does not accept.
    public static let cannotStore: Set<String> = [".alac", ".ape", ".mpc"]

    /// The audio in the picked files and folders, in the order they were picked and by path inside each
    /// folder. Names that start with "." are skipped.
    public static func tracks(from urls: [URL]) throws -> FilePickResult {
        var tracks: [QueuedTrack] = []
        var refused = 0
        var bytes: Int64 = 0

        func take(_ name: String, size: Int64, bookmark: FileBookmark) {
            guard !name.hasPrefix(".") else { return }
            let ext = "." + (name as NSString).pathExtension.lowercased()
            guard audioExtensions.contains(ext) else { return }
            if cannotStore.contains(ext) {
                refused += 1
                return
            }
            tracks.append(QueuedTrack(origin: .file(bookmark), name: name, facts: nil))
            bytes += size
        }

        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            guard values.isDirectory == true else {
                take(url.lastPathComponent, size: Int64(values.fileSize ?? 0), bookmark: FileBookmark(data: data, child: nil))
                continue
            }
            for (path, size) in files(under: url) {
                take((path as NSString).lastPathComponent, size: size, bookmark: FileBookmark(data: data, child: path))
            }
        }
        return FilePickResult(tracks: tracks, refused: refused, bytes: bytes)
    }

    /// The regular files under a folder, as paths relative to it, sorted. Folders whose names start with
    /// "." are not entered.
    private static func files(under folder: URL) -> [(path: String, size: Int64)] {
        guard let walk = FileManager.default.enumerator(atPath: folder.path) else { return [] }
        var found: [(String, Int64)] = []
        while let path = walk.nextObject() as? String {
            let attributes = walk.fileAttributes ?? [:]
            let type = attributes[.type] as? FileAttributeType
            if type == .typeDirectory {
                if (path as NSString).lastPathComponent.hasPrefix(".") { walk.skipDescendants() }
                continue
            }
            guard type == .typeRegular else { continue }
            found.append((path, (attributes[.size] as? NSNumber)?.int64Value ?? 0))
        }
        return found.sorted { $0.0 < $1.0 }
    }
}
