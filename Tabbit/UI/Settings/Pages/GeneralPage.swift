import SwiftUI

struct GeneralPage: View {
    @Bindable private var preferences = Preferences.shared
    @Environment(SettingsNavigator.self) private var navigator

    var body: some View {
        SettingsPageScroll {
            SettingsCard {
                SuggestionsActiveRow(isOn: $preferences.suggestionsEnabled)
                CardDivider()
                LaunchAtLoginRow()
                CardDivider()
                SettingsToggleRow(
                    title: "Show \(Brand.name) in the Dock",
                    subtitle: "Off keeps \(Brand.name) in the menu bar, and in the Dock only while one of its windows is open. Suggestions work either way.",
                    isOn: $preferences.showInDock)
                CardDivider()
                SettingsToggleRow(
                    title: "Play sounds",
                    subtitle: "Soft sounds in the welcome tour, like when a permission turns on.",
                    isOn: $preferences.playSounds)
                CardDivider()
                TodayStatsCard(onOpenStatistics: { navigator.go(to: .statistics) })
                    .padding(.horizontal, Theme.rowHorizontalPadding)
                    .padding(.vertical, 6)
            }

            SettingsSection(title: "You") {
                SettingsCard {
                    UserNameRow(preferences: preferences)
                }
            }

            SettingsSection(title: "Suggestions") {
                SettingsCard {
                    SliderRow(title: "Suggestion length",
                              subtitle: "The most words to suggest at once, up to 10. Tabbit suggests fewer when it is unsure; Apple Intelligence, Ollama and LM Studio suggest up to 3.",
                              value: $preferences.suggestionLength, range: 1...10, step: 1,
                              valueLabel: { $0 == 1 ? "1 word" : "\($0) words" })
                    CardDivider()
                    SliderRow(title: "Trigger delay",
                              subtitle: "How long to wait after your last keystroke before suggesting.",
                              value: $preferences.triggerDelayMs, range: 0...1000, step: 50,
                              valueLabel: { "\($0) ms" })
                    CardDivider()
                    SuggestionStyleRow(style: $preferences.suggestionStyle)
                    CardDivider()
                    ScreenContextRow(isOn: $preferences.useScreenContext)
                    CardDivider()
                    SettingsToggleRow(
                        title: "Use the web page",
                        subtitle: "In browsers and web apps, read the text around the field (the post or thread you are replying to) through Accessibility. Stays on your Mac.",
                        isOn: $preferences.useWebPageContext)
                    CardDivider()
                    SettingsToggleRow(
                        title: "Fix typos",
                        subtitle: "When the word before the caret looks misspelled, show the fix right after it. Tab applies it.",
                        isOn: $preferences.fixTypos)
                }
            }

            LanguagesSection(preferences: preferences)

            SettingsSection(title: "Learned words") {
                LearnedWordsCard(preferences: preferences)
            }

            SettingsSection(title: "Learned phrases") {
                LearnedPhrasesCard(preferences: preferences)
            }

            SettingsSection(title: "Add a word or phrase",
                            note: "One word joins your learned words, and two or more become a phrase. \(Brand.name) suggests them and never “fixes” them.") {
                AddLearnedTextCard()
            }
        }
    }
}

/// "Languages": suggestions follow the language being written; Swiss spelling swaps ß for ss in German.
struct LanguagesSection: View {
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsSection(title: "Languages",
                        note: "\(Brand.name) notices when you write German, French, Italian or Spanish and suggests in the same language.") {
            SettingsCard {
                SettingsToggleRow(
                    title: "Swiss spelling (ss instead of ß)",
                    subtitle: "German suggestions and typo fixes use ss, never ß.",
                    isOn: $preferences.swissSpelling)
            }
        }
    }
}

private struct SuggestionsActiveRow: View {
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: isOn ? "Suggestions active" : "Suggestions off",
                    subtitle: "Grey suggestions appear as you type, in any app. Tab takes one word.",
                    leading: { MascotBadge(size: 38, showsCheck: isOn).animation(.snappy, value: isOn) },
                    trailing: {
                        Toggle("Suggestions active", isOn: $isOn)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    })
    }
}

/// "Your name": stored as you type (trimmed, at most 40 characters). Clearing the field removes it.
private struct UserNameRow: View {
    var preferences: Preferences
    /// The field keeps what is typed (a trailing space while typing "Mary Ann"); Preferences gets it trimmed.
    @State private var draft = ""

    var body: some View {
        SettingsRow(title: "Your name",
                    subtitle: "Used for greetings and in your suggested sign-offs. Stays on this Mac.") {
            TextField("Your name", text: $draft, prompt: Text("Your first name"))
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .labelsHidden()
                .accessibilityLabel("Your name")
                .onSubmit { draft = preferences.userName }
                .onChange(of: draft) { _, new in
                    if new.count > UserName.maxLength {
                        draft = String(new.prefix(UserName.maxLength))
                        return
                    }
                    if UserName.normalized(new) != preferences.userName { preferences.userName = new }
                }
        }
        .onAppear { draft = preferences.userName }
        .onChange(of: preferences.userName) { _, stored in
            // Changed elsewhere (onboarding run again from About): show it, unless it is what is being typed.
            if UserName.normalized(draft) != stored { draft = stored }
        }
    }
}

private struct LaunchAtLoginRow: View {
    private let launchAtLogin = LaunchAtLogin.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: "Open \(Brand.name) at login",
                        subtitle: "Start \(Brand.name) automatically when you log in to your Mac.") {
                Toggle("Open \(Brand.name) at login", isOn: Binding(
                    get: { launchAtLogin.isEnabled || launchAtLogin.needsApproval },
                    set: { launchAtLogin.setEnabled($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if launchAtLogin.needsApproval {
                HStack {
                    Text("macOS needs your OK in System Settings › General › Login Items.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.highlight)
                    Spacer()
                    Button("Open Login Items") { launchAtLogin.openLoginItemsSettings() }
                        .buttonStyle(.soft)
                }
                .padding(.horizontal, Theme.rowHorizontalPadding)
                .padding(.bottom, Theme.rowVerticalPadding)
            }
        }
        .onAppear { launchAtLogin.refresh() }
    }
}

private struct SliderRow: View {
    var title: String
    var subtitle: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int
    var valueLabel: (Int) -> String

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            HStack(spacing: 14) {
                // No `step:` here: on macOS it draws tick marks. Snap in the binding instead.
                Slider(value: Binding(get: { Double(value) }, set: { value = snapped($0) }),
                       in: Double(range.lowerBound)...Double(range.upperBound))
                    .frame(width: 170)
                    .accessibilityLabel(title)
                    .accessibilityValue(valueLabel(value))
                Text(valueLabel(value))
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 66, alignment: .trailing)
            }
        }
    }

    private func snapped(_ raw: Double) -> Int {
        let steps = (raw - Double(range.lowerBound)) / Double(step)
        return min(max(range.lowerBound + Int(steps.rounded()) * step, range.lowerBound), range.upperBound)
    }
}

private struct SuggestionStyleRow: View {
    @Binding var style: SuggestionStyle

    var body: some View {
        SettingsRow(title: "Suggestion style",
                    subtitle: "Automatic shows grey text where you type, and a bubble under the line in apps where that can't line up.") {
            Picker("Suggestion style", selection: $style) {
                ForEach(SuggestionStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }
}

private struct ScreenContextRow: View {
    @Binding var isOn: Bool
    private let permissions = PermissionsCenter.shared

    var body: some View {
        SettingsRow(title: "Use what's on screen",
                    subtitle: "Read the text in the window you are writing in (on-device OCR, kept in memory only) so suggestions fit the conversation. Needs Screen Recording.") {
            HStack(spacing: 10) {
                if isOn && !permissions.screenRecording {
                    Button("Grant") { permissions.requestWithDragHelper(.screenRecording, source: .settingsGeneral) }
                        .buttonStyle(.soft)
                        .help("Screen Recording is needed for this.")
                }
                Toggle("Use what's on screen", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        .refreshesPermissions()
        // Another page: the helper card this row asked for has nothing left to point at.
        .onDisappear { PermissionDragHelper.shared.ownerLeft(.settingsGeneral) }
    }
}

private struct LearnedWordsCard: View {
    @Bindable var preferences: Preferences

    var body: some View {
        SettingsCard {
            SettingsToggleRow(
                title: "Learn names and acronyms",
                subtitle: "After you type a name or acronym twice, \(Brand.name) suggests it and never “fixes” it. Of what you type, only these words and your phrases are stored, on this Mac.",
                isOn: $preferences.learnVocabulary)
            CardDivider()
            if preferences.learnedWords.isEmpty {
                EmptyStateRow(text: "No learned words yet.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    FlowLayout {
                        ForEach(preferences.learnedWords, id: \.self) { word in
                            WordChip(word: word) {
                                preferences.learnedWords.removeAll { $0 == word }
                            }
                        }
                    }
                    HStack {
                        Text(LearnedTextEditing.count(preferences.learnedWords.count, "word", "words"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear All") { preferences.learnedWords.removeAll() }
                            .buttonStyle(.softDestructive)
                            .accessibilityLabel("Clear all learned words")
                    }
                }
                .padding(.horizontal, Theme.rowHorizontalPadding)
                .padding(.vertical, 12)
            }
        }
    }
}

/// "Learn my phrases": the switch, then every learned or added phrase as its own row. Rows rather than chips,
/// because a phrase can be up to 80 characters and chips never wrap. Removing and clearing go through
/// `PhraseStore`, so a phrase taken away also stops counting towards being learned again this session.
private struct LearnedPhrasesCard: View {
    @Bindable var preferences: Preferences

    /// Looked up only when a button is pressed, so drawing the page (and its preview) never starts the app's services.
    private var store: PhraseStore { AppServices.shared.phrases }

    var body: some View {
        SettingsCard {
            SettingsToggleRow(
                title: "Learn my phrases",
                subtitle: "After you write the same sentence three times, \(Brand.name) offers the rest of it as soon as you start it again. Phrases you have keep working when this is off.",
                isOn: $preferences.learnPhrases)
            CardDivider()
            if preferences.learnedPhrases.isEmpty {
                EmptyStateRow(text: "No learned phrases yet.")
            } else {
                ForEach(LearnedTextEditing.newestFirst(preferences.learnedPhrases), id: \.self) { phrase in
                    PhraseRow(phrase: phrase) { store.remove(phrase) }
                    CardDivider()
                }
                HStack {
                    Text(LearnedTextEditing.count(preferences.learnedPhrases.count, "phrase", "phrases"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear All") { store.clear() }
                        .buttonStyle(.softDestructive)
                        .accessibilityLabel("Clear all learned phrases")
                }
                .padding(.horizontal, Theme.rowHorizontalPadding)
                .padding(.vertical, 12)
            }
        }
        // Sentences seen so far only count while learning is on; turning it off starts the count over.
        .onChange(of: preferences.learnPhrases) { _, isOn in
            if !isOn { store.forgetSightings() }
        }
    }
}

private struct PhraseRow: View {
    var phrase: String
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.quote")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 30)
                .accessibilityHidden(true)
            Text(phrase)
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(phrase)
                .frame(maxWidth: .infinity, alignment: .leading)
            RemoveButton(label: "Forget “\(phrase)”", action: onRemove)
        }
        .padding(.horizontal, Theme.rowHorizontalPadding)
        .padding(.vertical, 8)
    }
}

/// "Add a word or phrase": the user's own names, terms and stock sentences, without waiting for them to be
/// learned. `PhraseStore.add` decides where the text goes; the line under the field says where it went.
private struct AddLearnedTextCard: View {
    @State private var draft = ""
    @State private var feedback: LearnedTextEditing.Feedback?

    private var tooLong: Bool { LearnedTextEditing.isTooLong(draft) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsCard {
                HStack(spacing: 8) {
                    TextField("Add a word or phrase", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                        // Typing again hides the last result; clearing the field after an add does not.
                        .onChange(of: draft) { _, new in if !new.isEmpty { feedback = nil } }
                        .accessibilityLabel("Word or phrase to add")
                    Button("Add", action: add)
                        .buttonStyle(.soft)
                        .disabled(!LearnedTextEditing.canAdd(draft) || tooLong)
                }
                .padding(.horizontal, Theme.rowHorizontalPadding)
                .padding(.vertical, 12)
            }
            if tooLong {
                FeedbackLine(feedback: .init(text: LearnedTextEditing.tooLongMessage, isError: true))
            } else if let feedback {
                FeedbackLine(feedback: feedback)
            }
        }
    }

    private func add() {
        guard LearnedTextEditing.canAdd(draft), !tooLong else { return }
        let outcome = AppServices.shared.phrases.add(draft)
        feedback = LearnedTextEditing.feedback(for: outcome)
        if outcome != .tooLong { draft = "" }
    }
}

private struct FeedbackLine: View {
    var feedback: LearnedTextEditing.Feedback

    var body: some View {
        Text(feedback.text)
            .font(.system(size: 12))
            .foregroundStyle(feedback.isError ? AnyShapeStyle(Theme.destructive) : AnyShapeStyle(.secondary))
            .lineLimit(2)
            .padding(.horizontal, Theme.rowHorizontalPadding)
    }
}

private struct WordChip: View {
    var word: String
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(word)
                .font(.system(size: 12, weight: .medium))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .background(Theme.control, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Forget \(word)")
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(Theme.control, in: Capsule())
    }
}

#Preview("General") {
    GeneralPage()
        .environment(SettingsNavigator())
        .frame(width: 620, height: 640)
        .background(Theme.canvas)
}
