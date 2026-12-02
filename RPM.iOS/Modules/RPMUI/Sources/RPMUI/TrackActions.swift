import SwiftUI
import RPMKit
import RPMLibrary

/// The actions available on a song wherever it is listed: play it next, mark it as a
/// favourite, and add it to a playlist.
///
/// **Swipe actions and a context menu are both provided.** `swipeActions` works where
/// the row is in a `List`. The context menu works everywhere, including on a row that is
/// not in a list. (The Uno app draws a drawer under the row instead, because Uno has
/// neither of these.)
///
/// **Swipe the row right to play the song after the current one**, and swipe left for
/// the other two actions. This matches the Uno app and the desktop drawer. The queue
/// list uses the same direction: see ``QueueOverlay``, where a leading swipe moves a
/// row up to play next.
///
/// **Play next is offered on every row; the other two actions are not.** A favourite
/// mark is stored against an id, and a playlist names songs by id. A song from a shelf
/// borrowed from another account is not owned by this account, so `PlaylistWriter.add`
/// silently drops it. Showing the buttons would make them light up, send a request and
/// then quietly revert. Playing still works on a borrowed shelf, because its songs
/// stream from the owner's store.
///
/// Two other checks enforce the same rule, and all three are wanted: the playlist
/// picker lists only this account's own playlists, and `PlaylistWriter` answers
/// ``PlaylistWriteError/notYours`` to anything else. This view is the check the user
/// actually sees.
///
/// The long-press menu of a song of this account's own shelf also has the song's download
/// (``SongDownloadItem``): a download is signed as one of this account's own tracks, so the same
/// rule keeps it off a borrowed row.
public struct TrackActions: ViewModifier {
    private let track: CloudTrack
    private let marked: Bool

    /// Whether this song is on this account's own shelf. **There is no default**: it
    /// decides whether favourite and playlist actions can work at all, and a caller that
    /// forgets to set it is the mistake this type exists to prevent.
    private let mine: Bool

    /// What "play next" means for this row. **It differs between an ordinary song list
    /// and the queue itself.**
    ///
    /// A row in the library, on an album or in a stored playlist is not in the queue, so
    /// "play next" adds it to the queue. A row in the queue is already queued. Adding it
    /// again would create a second copy, but the user means *move this song up*. That is
    /// ``moveUp(_:)``, which ``QueueOverlay`` gives each row it can move.
    ///
    /// Each caller states which case it is, instead of the type working it out from a flag.
    public enum UpNext {
        /// Put the song in the queue after the album that is playing.
        case send((CloudTrack) -> Void)

        /// No action: this row is already in the queue, and it is the song that is playing,
        /// the song already next, or a row of a list that moves its rows with a grip.
        case itIsTheQueue

        /// A row of the queue that can still move up: the action moves this row to just after
        /// the song that is playing. It holds a closure for this one row and not a function of
        /// the song, because the same song can be in the queue twice.
        case moveUp(() -> Void)
    }

    /// Whether the song is a `List` row of its own, which decides whether it gets swipe actions.
    /// **Stated by every caller, with no default.**
    ///
    /// Swipe actions belong to the list row, not to the view they are written on. Songs drawn
    /// together inside one row, such as the quick selection's panels, would all give their
    /// actions to that one row, and a sideways swipe through the panels would open them. A row
    /// whose list sets its own swipe actions, such as the queue, must not get a second set.
    public enum Swipes {
        /// The song is a list row of its own: swipe right to play it next, left for the other
        /// two actions.
        case onItsRow

        /// The long-press menu only.
        case menuOnly

        /// One of several songs drawn inside one `List` row, such as the quick selection's
        /// panels on an artist page: the long-press menu only, with this song's line as the
        /// menu's preview, `width` wide.
        ///
        /// A `List` shows its whole row as the preview of a menu set anywhere inside it. Without
        /// a preview of its own, a long press on one song lifts every song in the panels and the
        /// edge of the next panel.
        case menuInSharedRow(width: CGFloat)
    }

    private let upNext: UpNext
    private let swipes: Swipes
    private let onMark: (CloudTrack, Bool) -> Void
    private let onFile: (CloudTrack) -> Void

    /// Start radio, offered on every row where the app has set it. See ``EnvironmentValues/startRadio``.
    @Environment(\.startRadio) private var startRadio

    /// Quick selection, offered on every row where the app has set it. See ``Holds``.
    @Environment(Holds.self) private var holds: Holds?

    public init(track: CloudTrack, marked: Bool, mine: Bool, upNext: UpNext, swipes: Swipes,
                onMark: @escaping (CloudTrack, Bool) -> Void,
                onFile: @escaping (CloudTrack) -> Void) {
        self.track = track
        self.marked = marked
        self.mine = mine
        self.upNext = upNext
        self.swipes = swipes
        self.onMark = onMark
        self.onFile = onFile
    }

    /// What "play next" does on this row, or `nil` where it would do nothing.
    private var playNextDeed: (() -> Void)? {
        switch upNext {
        case .send(let put): return { [track] in put(track) }
        case .moveUp(let move): return move
        case .itIsTheQueue: return nil
        }
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch swipes {
        case .onItsRow: swiped(menu(content))
        case .menuOnly: menu(content)
        case .menuInSharedRow(let width): lifted(content, width: width)
        }
    }

    private func menu(_ content: some View) -> some View {
        content.contextMenu { items }
    }

    /// The menu with the song's own line as its preview. See ``Swipes/menuInSharedRow(width:)``.
    private func lifted(_ content: some View, width: CGFloat) -> some View {
        content.contextMenu {
            items
        } preview: {
            content
                .frame(width: width)
                .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private var items: some View {
        playNext

        // On a borrowed row too: a radio only plays, it writes nothing.
        if let startRadio {
            Button { startRadio(track) } label: {
                Label(Loc.get("Track_StartMixtape"), systemImage: "recordingtape")
            }
        }
        // Add to home's Quick selection, or take it out. On a borrowed row too: it is kept on this
        // phone and writes nothing to anybody's collection. Not for a starter track, which goes
        // away once the person has music of their own (``StarterTracks``).
        if let holds, !StarterTracks.isStarter(track.rpmId) {
            HoldItems.quick(holds, ref: QuickRefs.of(song: track.rpmId))
        }

        // On a borrowed row too: a recommendation names the song, it writes nothing to the collection.
        HoldItems.recommend(holds, RPMRecommend.of(track))


        // A borrowed row gets only the action that works on it. The other
        // actions are left out, not disabled: a disabled button suggests "not
        // now", but they never work from here.
        if mine {
            Button { mark() } label: {
                Label(favourite, systemImage: marked ? "heart.slash" : "heart")
            }

            Button { onFile(track) } label: {
                Label(Loc.get("Rpm_Track_AddToPlaylist"), systemImage: "text.badge.plus")
            }

            // A download is signed as one of this account's own tracks, so only here. A starter
            // track is in the app already, and the cloud has nothing to download for it.
            if !StarterTracks.isStarter(track.rpmId) {
                SongDownloadItem(track: track)
            }
        }
    }

    @ViewBuilder
    private func swiped(_ content: some View) -> some View {
        let row = content
            // Swiping from the left moves the row right. This is the side the Uno app
            // and the queue list use for "play next". SwiftUI ignores swipe actions
            // where the row is not in a `List`, so the context menu above covers that
            // case.
            //
            // **The modifier is left off when there is no action, instead of being
            // given an empty group.** An empty `swipeActions` still claims that edge:
            // the row slides open with nothing under it and closes again, which looks
            // like a bug.
            .modifier(SendUpNext(deed: playNextDeed.map { deed in { hearItNext(deed) } }))

        if mine {
            row.swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { onFile(track) } label: {
                    Label(Loc.get("Rpm_Track_AddToPlaylist"), systemImage: "text.badge.plus")
                }
                // Neutral colour. `RPMInk.red` is reserved for favourite, so the other
                // button must not compete with it.
                .tint(RPMInk.white(0x26 / 255))

                Button { mark() } label: {
                    Label(favourite, systemImage: marked ? "heart.slash" : "heart")
                }
                .tint(RPMInk.red)
            }
        } else {
            row
        }
    }

    /// The same action as the leading swipe, with the same label.
    @ViewBuilder
    private var playNext: some View {
        if let playNextDeed {
            Button { hearItNext(playNextDeed) } label: {
                Label(Loc.get("AlbumMenu_PlayNext"),
                      systemImage: "text.line.first.and.arrowtriangle.forward")
            }
        }
    }

    private func hearItNext(_ deed: () -> Void) {
        Haptics.commit()
        deed()
    }

    /// The label names what pressing the button will do, not the current state. The
    /// desktop drawer does the same.
    private var favourite: String {
        Loc.get(marked ? "Track_UnsetFavorite" : "Track_SetFavorite")
    }

    private func mark() {
        Haptics.commit()
        onMark(track, !marked)
    }
}

/// The leading swipe action, **or no leading swipe at all**.
///
/// A `ViewBuilder` inside `swipeActions` cannot express "nothing on this side".
/// `swipeActions` with an empty body is not the same as no `swipeActions`: the empty one
/// still opens with nothing under the finger.
private struct SendUpNext: ViewModifier {
    let deed: (() -> Void)?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let deed {
            content.swipeActions(edge: .leading) {
                Button(action: deed) {
                    Label(Loc.get("AlbumMenu_PlayNext"),
                          systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(RPMInk.white(0x33 / 255))
            }
        } else {
            content
        }
    }
}

/// The callbacks ``TrackActions`` needs, for a view that shows songs among other things
/// and passes them down to each song row. ``HomePicksRow`` is one: it shows albums,
/// playlists and stations next to songs.
///
/// **Every field is required**, for the reason ``TrackActions`` gives for `mine`. A view
/// that drew songs without these would show them without the menu, and nothing would
/// report it.
public struct TrackMenu {
    let isMarked: (CloudTrack) -> Bool
    let isMine: (CloudTrack) -> Bool
    let upNext: TrackActions.UpNext
    let onMark: (CloudTrack, Bool) -> Void
    let onFile: (CloudTrack) -> Void

    public init(isMarked: @escaping (CloudTrack) -> Bool,
                isMine: @escaping (CloudTrack) -> Bool,
                upNext: TrackActions.UpNext,
                onMark: @escaping (CloudTrack, Bool) -> Void,
                onFile: @escaping (CloudTrack) -> Void) {
        self.isMarked = isMarked
        self.isMine = isMine
        self.upNext = upNext
        self.onMark = onMark
        self.onFile = onFile
    }
}

public extension View {
    /// See ``TrackActions``.
    func trackActions(_ track: CloudTrack, marked: Bool, mine: Bool,
                      upNext: TrackActions.UpNext, swipes: TrackActions.Swipes,
                      onMark: @escaping (CloudTrack, Bool) -> Void,
                      onFile: @escaping (CloudTrack) -> Void) -> some View {
        modifier(TrackActions(track: track, marked: marked, mine: mine,
                              upNext: upNext, swipes: swipes, onMark: onMark, onFile: onFile))
    }

    /// See ``TrackActions`` and ``TrackMenu``.
    func trackActions(_ track: CloudTrack, _ menu: TrackMenu,
                      swipes: TrackActions.Swipes) -> some View {
        trackActions(track, marked: menu.isMarked(track), mine: menu.isMine(track),
                     upNext: menu.upNext, swipes: swipes, onMark: menu.onMark,
                     onFile: menu.onFile)
    }
}
