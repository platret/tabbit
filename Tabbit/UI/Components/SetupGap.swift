import SwiftUI

/// Something Tabbit still needs before it can suggest anything. The tour's last page, the menu bar menu and
/// Settings all ask here, so none of them says "on" while nothing can happen.
/// Ollama and LM Studio are not covered: their problems have their own line (`InferenceService.serverProblem`).
enum SetupGap: Equatable {
    case accessibility
    case inputMonitoring
    /// Both permissions are on, but this process cannot use them.
    case restart
    case model
    case modelFailed(String)
    case appleIntelligence(AppleIntelligenceStatus)
    /// On its way by itself, nothing to do (`needsAction` is false).
    case downloading(progress: Double)

    /// Everything missing, permissions first.
    static func find(accessibility: Bool, inputMonitoring: Bool, eventTapRunning: Bool?, needsRestart: Bool,
                     provider: ProviderKind, modelState: ModelInstallState,
                     apple: @autoclosure () -> AppleIntelligenceStatus) -> [SetupGap] {
        var gaps: [SetupGap] = []
        if !accessibility { gaps.append(.accessibility) }
        // The switch can read off while the keys arrive all the same: then nothing is missing.
        if !inputMonitoring && eventTapRunning != true { gaps.append(.inputMonitoring) }
        if gaps.isEmpty && needsRestart { gaps.append(.restart) }
        switch provider {
        case .apple:
            let status = apple()
            if !status.isAvailable { gaps.append(.appleIntelligence(status)) }
        case .llama:
            switch modelState {
            case .installed: break
            case .notInstalled: gaps.append(.model)
            case .downloading(let progress): gaps.append(.downloading(progress: progress))
            case .failed(let message): gaps.append(.modelFailed(message))
            }
        default: break
        }
        return gaps
    }

    @MainActor
    static func current() -> [SetupGap] {
        let permissions = PermissionsCenter.shared, store = ModelStore.shared
        return find(accessibility: permissions.accessibility, inputMonitoring: permissions.inputMonitoring,
                    eventTapRunning: permissions.eventTapRunning, needsRestart: permissions.needsRestart,
                    provider: Preferences.shared.provider, modelState: store.state(for: store.selectedID), apple: .current)
    }

    /// False while it takes care of itself.
    var needsAction: Bool {
        if case .downloading = self { return false }
        return true
    }

    /// Short enough for the sidebar.
    var title: String {
        switch self {
        case .accessibility: return tr("Accessibility is off")
        case .inputMonitoring: return tr("Input Monitoring is off")
        case .restart: return tr("Needs a restart")
        case .model: return tr("No model yet")
        case .modelFailed: return tr("Download failed")
        case .appleIntelligence: return tr("No working model")
        case .downloading(let progress):
            return tr("Downloading · \(Int((min(max(progress, 0), 1) * 100).rounded(.down)))%")
        }
    }

    var detail: String {
        switch self {
        case .accessibility: return tr("\(Brand.name) can’t see where you type until you turn it on.")
        case .inputMonitoring: return tr("\(Brand.name) can’t notice when you type until you turn it on.")
        case .restart: return tr("macOS lets \(Brand.name) use its permissions after a restart.")
        case .model: return tr("\(Brand.name) needs a model to write suggestions.")
        case .modelFailed(let message): return message
        case .appleIntelligence(let status): return tr("Apple Intelligence: \(status.title).")
        case .downloading: return tr("Suggestions start once it’s done.")
        }
    }

    /// The button that leads to the fix; nil when there is nothing to do.
    var actionTitle: String? {
        switch self {
        case .accessibility: return tr("Turn on Accessibility…")
        case .inputMonitoring: return tr("Turn on Input Monitoring…")
        case .restart: return tr("Restart \(Brand.name)")
        case .model, .appleIntelligence: return tr("Choose a model…")
        case .modelFailed: return tr("Open Models…")
        case .downloading: return nil
        }
    }

    /// The tour's step that fixes it.
    var step: OnboardingStep {
        switch self {
        case .accessibility, .inputMonitoring, .restart: return .permissions
        case .model, .modelFailed, .appleIntelligence, .downloading: return .model
        }
    }

    @MainActor
    func fix() {
        switch self {
        case .accessibility, .inputMonitoring: SettingsWindowController.shared.show(page: .permissions)
        case .restart: AppRelauncher.relaunch()
        case .model, .modelFailed, .appleIntelligence, .downloading: SettingsWindowController.shared.show(page: .models)
        }
    }
}

/// Top of Settings › General while something is missing.
struct SetupGapCard: View {
    var gaps: [SetupGap]

    var body: some View {
        if let gap = gaps.first {
            SettingsCard {
                SettingsRow(title: gap.title, subtitle: gap.detail,
                            leading: {
                                Image(systemName: gap.needsAction ? "exclamationmark.circle.fill" : "arrow.down.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(gap.needsAction ? Theme.highlight : Color.secondary)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)
                            },
                            trailing: {
                                if let title = gap.actionTitle {
                                    Button(title) { gap.fix() }
                                        .buttonStyle(.softProminent)
                                }
                            })
            }
        }
    }
}
