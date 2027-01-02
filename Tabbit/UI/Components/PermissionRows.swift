import SwiftUI

extension PermissionKind {
    var title: String {
        switch self {
        case .accessibility: return tr("Accessibility")
        case .inputMonitoring: return tr("Input Monitoring")
        case .screenRecording: return tr("Screen Recording")
        }
    }

    var explanation: String {
        switch self {
        case .accessibility:
            return tr("Finds the text field you are typing in and places suggestions at the caret.")
        case .inputMonitoring:
            return tr("Notices your typing in any app so \(Brand.name) knows when to suggest.")
        case .screenRecording:
            return tr("Optional. Lets suggestions use the text on screen, when turned on in General.")
        }
    }

    var isRequired: Bool { self != .screenRecording }
}

/// One permission with its live state: green "Granted" or a "Grant" button.
struct PermissionRow: View {
    var kind: PermissionKind
    var permissions = PermissionsCenter.shared

    var body: some View {
        SettingsRow(title: kind.title, subtitle: kind.explanation) {
            if permissions.isGranted(kind) {
                GrantedLabel()
            } else {
                Button(tr("Grant")) { permissions.requestWithDragHelper(kind, source: .settingsPermissions) }
                    .buttonStyle(.soft)
            }
        }
    }
}

extension View {
    /// Re-reads the permission state every second while the view is on screen, so grants made in
    /// System Settings show up without reopening the window.
    func refreshesPermissions() -> some View {
        task {
            while !Task.isCancelled {
                PermissionsCenter.shared.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
