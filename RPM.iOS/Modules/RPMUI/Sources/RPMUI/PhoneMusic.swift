import Foundation
import MediaPlayer
import Observation
import UIKit
import RPMUpload

/// The music on this phone, for the welcome's music step, the Add music sheet and the check for new
/// music: whether rpm may read the music library, its songs and their size, and the files picked.
///
/// The library is read again when it changes and when the app comes to the screen (``read()``), so the
/// counts follow the Music app.
@MainActor @Observable public final class PhoneMusic {
    public private(set) var access: MusicAccess
    /// The library's songs. Nil until a read answered, and nil while rpm may not read the library.
    public private(set) var items: [RPMUpload.LibraryItem]?
    /// The last read failed. ``items`` keeps the answer before it, if there was one.
    public private(set) var unreadable = false
    public private(set) var count: LibraryCount?
    /// Counts the reads that answered. A view that shows the size measures again when this changes.
    public private(set) var listing = 0
    /// The running total of the readable songs' sizes while ``measure()`` runs. Nil until the first.
    public private(set) var bytes: Int64?
    /// The files picked in this launch, all picks together. Nil until the first pick.
    public private(set) var files: FilePickResult?
    /// The last pick could not be read (a file or folder that cannot be opened).
    public private(set) var filesUnreadable = false

    @ObservationIgnored private let library = MusicLibrary()
    @ObservationIgnored private let sizes = SizeBook(measure: { await MusicLibrary.estimatedBytes(of: $0) })
    /// Counts the reads that started. A read applies only while it is the newest, so a slow read cannot
    /// put an older listing over a newer one.
    @ObservationIgnored private var reads = 0
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var afterChange: Task<Void, Never>?

    /// Told after each read that answered, for the check for new music. Set once by the app.
    @ObservationIgnored public var onRead: @MainActor () -> Void = {}

    public init() {
        access = Self.currentAccess()
    }

    /// Asks the person for access to the music library, then reads it. After a refusal iOS does not ask
    /// again: the screen opens Settings instead (``SetupText/accessKey(_:)``).
    public func askAccess() async {
        _ = await MusicLibrary.requestAccess()
        await read()
    }

    /// The access key of a screen: asks the person while iOS still may, else opens the app's page in
    /// Settings. The library is read again when the app comes back to the screen.
    public func allowAccess() async {
        switch SetupText.accessKey(access) {
        case .ask:
            await askAccess()
        case .openSettings:
            guard let settings = URL(string: UIApplication.openSettingsURLString) else { return }
            await UIApplication.shared.open(settings)
        case nil:
            break
        }
    }

    /// Reads the library, when rpm may. The person can change the access in Settings at any time, so it
    /// is checked on each read.
    public func read() async {
        access = Self.currentAccess()
        guard access == .granted else {
            reads += 1
            items = nil
            count = nil
            bytes = nil
            unreadable = false
            return
        }
        listen()
        reads += 1
        let asked = reads
        do {
            let read = try await library.items()
            guard asked == reads else { return }
            items = read
            count = LibraryCensus.count(read)
            unreadable = false
            listing += 1
            onRead()
        } catch {
            guard asked == reads else { return }
            unreadable = true
        }
    }

    /// Measures the readable songs and keeps ``bytes`` up to date until every one is measured. A view
    /// that shows the size calls it from `.task(id: music.listing)`: the task ends when the view goes
    /// away, and starts again for a new listing. A song is measured once per launch (``SizeBook``).
    public func measure() async {
        guard let items else { return }
        let listing = listing
        for await total in await sizes.fill(items) {
            guard listing == self.listing else { return }
            bytes = total
        }
    }

    /// The songs with their sizes as measured so far, for the picker's footer. See ``SizeBook/sized(_:)``.
    public func sized(_ items: [RPMUpload.LibraryItem]) async -> [RPMUpload.LibraryItem] {
        await sizes.sized(items)
    }

    /// The size of some songs, measured to the end. For the new-music card.
    public func size(of items: [RPMUpload.LibraryItem]) async -> Int64 {
        var total: Int64 = 0
        for await running in await sizes.fill(items) { total = running }
        return total
    }

    /// The readable songs of `items` as queued tracks, with their sizes for the time left. A song not
    /// measured yet gets the mean of those measured.
    public func queued(_ items: [RPMUpload.LibraryItem]) async -> [QueuedTrack] {
        LibraryCensus.queued(await sizes.sized(items))
    }

    /// Every readable song of the library as a queued track.
    public func queuedLibrary() async -> [QueuedTrack] {
        await queued(items ?? [])
    }

    /// The library's playlists that hold some of `tracks`. A failed read gives none: the tracks are
    /// uploaded all the same, and the person can make the playlists in rpm.
    public func playlists(of tracks: [QueuedTrack]) async -> [QueuedPlaylist] {
        (try? await library.playlists(of: Set(tracks.map(\.id)))) ?? []
    }

    /// The library's playlists, for the picker's Playlists tab.
    public func libraryPlaylists() async throws -> [LibraryPlaylist] {
        try await library.libraryPlaylists()
    }

    /// Files and folders the document picker gave. They are added to the files picked before. The
    /// folders are walked off the main thread: a large one takes a while.
    public func pickFiles(_ urls: [URL]) async {
        do {
            let picked = try await Task.detached(priority: .userInitiated) { try FilePick.tracks(from: urls) }.value
            files = files.map { $0.adding(picked) } ?? picked
            filesUnreadable = false
        } catch {
            filesUnreadable = true
        }
    }

    /// The upload took the picked files: the next pick starts empty.
    public func forgetFiles() {
        files = nil
        filesUnreadable = false
    }

    /// Reads again when the library changes. Started by the first read with access, and kept for the
    /// launch. A sync can change the library many times in a row, so the read waits until no change
    /// came for ``settle``.
    private func listen() {
        guard listener == nil else { return }
        let changes = library.changes
        listener = Task { [weak self] in
            for await _ in changes {
                self?.libraryChanged()
            }
        }
    }

    private static let settle: Duration = .seconds(2)

    private func libraryChanged() {
        afterChange?.cancel()
        afterChange = Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            await self?.read()
        }
    }

    private static func currentAccess() -> MusicAccess {
        switch MPMediaLibrary.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .notAsked
        case .denied, .restricted: .refused
        @unknown default: .refused
        }
    }
}
