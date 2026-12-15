import SwiftUI
import RPMKit

/// The Send feedback window: something that went wrong, something that could be better, or a
/// question, with a screenshot of the screen it was opened over and the app's recent log. Each report
/// becomes a ticket, which staff answer by email and on the ticket's page.
///
/// The same fields and rules as the desktop window. The message is the report, so an empty box is
/// refused here. A failed send says so and keeps what was written, so it can be sent again. A sent
/// report shows the thanks and a button that opens its ticket. A signed-in person sees their tickets
/// under the form. Raised as a sheet, like ``AboutPage``, and without a `NavigationStack` for the same
/// reason.
public struct FeedbackSheet: View {
    public typealias Send = (FeedbackDraft) async -> Diagnostics.Sent
    public typealias Tickets = () async -> [TicketSummary]?

    private let screenshot: Data?
    private let email: String?
    private let send: Send
    private let tickets: Tickets?
    private let onClose: () -> Void

    /// Your tickets as the sheet has them. `failed` is shown as an error, never as an empty list.
    private enum TicketList { case loading, loaded([TicketSummary]), failed }

    @State private var kind = FeedbackChoices.kinds[0].value
    @State private var area = FeedbackChoices.phoneAreas[0].value
    @State private var message = ""
    @State private var includesShot = true
    @State private var replyTo = ""
    @State private var sending = false
    @State private var note: String?
    @State private var sent: SentTicket?
    @State private var mailed = false
    @State private var list = TicketList.loading
    @Environment(\.openURL) private var openURL

    /// - Parameters:
    ///   - screenshot: the screen as it was before the sheet opened, or nil when it could not be read.
    ///   - email: the signed-in account's address, where replies go, or nil when signed out.
    ///   - tickets: reads the signed-in person's tickets; nil when signed out, and then no list is shown.
    public init(screenshot: Data?, email: String?, send: @escaping Send, tickets: Tickets?,
                onClose: @escaping () -> Void) {
        self.screenshot = screenshot
        self.email = email
        self.send = send
        self.tickets = tickets
        self.onClose = onClose
    }

    public var body: some View {
        ZStack {
            RPMInk.ground.ignoresSafeArea()

            if let sent {
                thanks(sent)
            } else {
                form
            }
        }
        .safeAreaInset(edge: .top) { bar }
        .task {
            guard let tickets else { return }
            list = await tickets().map(TicketList.loaded) ?? .failed
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                words(Loc.get("Feedback_Body"), 13, 0xB3)

                choices

                TextField(Loc.get(FeedbackChoices.placeholderKey(kind: kind)), text: $message, axis: .vertical)
                    .lineLimit(5...12)
                    .font(RPMFont.display(15))
                    .foregroundStyle(.white)
                    .padding(12)
                    .rpmSection()

                if let screenshot, let picture = UIImage(data: screenshot) {
                    Toggle(isOn: $includesShot) { words(Loc.get("Feedback_Screenshot"), 13, 0xB3) }
                        .rpmControlTint()
                    Image(uiImage: picture)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .opacity(includesShot ? 1 : 0.3)
                }

                words(Loc.get("Feedback_Sends"), 11, 0x88)

                if let email, !email.isEmpty {
                    words(Loc.get("Feedback_RepliesTo", email), 11, 0x88)
                } else {
                    TextField(Loc.get("Feedback_ReplyEmail"), text: $replyTo)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(RPMFont.display(14))
                        .foregroundStyle(.white)
                        .padding(12)
                        .rpmSection()
                }

                if let note { words(note, 13, 0xE0) }

                Button(Loc.get("Feedback_Send")) { Task { await press() } }
                    .buttonStyle(RPMGlassButton(.primary))
                    .disabled(sending)

                yourTickets
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// After a send: "We'll answer by email" only when there is an address to answer to. Without one
    /// the answer is on the ticket's page, which the button opens.
    private func thanks(_ ticket: SentTicket) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            words(Loc.get(mailed ? "Feedback_SentAnswer" : "Feedback_Sent"), 15, 0xE0)
            Button(Loc.get("Feedback_OpenTicket")) { openURL(ticket.page) }
                .buttonStyle(RPMGlassButton(.primary))
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// Nothing while the list loads and nothing for an account without tickets. A list that could not
    /// be read says so.
    @ViewBuilder private var yourTickets: some View {
        switch list {
        case .loading, .loaded([]):
            EmptyView()
        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                Text(Loc.get("Feedback_Tickets")).rpmKicker()
                words(Loc.get("Feedback_TicketsFailed"), 13, 0x88)
            }
            .padding(.top, 8)
        case .loaded(let rows):
            VStack(alignment: .leading, spacing: 8) {
                Text(Loc.get("Feedback_Tickets")).rpmKicker()
                ForEach(rows) { ticket in
                    Button { openURL(ticket.page) } label: {
                        HStack(spacing: 12) {
                            Text(verbatim: "#\(ticket.number) \(ticket.title)")
                                .font(RPMFont.display(13))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            if let key = ticket.statusKey {
                                Text(Loc.get(key))
                                    .font(RPMFont.display(12))
                                    .foregroundStyle(RPMInk.white(0x88 / 255))
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Loc.get("Feedback_OpenTicket"))
                }
            }
            .padding(.top, 8)
        }
    }

    private var bar: some View {
        HStack {
            Button(Loc.get(sent == nil ? "Common_Cancel" : "Common_OK"), action: onClose)
                .buttonStyle(RPMGlassButton(.ghost, radius: 9, height: 34, stretches: false, inset: 16, size: 13))
            Spacer()
            Text(Loc.get("Feedback_Title")).rpmKicker()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.get("Feedback_KindLabel")).rpmKicker()
            Picker(Loc.get("Feedback_KindLabel"), selection: $kind) {
                ForEach(FeedbackChoices.kinds) { Text(Loc.get($0.key)).tag($0.value) }
            }
            .pickerStyle(.segmented)

            Text(Loc.get("Feedback_AreaLabel")).rpmKicker()
            Picker(Loc.get("Feedback_AreaLabel"), selection: $area) {
                ForEach(FeedbackChoices.phoneAreas) { Text(Loc.get($0.key)).tag($0.value) }
            }
            .pickerStyle(.menu)
            .tint(.white)
        }
    }

    private func words(_ text: String, _ size: CGFloat, _ white: Int) -> some View {
        Text(text)
            .font(RPMFont.display(size))
            .foregroundStyle(RPMInk.white(Double(white) / 255))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func press() async {
        let draft = FeedbackDraft(
            kind: kind, area: area, message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            screenshotPng: includesShot ? screenshot : nil,
            replyTo: signedIn ? nil : FeedbackDraft.replyAddress(typed: replyTo))
        guard draft.isSendable else {
            note = Loc.get("Feedback_NeedWords")
            return
        }

        sending = true
        defer { sending = false }
        switch await send(draft) {
        case .sent(let ticket):
            mailed = signedIn || draft.replyTo != nil
            sent = ticket
        case .failed: note = Loc.get("Feedback_Failed")
        case .busy: break
        }
    }

    private var signedIn: Bool { email.map { !$0.isEmpty } ?? false }
}
