import SwiftUI

/// The soft grey rounded button used across the settings pages ("Download", "Open", "Grant"…).
struct SoftButtonStyle: ButtonStyle {
    enum Role { case normal, destructive, prominent }

    var role: Role = .normal
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(background(pressed: configuration.isPressed),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var foreground: Color {
        switch role {
        case .normal: return .primary
        case .destructive: return Theme.destructive
        case .prominent: return .white
        }
    }

    private func background(pressed: Bool) -> Color {
        switch role {
        case .prominent: return Color.accentColor.opacity(pressed ? 0.8 : 1)
        case .normal, .destructive: return pressed ? Theme.controlPressed : Theme.control
        }
    }
}

extension ButtonStyle where Self == SoftButtonStyle {
    static var soft: SoftButtonStyle { SoftButtonStyle() }
    static var softDestructive: SoftButtonStyle { SoftButtonStyle(role: .destructive) }
    static var softProminent: SoftButtonStyle { SoftButtonStyle(role: .prominent) }
}

/// Red trash button at the end of a list row (a blocked app or site, a learned phrase).
/// `label` is both the tooltip and the VoiceOver name, so say what goes: "Unblock Mail".
struct RemoveButton: View {
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 14))
                .foregroundStyle(Theme.destructive)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A small coloured dot, e.g. the green "on" indicator.
struct StatusDot: View {
    var color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Green "✓ Granted" label for permissions.
struct GrantedLabel: View {
    var text = tr("Granted")

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Theme.positive)
    }
}

/// A capsule tag such as "Free" or "Coming soon".
struct StatusPill: View {
    var text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Theme.control, in: Capsule())
    }
}

/// Text field with a magnifying glass, used in the sidebar.
struct SearchField: View {
    var prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear search"))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Theme.searchField, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Small grey label above a field in an inline editor.
struct FieldLabel: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

/// One thing wrong with what the user is entering, in red.
struct ProblemLine: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.destructive)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("Controls") {
    VStack(alignment: .leading, spacing: 12) {
        HStack {
            Button("Download") {}.buttonStyle(.soft)
            Button("Reset Permissions") {}.buttonStyle(.softDestructive)
            Button("Continue") {}.buttonStyle(.softProminent)
        }
        GrantedLabel()
        StatusPill(text: "Free")
        SearchField(prompt: "Search Settings", text: .constant(""))
            .frame(width: 200)
    }
    .padding()
}
