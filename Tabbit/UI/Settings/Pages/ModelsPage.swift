import SwiftUI

struct ModelsPage: View {
    @Bindable private var preferences = Preferences.shared
    private let store = ModelStore.shared

    var body: some View {
        SettingsPageScroll {
            SettingsSection(title: "Backend") {
                SettingsCard {
                    SettingsRow(title: "Provider", subtitle: "Where suggestions come from.") {
                        ProviderMenu(selection: preferences.provider) { provider in
                            store.selectProvider(provider)
                        }
                    }
                }
            }

            switch preferences.provider {
            case .llama:
                llamaSection
            case .apple:
                SettingsSection(title: "Apple Intelligence") {
                    AppleIntelligenceCard()
                }
            case .mlx:
                SettingsSection(title: "MLX") {
                    SettingsCard {
                        EmptyStateRow(text: "MLX models are coming soon. Pick another provider for now.")
                    }
                }
            }
        }
        .onAppear { store.refresh() }
    }

    private var llamaSection: some View {
        SettingsSection(title: "Llama Model") {
            SettingsCard {
                SettingsRow(title: "Already have a model file?",
                            subtitle: "Copy any .gguf file into the models folder; \(Brand.name) finds it when you press Refresh.") {
                    HStack(spacing: 8) {
                        Button("Open Folder") { store.openFolder() }
                            .buttonStyle(.soft)
                        Button("Refresh") { store.refresh() }
                            .buttonStyle(.soft)
                    }
                }
            }

            let models = store.catalog.filter { $0.provider == .llama }
            SettingsCard {
                if models.isEmpty {
                    EmptyStateRow(text: "No models found. Press Refresh after copying a .gguf file in.")
                } else {
                    ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                        if index > 0 { CardDivider() }
                        ModelRow(model: model,
                                 state: store.state(for: model.id),
                                 isSelected: store.selectedID == model.id,
                                 onSelect: {
                                     store.select(model.id)
                                     reloadInference()
                                 })
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    private func reloadInference() {
        Task { await InferenceService.shared.reload() }
    }
}

/// "Local (Llama / GGUF) ⌄" menu. MLX is listed but disabled until a backend exists for it.
private struct ProviderMenu: View {
    var selection: ProviderKind
    var onChange: (ProviderKind) -> Void

    var body: some View {
        Menu {
            ForEach(ProviderKind.allCases) { provider in
                Button {
                    onChange(provider)
                } label: {
                    if provider == selection {
                        Label(title(for: provider), systemImage: "checkmark")
                    } else {
                        Text(title(for: provider))
                    }
                }
                .disabled(!Self.isSupported(provider))
            }
        } label: {
            Text(selection.title)
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Provider")
    }

    private func title(for provider: ProviderKind) -> String {
        Self.isSupported(provider) ? provider.title : "\(provider.title) — coming soon"
    }

    static func isSupported(_ provider: ProviderKind) -> Bool {
        provider != .mlx
    }
}

private struct ModelRow: View {
    var model: ModelEntry
    var state: ModelInstallState
    var isSelected: Bool
    var onSelect: () -> Void

    private let store = ModelStore.shared

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    VendorBadge(vendor: model.vendor, size: 20)
                    Text(model.name)
                        .font(.system(size: 13, weight: .medium))
                    if model.recommended {
                        Text("(Recommended)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.highlight)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(isFailed ? Theme.destructive : .secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, Theme.rowVerticalPadding)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .contextMenu {
            if state == .installed {
                Button("Show in Finder") { store.openFolder() }
                Button("Delete", role: .destructive) { store.delete(model.id) }
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private var subtitle: String {
        if case .failed(let message) = state { return "Download failed: \(message)" }
        return model.detail
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .notInstalled:
            Button("Download") { store.download(model.id) }
                .buttonStyle(.soft)
        case .failed:
            Button("Try Again") { store.download(model.id) }
                .buttonStyle(.soft)
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 110)
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
                Button {
                    store.cancelDownload(model.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel download")
            }
        case .installed:
            if isSelected {
                HStack(spacing: 12) {
                    Button {
                        store.openFolder()
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Show the models folder")
                    .accessibilityLabel("Show the models folder")
                    Text("Selected")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            } else {
                Button("Select", action: onSelect)
                    .buttonStyle(.soft)
            }
        }
    }
}

/// Shows whether Apple's on-device model can be used, re-checked while the page is open.
private struct AppleIntelligenceCard: View {
    @State private var status = AppleIntelligenceStatus.current

    var body: some View {
        SettingsCard {
            SettingsRow(title: status.title, subtitle: status.detail,
                        leading: { VendorBadge(vendor: .apple, size: 28) },
                        trailing: {
                            if status.isAvailable {
                                GrantedLabel(text: "Ready")
                            } else if status == .notEnabled {
                                Button("Open Settings") { AppleIntelligenceStatus.openSettings() }
                                    .buttonStyle(.soft)
                            }
                        })
        }
        .task {
            while !Task.isCancelled {
                status = AppleIntelligenceStatus.current
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

#Preview("Models") {
    ModelsPage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
