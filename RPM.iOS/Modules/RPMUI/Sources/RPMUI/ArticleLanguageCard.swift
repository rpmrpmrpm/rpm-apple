import SwiftUI
import RPMKit

/// The menu that chooses the language of the Wikipedia texts on the artist and album pages: the
/// phone's own language first, then the languages offered (``ArticleLanguages``), each named in
/// itself, as a language picker names them. It is in the Language card on the settings page.
///
/// It writes the choice to the user defaults. The app reads the same key and tells its article
/// store, so the next page opened reads the new language. A page already open keeps its text.
struct ArticleLanguageMenu: View {
    @AppStorage(ArticleLanguages.key) private var chosen = ""

    /// The phone's own language, named in itself, in the first choice's words.
    private var phone: String {
        Loc.get("Settings_ArticleLanguagePhone",
                ArticleLanguages.name(of: ArticleLanguages.phoneLanguage(Locale.preferredLanguages)))
    }

    /// What the menu shows while it is closed. A code this build does not offer reads as the
    /// phone's language, which is what the pages then read too.
    private var shown: String {
        ArticleLanguages.offered.contains(chosen) ? ArticleLanguages.name(of: chosen) : phone
    }

    var body: some View {
        Menu {
            Picker(Loc.get("Rpm_Settings_DescriptionLanguage"), selection: $chosen) {
                Text(phone).tag("")
                ForEach(ArticleLanguages.offered, id: \.self) { code in
                    Text(ArticleLanguages.name(of: code)).tag(code)
                }
            }
        } label: {
            closed
        }
        .onChange(of: chosen) { _, _ in Haptics.pick() }
    }

    /// The menu while it is closed: the choice in a dark field, with the up-down mark that shows it
    /// opens. The same field as the other menus on the settings page.
    private var closed: some View {
        HStack {
            Text(shown)
                .font(RPMFont.display(15))
            Spacer()
            Text(Glyph.sort).font(RPMFont.icon(11))
        }
        .foregroundStyle(RPMInk.white(0xF0 / 255))
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background {
            let well = RoundedRectangle(cornerRadius: 8, style: .continuous)
            well.fill(RPMInk.white(0x14 / 255))
                .overlay { well.strokeBorder(RPMInk.white(0x1A / 255), lineWidth: 1) }
        }
    }
}
