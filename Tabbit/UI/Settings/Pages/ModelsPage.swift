import SwiftUI

/// Which model suggests and which one rewrites, then the models to download and the apps to connect.
struct ModelsPage: View {
    @Bindable private var preferences: Preferences
    private let store: ModelStore
    private let rewriteModel: RewriteModel
    @State private var ollama: LocalServerConnection
    @State private var lmStudio: LocalServerConnection
    @State private var appleStatus = AppleIntelligenceStatus.current
    /// Ask the servers for their models when the page appears. Render tests turn it off to keep a fixed state.
    private let autoCheck: Bool

    /// - Parameters: all default to the app's shared state; render tests pass their own.
    init(preferences: Preferences? = nil, store: ModelStore? = nil, rewriteModel: RewriteModel? = nil,
         ollama: LocalServerConnection? = nil, lmStudio: LocalServerConnection? = nil, autoCheck: Bool = true) {
        let preferences = preferences ?? .shared
        self.preferences = preferences
        self.store = store ?? .shared
        self.rewriteModel = rewriteModel ?? .shared
        _ollama = State(initialValue: ollama ?? LocalServerConnection(provider: .ollama, preferences: preferences))
        _lmStudio = State(initialValue: lmStudio ?? LocalServerConnection(provider: .lmStudio, preferences: preferences))
        self.autoCheck = autoCheck
    }

    private var servers: [LocalServerConnection] { [ollama, lmStudio] }

    var body: some View {
        SettingsPageScroll {
            ModelUpgradeCard()
            choiceSection
            downloadSection
            serverSection
        }
        .onAppear {
            store.refresh()
            guard autoCheck else { return }
            for server in servers where server.state == .unchecked { server.check() }
        }
        .task { if autoCheck { await ollama.keepTrying() } }
        .task { if autoCheck { await lmStudio.keepTrying() } }
        .task {
            while !Task.isCancelled {
                appleStatus = AppleIntelligenceStatus.current
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: Which model does what

    private var choiceSection: some View {
        SettingsSection(title: tr("Used for")) {
            SettingsCard {
                SettingsRow(title: tr("Suggestions"), subtitle: suggestionHint) {
                    ModelMenu(name: tr("Model for suggestions"), title: suggestionTitle, choice: preferences.suggestionModel,
                              models: suggestionModels, servers: servers) { choice in
                        if let choice { chooseForSuggestions(choice) }
                    }
                }
                CardDivider()
                SettingsRow(title: tr("Rewrite"), subtitle: rewriteHint) {
                    ModelMenu(name: tr("Model for Rewrite"),
                              title: rewriteModel.choice.map(store.title) ?? rewriteModel.automaticTitle,
                              choice: rewriteModel.choice, automaticTitle: rewriteModel.automaticTitle,
                              models: rewriteModel.choices, servers: servers) { rewriteModel.choose($0) }
                }
            }
        }
    }

    private var suggestionModels: [ModelEntry] {
        store.catalog.filter {
            $0.provider == .apple ? appleStatus.isAvailable : $0.provider == .llama && store.state(for: $0.id) == .installed
        }
    }

    private var suggestionTitle: String {
        let title = store.title(of: preferences.suggestionModel)
        return title.isEmpty ? tr("Choose a model") : title
    }

    private var suggestionHint: String {
        switch preferences.provider {
        case .llama:
            if store.state(for: store.selectedID) != .installed { return tr("Not on this Mac yet. Download it below, or pick another one.") }
        case .apple:
            if !appleStatus.isAvailable { return tr("\(appleStatus.title). Pick another model.") }
        case .ollama, .lmStudio:
            let server = preferences.provider == .ollama ? ollama : lmStudio
            if server.selectedModelIsMissing { return tr("\(server.provider.serverName) doesn\u{2019}t offer this model right now.") }
            if case .failed = server.state { return tr("\(server.provider.serverName) isn\u{2019}t connected. See below.") }
        }
        return tr("Shown while you type.")
    }

    private var rewriteHint: String {
        if rewriteModel.choiceIsMissing { return tr("This model is gone. Pick another one.") }
        // Base models can't rewrite.
        if let missing = rewriteModel.missingModel { return tr("Needs a second model. Download \(missing) below.") }
        return rewriteModel.memoryWarning ?? tr("For text you select. Translates too.")
    }

    private func chooseForSuggestions(_ choice: ModelChoice) {
        guard choice != preferences.suggestionModel else { return }
        guard choice.provider.isLocalServer else { return store.select(choice.modelID) }
        servers.first { $0.provider == choice.provider }?.select(choice.modelID)
        store.selectProvider(choice.provider)
    }

    // MARK: Models to download

    private var downloadSection: some View {
        SettingsSection(title: tr("All models")) {
            SettingsCard {
                ForEach(store.catalog.filter { $0.provider == .llama }) { model in
                    ModelRow(model: model, state: store.state(for: model.id),
                             uses: uses(of: ModelChoice(provider: .llama, modelID: model.id)), store: store)
                    CardDivider()
                }
                AppleIntelligenceRow(status: appleStatus,
                                     uses: uses(of: ModelChoice(provider: .apple, modelID: ModelCatalog.appleIntelligenceID)))
            }
            SettingsCard {
                SettingsRow(title: tr("Already have a model file?"),
                            subtitle: tr("Copy any .gguf file into the models folder; \(Brand.name) finds it when you press Refresh.")) {
                    HStack(spacing: 8) {
                        Button(tr("Open Folder")) { store.openFolder() }
                            .buttonStyle(.soft)
                        Button(tr("Refresh")) { store.refresh() }
                            .buttonStyle(.soft)
                    }
                }
            }
        }
    }

    private func uses(of choice: ModelChoice) -> [String] {
        (choice == preferences.suggestionModel ? [tr("Suggestions")] : []) + (choice == rewriteModel.current ? [tr("Rewrite")] : [])
    }

    // MARK: Ollama and LM Studio

    private var serverSection: some View {
        SettingsSection(title: tr("Ollama and LM Studio"),
                        note: tr("Models you already run in these apps show up in the menus above. \(Brand.name) only talks to them on this Mac.")) {
            ForEach(servers, id: \.provider) { server in
                LocalServerCard(connection: server,
                                isUsed: preferences.provider == server.provider || rewriteModel.choice?.provider == server.provider)
            }
        }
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
        case .downloading: return tr("Downloading. Your suggestions keep working, and I switch over when it’s done.")
        case .failed(let message): return tr("Download failed: \(message)")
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
                Button(tr("Cancel")) { store.cancelDownload(model.id) }
                    .buttonStyle(.soft)
            }
        } else {
            HStack(spacing: 8) {
                Button(tr("Not now")) { preferences.hasDismissedModelUpgrade = true }
                    .buttonStyle(.soft)
                Button(store.state(for: model.id) == .installed
                       ? tr("Switch") : tr("Download \(ModelCatalog.formattedSize(model.sizeBytes))")) { store.upgrade(to: model.id) }
                    .buttonStyle(.softProminent)
            }
        }
    }
}

/// "Gemma 4 E2B Base ⌄": picks one of the models that are on this Mac.
private struct ModelMenu: View {
    /// For VoiceOver.
    var name: String
    var title: String
    var choice: ModelChoice?
    /// The first item, which picks nil; nil leaves it out.
    var automaticTitle: String?
    var models: [ModelEntry]
    var servers: [LocalServerConnection]
    var onChoose: (ModelChoice?) -> Void

    var body: some View {
        Menu {
            if let automaticTitle { item(automaticTitle, nil) }
            Section(tr("On this Mac")) {
                ForEach(models) { item($0.name, ModelChoice(provider: $0.provider, modelID: $0.id)) }
            }
            ForEach(servers.filter { !$0.models.isEmpty }, id: \.provider) { server in
                Section(server.provider.serverName) {
                    ForEach(server.models) { item($0.name, ModelChoice(provider: server.provider, modelID: $0.name)) }
                }
            }
        } label: {
            Text(Self.shortened(title))
                .font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(title)
    }

    /// A toggle, because a menu shows its own checkmark for one. A label's checkmark image can stay hidden.
    private func item(_ title: String, _ choice: ModelChoice?) -> some View {
        Toggle(title, isOn: Binding(get: { self.choice == choice }, set: { _ in onChoose(choice) }))
    }

    /// Server models can have very long names, and a menu's label does not truncate.
    private static func shortened(_ title: String) -> String {
        title.count > 34 ? "\(title.prefix(16))…\(title.suffix(16))" : title
    }
}

/// Ollama or LM Studio: whether it answers, and where it is.
private struct LocalServerCard: View {
    let connection: LocalServerConnection
    /// Something is wrong only when the app is needed; otherwise it is simply not there.
    var isUsed: Bool
    @State private var addressDraft = ""
    @FocusState private var addressFocused: Bool

    private var name: String { connection.provider.serverName }

    var body: some View {
        SettingsCard {
            SettingsRow(title: name, subtitle: statusDetail, leading: {
                StatusDot(color: statusColor, size: 9)
            }, trailing: {
                HStack(spacing: 8) {
                    if let action = connection.action {
                        Button("\(action.title) \(name)") { connection.perform(action) }
                            .buttonStyle(.soft)
                            .fixedSize()
                    }
                    Button(tr("Check Connection")) {
                        connection.setAddress(addressDraft)
                        connection.check()
                    }
                    .buttonStyle(.soft)
                    .fixedSize()
                    .disabled(connection.state == .checking)
                }
            })
            CardDivider()
            SettingsRow(title: tr("Server address"), subtitle: addressHint) {
                TextField(tr("Server address"), text: $addressDraft, prompt: Text(connection.defaultAddress))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .labelsHidden()
                    .focused($addressFocused)
                    .accessibilityLabel(tr("\(name) server address"))
                    .onSubmit { connection.setAddress(addressDraft) }
                    .onChange(of: addressFocused) { _, focused in
                        if !focused { connection.setAddress(addressDraft) }
                    }
            }
        }
        .onAppear { addressDraft = connection.address.isEmpty ? connection.defaultAddress : connection.address }
    }

    private var addressHint: String {
        connection.provider == .lmStudio
            ? tr("LM Studio uses port 1234 unless you changed it.")
            : tr("Ollama uses port 11434 unless you changed it.")
    }

    private var statusDetail: String {
        switch connection.state {
        case .unchecked: return tr("Not checked yet.")
        case .checking: return tr("Asking \(name) for its models.")
        case .connected(let models):
            return tr("Connected, \(tr(models.count, one: "1 model", other: "\(models.count) models")).\(cloudNote)")
        case .noModels:
            return connection.provider == .lmStudio
                ? tr("Connected. Load a model in LM Studio, then press Check Connection.")
                : tr("Connected. Download a model in \(name), then press Check Connection.\(cloudNote)")
        case .failed(let message): return message
        }
    }

    /// Says why cloud models are not in the menus.
    private var cloudNote: String {
        switch connection.hiddenCloudModels {
        case 0: return ""
        case 1: return tr(" 1 cloud model is hidden, because it would send your text off this Mac.")
        default: return tr(" \(connection.hiddenCloudModels) cloud models are hidden, because they would send your text off this Mac.")
        }
    }

    private var statusColor: Color {
        switch connection.state {
        case .connected: return Theme.positive
        case .noModels: return Theme.highlight
        case .failed where isUsed: return Theme.destructive
        case .failed, .unchecked, .checking: return Color.secondary.opacity(0.5)
        }
    }
}

/// "Suggestions", "Rewrite": what a model is used for.
private struct UseTags: View {
    var uses: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(uses, id: \.self) { use in
                Text(use)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.positive)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.positive.opacity(0.14), in: Capsule())
                    .fixedSize()
            }
        }
    }
}

private struct ModelRow: View {
    var model: ModelEntry
    var state: ModelInstallState
    var uses: [String]
    let store: ModelStore
    @State private var confirmsDelete = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    VendorBadge(vendor: model.vendor, size: 20)
                    Text(model.name)
                        .font(.system(size: 13, weight: .medium))
                    if model.recommended {
                        Text(tr("(Recommended)"))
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
        .contextMenu { if state == .installed { fileActions } }
        .confirmationDialog(tr("Delete \(model.name)?"), isPresented: $confirmsDelete) {
            Button(tr("Delete"), role: .destructive) { store.delete(model.id) }
        } message: {
            Text(model.downloadURL == nil ? tr("This deletes your own file from the models folder.")
                 : tr("You can download it again (\(ModelCatalog.formattedSize(model.sizeBytes)))."))
        }
    }

    @ViewBuilder private var fileActions: some View {
        Button(tr("Show in Finder")) { store.openFolder() }
        Button(tr("Delete…"), role: .destructive) { confirmsDelete = true }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private var subtitle: String {
        if case .failed(let message) = state { return tr("Download failed: \(message)") }
        return model.detail
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .notInstalled:
            Button(store.isPartlyDownloaded(model.id) ? tr("Continue") : tr("Download")) { store.download(model.id) }
                .buttonStyle(.soft)
        case .failed:
            Button(tr("Try Again")) { store.download(model.id) }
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
                .accessibilityLabel(tr("Cancel download"))
            }
        case .installed:
            HStack(spacing: 10) {
                UseTags(uses: uses)
                Menu { fileActions } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(tr("More"))
                .accessibilityLabel(tr("More for \(model.name)"))
            }
        }
    }
}

/// Apple's on-device model: nothing to download, but it can be off or missing.
private struct AppleIntelligenceRow: View {
    var status: AppleIntelligenceStatus
    var uses: [String]

    var body: some View {
        SettingsRow(title: "Apple Intelligence",
                    subtitle: status.isAvailable ? tr("Built into macOS · nothing to download") : status.title,
                    leading: { VendorBadge(vendor: .apple, size: 20) },
                    trailing: {
                        if status.isAvailable {
                            UseTags(uses: uses)
                        } else if status == .notEnabled {
                            Button(tr("Open Settings")) { AppleIntelligenceStatus.openSettings() }
                                .buttonStyle(.soft)
                        }
                    })
    }
}

#Preview("Models") {
    ModelsPage()
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
