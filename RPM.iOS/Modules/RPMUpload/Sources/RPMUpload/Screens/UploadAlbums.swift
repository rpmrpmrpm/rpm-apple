import Foundation
import RPMKit
import RPMLibrary

/// The albums of a pick that are still being uploaded, for the line under an album on the wall:
/// "1 of 3 tracks".
///
/// A track of the music library names its record (album artist and album). An album on the wall is
/// matched by its tracks' rpm ids: it is the record of a pick when one of its tracks is a done track of
/// that record. So an album shows the line only once its first track is in, which is when it appears on
/// the wall. Picked files are left out: their record is known only after the file is read.
public struct UploadAlbums: Sendable, Equatable {
    private struct Record: Sendable, Equatable {
        var done = 0
        var total = 0
        var waiting = false
    }

    private let records: [String: Record]
    /// The record of each done track, by rpm id.
    private let recordOf: [String: String]

    public static let none = UploadAlbums(pick: [])

    public init(pick tracks: [QueuedTrack]) {
        var records: [String: Record] = [:]
        var recordOf: [String: String] = [:]
        for track in tracks {
            guard let facts = track.facts,
                  let release = Release.of(albumArtist: facts.albumArtist, artist: facts.artist, album: facts.album)
            else { continue }
            records[release, default: Record()].total += 1
            switch track.state {
            case .waiting:
                records[release]?.waiting = true
            case .done(let done):
                records[release]?.done += 1
                recordOf[done.rpmId] = release
            case .failed:
                break
            }
        }
        self.records = records.filter(\.value.waiting)
        self.recordOf = recordOf.filter { records[$0.value]?.waiting == true }
    }

    /// The pick's done and picked tracks of the album's record, while some of them still wait. Nil for an
    /// album that is not being uploaded.
    public func progress(of album: CloudAlbum) -> (done: Int, total: Int)? {
        for track in album.tracks {
            if let release = recordOf[track.rpmId], let record = records[release] {
                return (record.done, record.total)
            }
        }
        return nil
    }
}
