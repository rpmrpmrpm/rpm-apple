import SwiftUI
import RPMKit

/// A card over the page that asks why the reader reports something, and sends the report. Every report the app
/// sends goes through it: a post, a reply, a line on an artist's wall, and a person. It is the Android app's report
/// sheet.
///
/// The card asks the question, says what happens to a report, and offers one choice per reason
/// (``RPMReportReason``), in the server's order, with an optional note under them. Send stays off until a reason is
/// picked. Cancel, or a tap beside the card, closes it without sending. After the report is sent, the card says so
/// and offers one key to close it.
///
/// It is drawn over the page like ``WriteReviewSheet``, and not as a system alert, so it has the app's own look and
/// a box with room for a few lines. On a short screen, or with the keyboard up, the choices and the note scroll
/// between the question and the keys.
public struct ReportSheet: View {
    private let person: String?
    private let sentSaid: String?
    private let onSend: (RPMReportReason, String) async -> String?
    private let onClose: () -> Void
    private let onSent: (() -> Void)?

    /// - Parameters:
    ///   - person: the display name of the person reported, for a report on a person ("Report user"). The card then
    ///     asks why the reader reports them, by name. Nil for a report on one thing somebody wrote.
    ///   - sent: what the card says once the report is sent; nil for the usual sentence (`Album_ReportSent`).
    ///   - onSend: sends the report with the reason picked and the note as typed. Returns why it failed, or nil when
    ///     it was sent.
    ///   - onSent: called once the report is sent, in place of the card's own thanks: the Feed tab closes the card and
    ///     says thanks in the bar at its foot (``FeedNoteBar``). Nil keeps the thanks on the card.
    public init(person: String? = nil, sent: String? = nil,
                onSend: @escaping (RPMReportReason, String) async -> String?,
                onClose: @escaping () -> Void,
                onSent: (() -> Void)? = nil) {
        self.person = person
        self.sentSaid = sent
        self.onSend = onSend
        self.onClose = onClose
        self.onSent = onSent
    }

    @State private var reason: RPMReportReason?
    @State private var note = ""
    @State private var busy = false
    @State private var sent = false
    @State private var said: String?
    @FocusState private var typing: Bool

    /// The height of the choices and the note together, so their scroll is no taller than they are. Zero until it
    /// has been measured.
    @State private var choicesTall: CGFloat = 0

    private var title: String {
        person.map { Loc.get("Report_WhyPerson", $0) } ?? Loc.get("Report_WhyPost")
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0xB3 / 255)
                .ignoresSafeArea()
                .onTapGesture { if !busy { onClose() } }

            VStack(alignment: .leading, spacing: 14) {
                if sent {
                    // The question is answered: only the thanks and the key that closes the card.
                    Text(sentSaid ?? Loc.get("Album_ReportSent"))
                        .font(RPMFont.display(15))
                        .foregroundStyle(RPMInk.white(0xEE / 255))
                        .fixedSize(horizontal: false, vertical: true)

                    Button(Loc.get("Common_OK"), action: onClose)
                        .buttonStyle(RPMGlassButton(.primary, radius: 10, height: 42, size: 14))
                } else {
                    Text(title)
                        .font(RPMFont.displayBold(19))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)

                    asking
                }
            }
            .padding(18)
            .frame(width: 330)
            .rpmGlassCard(radius: 18)
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    private var asking: some View {
        Text(Loc.get("Report_WhyBody"))
            .font(RPMFont.display(13))
            .foregroundStyle(RPMInk.white(0xCC / 255))
            .fixedSize(horizontal: false, vertical: true)

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(RPMReportReason.allCases) { choice in
                        reasonRow(choice)
                    }
                }
                noteBox
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { choicesTall = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        // As tall as the choices, and shorter only when the screen has less room.
        .frame(maxHeight: choicesTall > 0 ? choicesTall : nil)

        if let said {
            Text(said)
                .font(RPMFont.display(12))
                .foregroundStyle(Color(red: 1, green: 0xB4 / 255, blue: 0xA0 / 255))
                .fixedSize(horizontal: false, vertical: true)
        }

        HStack(spacing: 10) {
            Button(Loc.get("Common_Cancel"), action: onClose)
                .buttonStyle(RPMGlassButton(.ghost, radius: 10, height: 42, size: 14))
                .disabled(busy)

            Button(action: send) {
                if busy {
                    ProgressView().tint(.white).scaleEffect(0.8)
                } else {
                    Text(Loc.get("Report_Send"))
                }
            }
            .buttonStyle(RPMGlassButton(.primary, radius: 10, height: 42, size: 14))
            // Off until a reason is picked.
            .disabled(busy || reason == nil)
        }
    }

    /// One reason: a round mark, filled when it is the one picked, and the reason's words.
    private func reasonRow(_ choice: RPMReportReason) -> some View {
        let picked = reason == choice
        return Button {
            reason = choice
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(picked ? Color.white : RPMInk.white(0x66 / 255), lineWidth: 1.5)
                    if picked {
                        Circle()
                            .fill(Color.white)
                            .padding(5)
                    }
                }
                .frame(width: 20, height: 20)

                Text(Loc.get(choice.key))
                    .font(RPMFont.display(15))
                    .foregroundStyle(picked ? Color.white : RPMInk.white(0xCC / 255))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The optional note: anything else the reader wants a person to know.
    private var noteBox: some View {
        TextEditor(text: $note)
            .font(RPMFont.display(15))
            .foregroundStyle(.white)
            .scrollContentBackground(.hidden)
            .frame(height: 84)
            .padding(8)
            .background {
                let well = RoundedRectangle(cornerRadius: 10, style: .continuous)
                well.fill(Color.black.opacity(0x22 / 255))
                    .overlay { well.strokeBorder(RPMInk.cardBorder, lineWidth: 1) }
            }
            .overlay(alignment: .topLeading) {
                // `TextEditor` has no placeholder of its own, so one is drawn over it while the
                // text is empty.
                if note.isEmpty {
                    Text(Loc.get("Report_NotePrompt"))
                        .font(RPMFont.display(15))
                        .foregroundStyle(RPMInk.white(0x66 / 255))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .focused($typing)
            .disabled(busy)
            .onChange(of: note) { _, typed in
                if typed.count > RPMReportReason.longestNote {
                    note = String(typed.prefix(RPMReportReason.longestNote))
                }
            }
    }

    private func send() {
        guard let reason, !busy else { return }

        busy = true
        said = nil
        typing = false

        Task {
            let trouble = await onSend(reason, note)
            busy = false

            if let trouble {
                said = trouble
            } else if let onSent {
                onSent()
            } else {
                sent = true
            }
        }
    }
}
