import SwiftUI

struct AboutPage: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: Brand.name) {
                SettingsCard {
                    SettingsRow(title: tr("Version"), subtitle: tr("App version and build number.")) {
                        HStack(spacing: 14) {
                            Text("\(Brand.version) (\(Brand.build))")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize()
                            Button(tr("Check for Updates")) { updater.checkForUpdates() }
                                .buttonStyle(.soft)
                                .fixedSize()
                                .disabled(!updater.canCheckForUpdates)
                                .help(updater.isConfigured ? "" : tr("Updates are not set up in this build."))
                        }
                    }
                    CardDivider()
                    SettingsToggleRow(title: tr("Check for updates on startup"),
                                      subtitle: tr("Look for a new version each time \(Brand.name) starts, and offer to install it."),
                                      isOn: $updater.automaticallyChecksForUpdates)
                        .disabled(!updater.isConfigured)
                        .help(updater.isConfigured ? "" : tr("Updates are not set up in this build."))
                    CardDivider()
                    LinkRow(title: tr("Website"), subtitle: Brand.websiteLabel, url: Brand.websiteURL)
                    CardDivider()
                    SettingsRow(title: tr("Backend"), subtitle: tr("What makes the suggestions.")) {
                        Text(tr("Llama (GGUF) · Apple Intelligence"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    CardDivider()
                    SettingsRow(title: tr("Welcome tour"), subtitle: tr("Walk through the welcome screens again.")) {
                        Button(tr("Show Welcome Tour")) { AppMenuActions.showWelcomeTour() }
                            .buttonStyle(.soft)
                    }
                }
            }

            SettingsSection(title: tr("About the Author")) {
                SettingsCard {
                    LinkRow(title: Brand.authorName,
                            subtitle: tr("Made \(Brand.name) · \(Self.displayAddress(Brand.authorURL))"),
                            url: Brand.authorURL,
                            buttonTitle: tr("Visit"))
                }
            }

            SettingsSection(title: tr("Credits")) {
                SettingsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Self.credits, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(.secondary)
                                Text(line).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, Theme.rowHorizontalPadding)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    static var credits: [String] { [
        tr("Local inference by llama.cpp (MIT)."),
        tr("Global shortcuts by KeyboardShortcuts from Sindre Sorhus (MIT)."),
        tr("Updates by Sparkle (MIT)."),
        tr("Models keep their own licences: Gemma under the Gemma Terms of Use, Qwen under Apache 2.0, Llama under the Llama Community License."),
        tr("\(Brand.name) itself is open source under the MIT License."),
    ] }

    /// "https://alexplatret.com" → "alexplatret.com".
    static func displayAddress(_ url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        let path = url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? host : "\(host)/\(path)"
    }
}

#Preview("About") {
    AboutPage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
