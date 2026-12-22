#if os(iOS)
import Foundation
import MediaPlayer
import RPMMedia
import UIKit

/// Takes a queued song out of the music library, with the library's values over the file's own tags.
public struct LibraryReader: TrackReader {
    public init() {}

    public func prepare(_ track: QueuedTrack, in folder: URL, media: any UploadMedia) async throws -> PreparedTrack {
        guard case .library(let persistentID) = track.origin else {
            throw LibraryExportError(description: "The track is not from the music library.")
        }
        let query = MPMediaQuery(filterPredicates: [
            MPMediaPropertyPredicate(value: NSNumber(value: persistentID), forProperty: MPMediaItemPropertyPersistentID),
        ])
        guard let found = query.items?.first else {
            throw LibraryExportError(description: "The song is no longer in the music library.")
        }
        let item = LibraryItem(found)
        guard item.isReadable, let asset = item.assetURL else {
            throw LibraryExportError(description: "The song's audio cannot be read from the music library.")
        }
        let artwork = found.artwork

        let audio = try await LibraryExport.export(asset, fileExtension: item.facts.fileExtension, into: folder)
        let file: URL
        switch audio {
        case .file(let url, _), .rawMP3(let url, _): file = url
        }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
        var tags = FileTagReader.tags(try await media.tags(of: file)).overlaid(by: item.facts)
        if case .rawMP3 = audio { tags = tags.withLengthOfRawFrames(seconds: item.facts.duration, bytes: Int64(size)) }
        var cover = await LibraryExport.embeddedPicture(of: asset)
        if cover == nil, let image = artwork?.image(at: CGSize(width: 1200, height: 1200)),
           let jpeg = image.jpegData(compressionQuality: 0.9) {
            cover = Picture(data: jpeg, mime: "image/jpeg")
        }
        return PreparedTrack(audio: audio, originalSize: Int64(size), tags: tags, cover: cover, close: {})
    }
}
#endif
