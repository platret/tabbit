import SwiftUI

/// The settings window: inset sidebar on the left, page header with history buttons and the page on the right.
struct SettingsRootView: View {
    @State private var navigator: SettingsNavigator

    init() {
        _navigator = State(initialValue: SettingsNavigator())
    }

    init(navigator: SettingsNavigator) {
        _navigator = State(initialValue: navigator)
    }

    var body: some View {
        // The canvas fills the window and the content sits on top of it. With the content as the root, SwiftUI first
        // lays it out below the title bar (574 pt); the sidebar needs more than that, and the window then got the
        // content's own 620 pt instead of 640, an empty strip along the bottom.
        Theme.canvas
            .overlay(alignment: .top) { content }
            .ignoresSafeArea()
            .environment(navigator)
    }

    private var content: some View {
        HStack(spacing: 0) {
            SettingsSidebar(navigator: navigator)
                .frame(width: 228)
                .padding(8)

            VStack(spacing: 0) {
                PageHeader(navigator: navigator)
                page(navigator.current)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .id(navigator.current)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func page(_ page: SettingsPage) -> some View {
        switch page {
        case .general: GeneralPage()
        case .statistics: StatisticsPage()
        case .style: StylePage()
        case .rewrite: RewritePage()
        case .aboutMe: AboutMePage()
        case .models: ModelsPage()
        case .permissions: PermissionsPage()
        case .keyboard: KeyboardPage()
        case .shortcuts: ShortcutsPage()
        case .blocklist: BlocklistPage()
        case .support: SupportPage()
        case .about: AboutPage()
        }
    }
}

/// Back/forward capsule and the page title, level with the traffic lights.
private struct PageHeader: View {
    var navigator: SettingsNavigator

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 0) {
                historyButton("chevron.left", label: tr("Back"), enabled: navigator.canGoBack, action: navigator.goBack)
                Theme.separator.frame(width: 1, height: 16)
                historyButton("chevron.right", label: tr("Forward"), enabled: navigator.canGoForward, action: navigator.goForward)
            }
            .background(Theme.control, in: Capsule())

            Text(navigator.current.title)
                .font(.system(size: 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.leading, 16)
        .padding(.trailing, Theme.pagePadding)
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    private func historyButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 38, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .keyboardShortcut(symbol == "chevron.left" ? "[" : "]", modifiers: .command)
    }
}

#Preview("Settings – dark") {
    SettingsRootView()
        .frame(width: 860, height: 640)
        .preferredColorScheme(.dark)
}

#Preview("Settings – light") {
    SettingsRootView(navigator: SettingsNavigator(start: .models))
        .frame(width: 860, height: 640)
        .preferredColorScheme(.light)
}
