import SwiftUI
import UIKit
import Observation
import RPMKit
import RPMDesign

/// What the small bar at the foot of the Feed tab says (``FeedNoteBar``): what the reader just did there. A report
/// sent, a person seen less of or blocked, a post sent or deleted, the profile set up. A block and a "show less" carry
/// Undo. The reader's own page uses one too, for a deleted post. It is the Android app's `FeedNotes`.
///
/// One note shows at a time; a new one takes the place of the one showing.
@MainActor
@Observable
public final class FeedNotes {
    /// One thing said. The number tells two notes with the same words apart, so the second one is timed afresh.
    public struct Note: Identifiable {
        public let id: Int
        public let text: String
        public let undo: (@MainActor () -> Void)?
    }

    /// The note showing; nil when the bar is away.
    public private(set) var shown: Note?

    private var count = 0

    public init() {}

    /// Shows `text` in the bar, with Undo when `undo` is given.
    public func say(_ text: String, undo: (@MainActor () -> Void)? = nil) {
        count += 1
        shown = Note(id: count, text: text, undo: undo)
    }

    /// Takes the note `id` away, unless a newer one has taken its place.
    public func dismiss(_ id: Int) {
        if shown?.id == id { shown = nil }
    }
}

/// The bar itself: a small dark rounded bar at the foot of the page it is laid over, above the tab bar and the mini
/// player, that goes away by itself after a few seconds (``FeedNoteTiming``). It slides up as it comes and down as it
/// goes. Only the bar takes touches; the page around it stays in play.
public struct FeedNoteBar: View {
    private let notes: FeedNotes

    public init(notes: FeedNotes) {
        self.notes = notes
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            if let note = notes.shown {
                bar(note)
                    .id(note.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.25), value: notes.shown?.id)
        .task(id: notes.shown?.id) {
            guard let note = notes.shown else { return }
            // Read out for VoiceOver, which does not see a bar come and go.
            UIAccessibility.post(notification: .announcement, argument: note.text)
            try? await Task.sleep(for: FeedNoteTiming.shown(hasUndo: note.undo != nil))
            guard !Task.isCancelled else { return }
            notes.dismiss(note.id)
        }
    }

    private func bar(_ note: FeedNotes.Note) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 8) {
            Text(note.text)
                .font(RPMFont.display(14))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)

            if let undo = note.undo {
                Button {
                    undo()
                    notes.dismiss(note.id)
                } label: {
                    Text(Loc.get("Feed_Undo"))
                        .font(RPMFont.text(14, weight: .semibold))
                        .foregroundStyle(RPMInk.cyan)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background {
            shape.fill(Color(red: 0x22 / 255, green: 0x22 / 255, blue: 0x27 / 255).opacity(0xF2 / 255))
                .overlay { shape.strokeBorder(RPMInk.white(0x22 / 255), lineWidth: 1) }
        }
    }
}
