import Foundation

public struct FilePickResult: Sendable, Equatable {
    public let tracks: [QueuedTrack]
    /// Audio files rpm cloud cannot store, so they were not queued.
    public let refused: Int
    /// The size of each queued file, by track id.
    public let sizes: [String: Int64]

    public init(tracks: [QueuedTrack], refused: Int, sizes: [String: Int64]) {
        self.tracks = tracks
        self.refused = refused
        self.sizes = sizes
    }

    /// The size of the queued files.
    public var bytes: Int64 { sizes.values.reduce(0, +) }

    /// This pick and a later one. A file of `later` that is queued here already is left out, so its size
    /// is counted once.
    public func adding(_ later: FilePickResult) -> FilePickResult {
        let fresh = later.tracks.filter { sizes[$0.id] == nil }
        var all = sizes
        for track in fresh { all[track.id] = later.sizes[track.id] ?? 0 }
        return FilePickResult(tracks: tracks + fresh, refused: refused + later.refused, sizes: all)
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
        var sizes: [String: Int64] = [:]

        func take(_ name: String, size: Int64, bookmark: FileBookmark) {
            guard !name.hasPrefix(".") else { return }
            let ext = "." + (name as NSString).pathExtension.lowercased()
            guard audioExtensions.contains(ext) else { return }
            if cannotStore.contains(ext) {
                refused += 1
                return
            }
            let track = QueuedTrack(origin: .file(bookmark), name: name, facts: nil)
            guard sizes[track.id] == nil else { return }
            tracks.append(track)
            sizes[track.id] = size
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
        return FilePickResult(tracks: tracks, refused: refused, sizes: sizes)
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
