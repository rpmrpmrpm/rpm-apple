import Foundation

/// The download item in a song's long-press menu: what pressing it will do to the song on this
/// phone. The Android phone's `SongOffer`, the same.
///
/// A song is downloaded on its own as an album of one track (``DownloadBook/songKey(_:)``),
/// through the same machinery, rate and network rules as a record.
///
/// **A song that a downloaded record or playlist holds has no item.** The app knows a record or a
/// playlist as a whole: it is on the phone when every one of its tracks has a file, and a track it
/// holds that has no file is fetched again. So one song cannot be taken out of a downloaded record
/// and leave the record partly downloaded; the downloader would bring the file straight back. The
/// record's or the list's own key removes it. This also holds while the song has its own download
/// as well: removing that would leave the file where it is, and the item would seem to do nothing.
public enum SongOffer: Sendable, Equatable {
    /// "Download song": not on the phone yet, or its own download is stuck and this tries again.
    case download

    /// "Stop download": its own download is under way.
    case stop

    /// "Remove download": it is on the phone through its own download alone.
    case remove

    /// What the menu offers for one song, or nil for no item.
    ///
    /// - Parameters:
    ///   - own: where the song's own download stands (``DownloadBook/songKey(_:)``), or nil when it
    ///     was not asked for on its own.
    ///   - bundled: whether a downloaded record or playlist asks for the song
    ///     (``AlbumDownloads/bundled``).
    public static func of(own: AlbumDownloads.Standing?, bundled: Bool) -> SongOffer? {
        if bundled { return nil }
        switch own {
        case nil, .stuck: return .download
        case .downloading: return .stop
        case .onPhone: return .remove
        }
    }
}
