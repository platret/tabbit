import AppKit
import Observation
import ServiceManagement
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

/// "Open Tabbit at login", backed by SMAppService so it always reflects the real system state.
@MainActor
@Observable
final class LaunchAtLogin {
    static let shared = LaunchAtLogin()

    private(set) var isEnabled = false
    /// macOS wants the user to approve the login item in System Settings.
    private(set) var needsApproval = false

    init() {
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Logger.settingsUI.error("Login item change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Whether Apple's on-device model can be used on this Mac, in words the Models page can show.
enum AppleIntelligenceStatus: Equatable {
    case available
    case notEnabled
    case modelNotReady
    case deviceNotEligible
    case requiresNewerMacOS

    static var current: AppleIntelligenceStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
            case .unavailable(.modelNotReady): return .modelNotReady
            case .unavailable: return .deviceNotEligible
            }
        }
        #endif
        return .requiresNewerMacOS
    }

    var isAvailable: Bool { self == .available }

    var title: String {
        switch self {
        case .available: return tr("Ready on this Mac")
        case .notEnabled: return tr("Apple Intelligence is turned off")
        case .modelNotReady: return tr("The model is still downloading")
        case .deviceNotEligible: return tr("Not supported on this Mac")
        case .requiresNewerMacOS: return tr("Needs macOS 26 or later")
        }
    }

    var detail: String {
        switch self {
        case .available: return tr("Suggestions come from the model built into macOS. Nothing to download.")
        case .notEnabled: return tr("Turn it on in System Settings › Apple Intelligence & Siri, then come back.")
        case .modelNotReady: return tr("macOS is downloading the model. This page updates when it is ready.")
        case .deviceNotEligible: return tr("Pick a local Llama model instead; it runs on every Apple silicon Mac.")
        case .requiresNewerMacOS: return tr("Update macOS to use Apple Intelligence, or pick a local Llama model.")
        }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
