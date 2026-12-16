import Foundation
import Observation

/// The pages of the settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case general, statistics, style, aboutMe, models, permissions, keyboard, shortcuts, blocklist, support, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .statistics: return "Statistics"
        case .style: return "Style"
        case .aboutMe: return "About me"
        case .models: return "Models"
        case .permissions: return "Permissions"
        case .keyboard: return "Keyboard"
        case .shortcuts: return "Shortcuts"
        case .blocklist: return "Blocklist"
        case .support: return "Support"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .statistics: return "chart.bar"
        case .style: return "text.bubble"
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
