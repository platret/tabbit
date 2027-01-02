import SwiftUI

struct PermissionsPage: View {
    private let permissions = PermissionsCenter.shared
    @State private var confirmsReset = false

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: tr("Permissions")) {
                if permissions.needsRestart {
                    // Both switches on in System Settings, but this process cannot use them until it starts again.
                    SettingsCard {
                        SettingsRow(title: tr("Restart to finish"),
                                    subtitle: tr("macOS lets \(Brand.name) use these permissions after a restart.")) {
                            Button(tr("Restart \(Brand.name)")) { AppRelauncher.relaunch(reopeningSettingsOn: .permissions) }
                                .buttonStyle(.softProminent)
                        }
                    }
                }
                if permissions.isLimitedToChosenApps {
                    SettingsCard {
                        SettingsRow(title: tr("Almost there"), subtitle: PermissionGuideCopy.limitedDetail) {
                            Button(tr("Restart \(Brand.name)")) { AppRelauncher.relaunch(reopeningSettingsOn: .permissions) }
                                .buttonStyle(.soft)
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
                Text(permissions.hasOverrideList
                     ? tr("Grant opens System Settings and shows you what to click. This macOS calls Accessibility “\(PermissionGuideCopy.listName)”.")
                     : tr("Grant opens System Settings, with a \(Brand.name) icon you can drag into the list. Already there? Just switch it on."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(tr("Reset Permissions")) { confirmsReset = true }
                    .buttonStyle(.softDestructive)
            }
            .padding(.horizontal, Theme.rowHorizontalPadding)
        }
        .refreshesPermissions()
        // Another page: the helper card asked for here has nothing left to point at.
        .onDisappear { PermissionDragHelper.shared.ownerLeft(.settingsPermissions) }
        .alert(tr("Reset all permissions?"), isPresented: $confirmsReset) {
            Button(tr("Reset"), role: .destructive) { permissions.resetAll() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("\(Brand.name) loses Accessibility, Input Monitoring and Screen Recording and stops suggesting until you grant them again. Useful when macOS shows a permission as on but \(Brand.name) cannot use it."))
        }
    }
}

#Preview("Permissions") {
    PermissionsPage()
        .frame(width: 620, height: 480)
        .background(Theme.canvas)
}
