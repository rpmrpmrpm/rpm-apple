import Foundation
import RPMMedia

/// The audio of a queued track, ready for the canonical copy.
public enum PreparedAudio: Sendable, Equatable {
    /// A file in a container FFmpeg reads, with the extension the track is stored under (".m4a").
    case file(URL, extension: String)
    /// MP3 frames without a header, with the encoder trims AVFoundation reported for them.
    case rawMP3(URL, trims: GaplessTrims)
}

public struct PreparedTrack: Sendable {
    public let audio: PreparedAudio
    /// The size of the person's file, as the store records it.
    public let originalSize: Int64
    /// The library's values over the file's tags.
    public let tags: TrackTags
    /// The file's own picture, else the library's artwork.
    public let cover: Picture?
    /// Ends access to the source (a security-scoped file). The engine calls it once the canonical copy
    /// is made, or when the track fails before that.
    public let close: @Sendable () -> Void

    public init(audio: PreparedAudio, originalSize: Int64, tags: TrackTags, cover: Picture?,
                close: @escaping @Sendable () -> Void) {
        self.audio = audio
        self.originalSize = originalSize
        self.tags = tags
        self.cover = cover
        self.close = close
    }
}

/// Gets a queued track's audio and tags from where it lives: the music library, or a picked file.
public protocol TrackReader: Sendable {
    /// Writes what it needs into `folder`, which the engine removes when the track is through.
    func prepare(_ track: QueuedTrack, in folder: URL, media: any UploadMedia) async throws -> PreparedTrack
}
