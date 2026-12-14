import SwiftUI

struct AboutPage: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: Brand.name) {
                SettingsCard {
                    SettingsRow(title: "Version", subtitle: "App version and build number.") {
                        HStack(spacing: 14) {
                            Text("\(Brand.version) (\(Brand.build))")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Button("Check for Updates") { updater.checkForUpdates() }
                                .buttonStyle(.soft)
                                .disabled(!updater.canCheckForUpdates)
                                .help(updater.isConfigured ? "" : "Updates are not set up in this build.")
                        }
                    }
                    CardDivider()
                    SettingsToggleRow(title: "Check for updates on startup",
                                      subtitle: "Look for a new version each time \(Brand.name) starts, and offer to install it.",
                                      isOn: $updater.automaticallyChecksForUpdates)
                        .disabled(!updater.isConfigured)
                        .help(updater.isConfigured ? "" : "Updates are not set up in this build.")
                    CardDivider()
                    LinkRow(title: "Website", subtitle: Brand.websiteLabel, url: Brand.websiteURL)
                    CardDivider()
                    SettingsRow(title: "Backend", subtitle: "What makes the suggestions.") {
                        Text("Llama (GGUF) · Apple Intelligence")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    CardDivider()
                    SettingsRow(title: "Welcome tour", subtitle: "Walk through the welcome screens again.") {
                        Button("Show Welcome Tour") { AppMenuActions.showWelcomeTour() }
                            .buttonStyle(.soft)
                    }
                }
            }

            SettingsSection(title: "About the Author") {
                SettingsCard {
                    LinkRow(title: Brand.authorName,
                            subtitle: "Made \(Brand.name) · \(Self.displayAddress(Brand.authorURL))",
                            url: Brand.authorURL,
                            buttonTitle: "Visit")
                }
            }

            SettingsSection(title: "Credits") {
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

    static let credits = [
        "Local inference by llama.cpp (MIT).",
        "Global shortcuts by KeyboardShortcuts from Sindre Sorhus (MIT).",
        "Updates by Sparkle (MIT).",
        "Models keep their own licences: Gemma under the Gemma Terms of Use, Qwen under Apache 2.0, Llama under the Llama Community License.",
        "\(Brand.name) itself is open source under the MIT License.",
    ]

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
