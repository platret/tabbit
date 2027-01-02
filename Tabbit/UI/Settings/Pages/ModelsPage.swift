import SwiftUI

struct ModelsPage: View {
    @Bindable private var preferences: Preferences
    private let store = ModelStore.shared
    @State private var ollama: LocalServerConnection
    @State private var lmStudio: LocalServerConnection
    /// Check the server when its section appears. Render tests turn it off to keep a fixed state.
    private let autoCheck: Bool

    /// - Parameters: all default to the app's shared state; render tests pass their own.
    init(preferences: Preferences? = nil, ollama: LocalServerConnection? = nil, lmStudio: LocalServerConnection? = nil,
         autoCheck: Bool = true) {
        let preferences = preferences ?? .shared
        self.preferences = preferences
        _ollama = State(initialValue: ollama ?? LocalServerConnection(provider: .ollama, preferences: preferences))
        _lmStudio = State(initialValue: lmStudio ?? LocalServerConnection(provider: .lmStudio, preferences: preferences))
        self.autoCheck = autoCheck
    }

    var body: some View {
        SettingsPageScroll {
            ModelUpgradeCard()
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
            case .ollama:
                LocalServerSection(connection: ollama, autoCheck: autoCheck)
                    .id(ProviderKind.ollama)
            case .lmStudio:
                LocalServerSection(connection: lmStudio, autoCheck: autoCheck)
                    .id(ProviderKind.lmStudio)
            }
        }
        .onAppear { store.refresh() }
    }

    private var llamaSection: some View {
        SettingsSection(title: "Llama Model", note: rewriteNote) {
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

    /// Base models can't rewrite; says so while there is no model that can.
    private var rewriteNote: String? {
        RewriteModel.shared.missingModel.map { "Rewrite needs a second model. Download \($0) below to use it." }
    }

    private func reloadInference() {
        Task { await InferenceService.shared.reload() }
    }
}

/// The one-time offer of the better model, on the General and Models pages. Gone once taken or turned down.
struct ModelUpgradeCard: View {
    private let preferences = Preferences.shared
    private let store = ModelStore.shared

    var body: some View {
        if let model = ModelUpgrade.offer(preferences: preferences, store: store) {
            SettingsCard {
                SettingsRow(title: ModelUpgrade.title, subtitle: subtitle(for: model),
                            leading: { VendorBadge(vendor: model.vendor, size: 28) },
                            trailing: { buttons(for: model) })
            }
        }
    }

    private func subtitle(for model: ModelEntry) -> String {
        switch store.state(for: model.id) {
        case .downloading: return "Downloading. Your suggestions keep working, and I switch over when it’s done."
        case .failed(let message): return "Download failed: \(message)"
        default: return ModelUpgrade.detail(for: model)
        }
    }

    @ViewBuilder private func buttons(for model: ModelEntry) -> some View {
        if case .downloading(let progress) = store.state(for: model.id) {
            HStack(spacing: 8) {
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Cancel") { store.cancelDownload(model.id) }
                    .buttonStyle(.soft)
            }
        } else {
            HStack(spacing: 8) {
                Button("Not now") { preferences.hasDismissedModelUpgrade = true }
                    .buttonStyle(.soft)
                Button(store.state(for: model.id) == .installed
                       ? "Switch" : "Download \(ModelCatalog.formattedSize(model.sizeBytes))") { store.upgrade(to: model.id) }
                    .buttonStyle(.softProminent)
            }
        }
    }
}

/// "Local (Llama / GGUF) ⌄" menu.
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
                        Label(provider.title, systemImage: "checkmark")
                    } else {
                        Text(provider.title)
                    }
                }
            }
        } label: {
            Text(selection.title)
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Provider")
    }
}

/// Ollama or LM Studio: where the server is, whether it answers, and which of its models to use.
struct LocalServerSection: View {
    let connection: LocalServerConnection
    var autoCheck = true
    @State private var addressDraft = ""
    @FocusState private var addressFocused: Bool

    private var name: String { connection.provider.serverName }

    var body: some View {
        SettingsSection(title: name, note: "Use a model you already run in \(name). \(Brand.name) only talks to it on this Mac.") {
            SettingsCard {
                SettingsRow(title: "Server address", subtitle: addressHint) {
                    TextField("Server address", text: $addressDraft, prompt: Text(connection.defaultAddress))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .labelsHidden()
                        .focused($addressFocused)
                        .accessibilityLabel("Server address")
                        .onSubmit { connection.setAddress(addressDraft) }
                        .onChange(of: addressFocused) { _, focused in
                            if !focused { connection.setAddress(addressDraft) }
                        }
                }
                CardDivider()
                SettingsRow(title: statusTitle, subtitle: statusDetail, leading: {
                    StatusDot(color: statusColor, size: 9)
                }, trailing: {
                    HStack(spacing: 8) {
                        if let action = connection.action {
                            Button("\(action.title) \(name)") { connection.perform(action) }
                                .buttonStyle(.soft)
                                .fixedSize()
                        }
                        Button("Check Connection") {
                            connection.setAddress(addressDraft)
                            connection.check()
                        }
                        .buttonStyle(.soft)
                        .fixedSize()
                        .disabled(connection.state == .checking)
                    }
                })
            }
        }
        .onAppear {
            addressDraft = connection.address.isEmpty ? connection.defaultAddress : connection.address
            if autoCheck, connection.state == .unchecked { connection.check() }
        }

        SettingsSection(title: "\(name) Model", note: modelNote) {
            SettingsCard {
                let models = connection.models
                if models.isEmpty {
                    EmptyStateRow(text: emptyText)
                } else {
                    ForEach(Array(models.enumerated()), id: \.element.id) { index, model in
                        if index > 0 { CardDivider() }
                        LocalServerModelRow(model: model, isSelected: model.name == connection.selectedModel) {
                            connection.select(model.name)
                        }
                    }
                }
            }
        }
    }

    private var addressHint: String {
        connection.provider == .lmStudio
            ? "LM Studio uses port 1234 unless you changed it."
            : "Ollama uses port 11434 unless you changed it."
    }

    private var statusTitle: String {
        switch connection.state {
        case .unchecked: return "Not checked yet"
        case .checking: return "Checking…"
        case .connected, .noModels: return "Connected"
        case .failed: return "Not connected"
        }
    }

    private var statusDetail: String {
        switch connection.state {
        case .unchecked: return "See if \(name) is ready on this Mac."
        case .checking: return "Asking \(name) for its models."
        case .connected(let models):
            if connection.selectedModelIsMissing {
                return "\(name) doesn't offer \u{201C}\(connection.selectedModel.prefix(60))\u{201D} right now. Pick a model below."
            }
            return models.count == 1 ? "\(name) has 1 model." : "\(name) has \(models.count) models."
        case .noModels: return LocalServerError.noModels(connection.provider).localizedDescription
        case .failed(let message): return message
        }
    }

    /// Says why cloud models are not in the list.
    private var modelNote: String? {
        switch connection.hiddenCloudModels {
        case 0: return nil
        case 1: return "1 cloud model is hidden. \(Brand.name) only uses models on this Mac."
        default: return "\(connection.hiddenCloudModels) cloud models are hidden. \(Brand.name) only uses models on this Mac."
        }
    }

    private var statusColor: Color {
        switch connection.state {
        case .connected: return connection.selectedModelIsMissing ? Theme.highlight : Theme.positive
        case .noModels: return Theme.highlight
        case .failed: return Theme.destructive
        case .unchecked, .checking: return Color.secondary.opacity(0.5)
        }
    }

    private var emptyText: String {
        switch connection.state {
        case .checking: return "Looking for models…"
        case .noModels where connection.provider == .lmStudio:
            return "Models you load in LM Studio show up here. Then press Check Connection."
        case .noModels: return "Models you download in \(name) show up here. Then press Check Connection."
        default: return "Your \(name) models show up here once it's connected."
        }
    }
}

private struct LocalServerModelRow: View {
    var model: LocalServerModel
    var isSelected: Bool
    var onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    VendorBadge(vendor: .localServer, size: 20)
                    Text(model.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !model.detail.isEmpty {
                    Text(model.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isSelected {
                Text("Selected")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            } else {
                Button("Select", action: onSelect)
                    .buttonStyle(.soft)
            }
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, Theme.rowVerticalPadding)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
            Button(store.isPartlyDownloaded(model.id) ? "Continue" : "Download") { store.download(model.id) }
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
