import SwiftUI

struct PermissionsPage: View {
    private let permissions = PermissionsCenter.shared
    @State private var confirmsReset = false

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: "Permissions") {
                if permissions.needsRestart {
                    // Both switches on in System Settings, but this process cannot use them until it starts again.
                    SettingsCard {
                        SettingsRow(title: "Restart to finish",
                                    subtitle: "macOS lets \(Brand.name) use these permissions after a restart.") {
                            Button("Restart \(Brand.name)") { AppRelauncher.relaunch(reopeningSettingsOn: .permissions) }
                                .buttonStyle(.softProminent)
                        }
                    }
                }
                SettingsCard {
                    ForEach(Array(PermissionKind.allCases.enumerated()), id: \.element) { index, kind in
                        if index > 0 { CardDivider() }
                        PermissionRow(kind: kind, permissions: permissions)
                    }
                }
            }

            HStack(alignment: .center, spacing: 16) {
                Text("Grant opens System Settings, with a \(Brand.name) icon you can drag into the list. Already there? Just switch it on.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Reset Permissions") { confirmsReset = true }
                    .buttonStyle(.softDestructive)
            }
            .padding(.horizontal, Theme.rowHorizontalPadding)
        }
        .refreshesPermissions()
        // Another page: the helper card asked for here has nothing left to point at.
        .onDisappear { PermissionDragHelper.shared.ownerLeft(.settingsPermissions) }
        .alert("Reset all permissions?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { permissions.resetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Brand.name) loses Accessibility, Input Monitoring and Screen Recording and stops suggesting until you grant them again. Useful when macOS shows a permission as on but \(Brand.name) cannot use it.")
        }
    }
}

#Preview("Permissions") {
    PermissionsPage()
        .frame(width: 620, height: 480)
        .background(Theme.canvas)
}
