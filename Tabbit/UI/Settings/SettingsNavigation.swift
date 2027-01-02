import Foundation
import Observation

/// The pages of the settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case general, statistics, style, aboutMe, rewrite, models, permissions, keyboard, shortcuts, blocklist, support, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return tr("General")
        case .statistics: return tr("Statistics")
        case .style: return tr("Style")
        case .rewrite: return tr("Rewrite")
        case .aboutMe: return tr("About me")
        case .models: return tr("Models")
        case .permissions: return tr("Permissions")
        case .keyboard: return tr("Keyboard")
        case .shortcuts: return tr("Shortcuts")
        case .blocklist: return tr("Blocklist")
        case .support: return tr("Support")
        case .about: return tr("About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .statistics: return "chart.bar"
        case .style: return "text.bubble"
        case .rewrite: return "pencil.line"
        case .aboutMe: return "person.crop.circle"
        case .models: return "cpu"
        case .permissions: return "checkmark.shield"
        case .keyboard: return "keyboard"
        case .shortcuts: return "text.insert"
        case .blocklist: return "nosign"
        case .support: return "heart"
        case .about: return "info.circle"
        }
    }
}

/// The current page plus browser-style back/forward history.
@MainActor
@Observable
final class SettingsNavigator {
    private(set) var current: SettingsPage
    private var backStack: [SettingsPage] = []
    private var forwardStack: [SettingsPage] = []

    init(start: SettingsPage = .general) {
        current = start
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func go(to page: SettingsPage) {
        guard page != current else { return }
        backStack.append(current)
        forwardStack.removeAll()
        current = page
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(current)
        current = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(current)
        current = next
    }
}
