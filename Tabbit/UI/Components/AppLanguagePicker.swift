import SwiftUI

/// The menu for the language of Tabbit's own texts, in the welcome tour and in Settings. Each language is listed under
/// its own name, so it can be found whatever the app is set to.
struct AppLanguagePicker: View {
    @Binding var language: AppLanguage

    var body: some View {
        Picker(tr("App language"), selection: $language) {
            ForEach(AppLanguage.allCases) { language in
                Text(language.nativeName).tag(language)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }
}
