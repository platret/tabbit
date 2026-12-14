import SwiftUI

struct PermissionsPage: View {
    private let permissions = PermissionsCenter.shared
    @State private var confirmsReset = false

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: "Permissions") {
                SettingsCard {
                    ForEach(Array(PermissionKind.allCases.enumerated()), id: \.element) { index, kind in
                        if index > 0 { CardDivider() }
                        PermissionRow(kind: kind, permissions: permissions)
                    }
                }
            }

            HStack(alignment: .center, spacing: 16) {
                Text("Grant opens System Settings. Add \(Brand.name) to the list, or switch it on if it is already there.")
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
