import SwiftUI

/// One detail's row on the About me page.
struct AboutMeDetailRow: Identifiable {
    var detail: AboutMeDetail
    var title: String
    var prompt: String
    var id: AboutMeDetail { detail }
}

/// The words on the About me page, kept here so tests can check them.
enum AboutMeCopy {
    static var note: String { tr("\(Brand.name) offers these when a form asks for them, or when you write “my email is”. They stay on this Mac and only show as grey text, so nothing is typed until you accept.") }
    static var switchTitle: String { tr("Suggest my details") }
    static var switchSubtitle: String { tr("In forms and as you write. Never in password fields, search boxes or blocked apps.") }
    static var nameTitle: String { tr("Name") }
    static let namePrompt = "Maya Rossi"
    static var nameSubtitle: String { tr("Used for greetings and in your suggested sign-offs. Add your last name and forms get it too.") }

    static var youRows: [AboutMeDetailRow] { [
        AboutMeDetailRow(detail: .email, title: tr("Email"), prompt: "maya@example.com"),
        AboutMeDetailRow(detail: .phone, title: tr("Phone"), prompt: "+41 79 123 45 67"),
        AboutMeDetailRow(detail: .website, title: tr("Website"), prompt: "example.com"),
    ] }
    static var addressRows: [AboutMeDetailRow] { [
        AboutMeDetailRow(detail: .street, title: tr("Street"), prompt: tr("12 Elm Street")),
        AboutMeDetailRow(detail: .postalCode, title: tr("Postal code"), prompt: "8001"),
        AboutMeDetailRow(detail: .city, title: tr("City"), prompt: tr("Zurich")),
        AboutMeDetailRow(detail: .country, title: tr("Country"), prompt: tr("Switzerland")),
    ] }
    static var workRows: [AboutMeDetailRow] { [
        AboutMeDetailRow(detail: .company, title: tr("Company"), prompt: tr("Rossi Design")),
        AboutMeDetailRow(detail: .jobTitle, title: tr("Job title"), prompt: tr("Designer")),
    ] }

    /// Every string the page shows, for checks.
    static var all: [String] {
        [note, switchTitle, switchSubtitle, nameTitle, namePrompt, nameSubtitle, tr("You"), tr("Address"), tr("Work")]
            + (youRows + addressRows + workRows).flatMap { [$0.title, $0.prompt] }
    }
}

/// Settings › About me: the user's name and details, offered as grey text in forms ("fill on pages") and after
/// "my email is". Everything lives only in Preferences on this Mac; the switch turns the suggestions off, the
/// fields stay editable either way.
struct AboutMePage: View {
    @Bindable private var preferences: Preferences

    /// - Parameter preferences: Where the details are kept; the app's settings unless a test passes its own.
    @MainActor
    init(preferences: Preferences? = nil) {
        self.preferences = preferences ?? .shared
    }

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: nil, note: AboutMeCopy.note) {
                SettingsCard {
                    SettingsToggleRow(title: AboutMeCopy.switchTitle, subtitle: AboutMeCopy.switchSubtitle,
                                      isOn: $preferences.aboutMeEnabled)
                }
            }

            SettingsSection(title: tr("You")) {
                SettingsCard {
                    AboutMeTextRow(title: AboutMeCopy.nameTitle, subtitle: AboutMeCopy.nameSubtitle, prompt: AboutMeCopy.namePrompt,
                                   maxLength: UserName.maxLength, stored: preferences.userName,
                                   normalize: { UserName.normalized($0) },
                                   save: { preferences.userName = $0 })
                    ForEach(AboutMeCopy.youRows) { row in
                        CardDivider()
                        detailRow(row)
                    }
                }
            }

            SettingsSection(title: tr("Address")) {
                SettingsCard { rows(AboutMeCopy.addressRows) }
            }

            SettingsSection(title: tr("Work")) {
                SettingsCard { rows(AboutMeCopy.workRows) }
            }
        }
    }

    @ViewBuilder private func rows(_ rows: [AboutMeDetailRow]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 { CardDivider() }
            detailRow(row)
        }
    }

    private func detailRow(_ row: AboutMeDetailRow) -> some View {
        AboutMeTextRow(title: row.title, subtitle: nil, prompt: row.prompt, maxLength: row.detail.maxLength,
                       stored: preferences.aboutMe(row.detail),
                       normalize: { AboutMe.normalized($0, as: row.detail) },
                       save: { preferences.setAboutMe($0, for: row.detail) })
    }
}

/// One text detail, stored as you type (normalized, capped). Clearing the field removes it.
struct AboutMeTextRow: View {
    var title: String
    var subtitle: String?
    var prompt: String
    var maxLength: Int
    /// What Preferences holds now.
    var stored: String
    var normalize: (String) -> String
    var save: (String) -> Void
    /// The field keeps what is typed (a trailing space while typing "Mary Ann"); Preferences gets it normalized.
    @State private var draft = ""

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            TextField(title, text: $draft, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .labelsHidden()
                .accessibilityLabel(title)
                .autocorrectionDisabled()
                .onSubmit { draft = stored }
                .onChange(of: draft) { _, new in
                    if new.count > maxLength {
                        draft = String(new.prefix(maxLength))
                        return
                    }
                    if normalize(new) != stored { save(new) }
                }
        }
        .onAppear { draft = stored }
        .onChange(of: stored) { _, stored in
            // Changed elsewhere (the welcome tour run again from About): show it, unless it is what is being typed.
            if normalize(draft) != stored { draft = stored }
        }
    }
}

#Preview("About me") {
    AboutMePage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
