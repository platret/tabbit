import AppKit
import SwiftUI

/// Lays a step's content out on the stage: from `top` down, between the side margins.
private struct StageColumn<Content: View>: View {
    var top: CGFloat
    var leading: CGFloat = 40
    var width: CGFloat = 640
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: width, alignment: .topLeading)
            .offset(x: leading, y: top)
            .frame(width: OnboardingStage.size.width, height: OnboardingStage.size.height, alignment: .topLeading)
    }
}

// MARK: - Hello

/// The bunny and its bubble carry the welcome (the bubble shows a suggestion being taken); underneath, one
/// quiet promise.
struct WelcomeContent: View {
    var body: some View {
        StageColumn(top: 282, leading: 372, width: 300) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                Text("Runs on your Mac. Nothing you type leaves it.")
                    .font(.system(size: 12))
            }
            .foregroundStyle(.secondary)
            .onboardingEntrance(3)
        }
    }
}

// MARK: - Name

/// The bunny asks what to call you; one field under its bubble, lined up with the bubble's text. The guess
/// from the Mac account comes in selected, so typing replaces it. Return continues.
struct NameContent: View {
    @Bindable var model: OnboardingModel
    var onSubmit: () -> Void

    /// The question's bubble ends at about y 200; the field sits a comfortable step below it.
    static let fieldTop: CGFloat = 226
    /// Room for a second title line when "Nice to meet you, Bartholomew!" wraps.
    static let titleLine: CGFloat = 30
    /// Widest title that stays on one line in the name step's bubble.
    static let titleRoom: CGFloat = 312

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The greeting with a long name takes two lines: the field steps down to make room for it.
    private var top: CGFloat {
        guard model.isGreeting else { return Self.fieldTop }
        let title = OnboardingModel.greeting(firstName: model.firstName).title ?? ""
        let wraps = SpeechBubble.titleWidth(title, size: OnboardingStage.for(.name).titleSize) > Self.titleRoom
        return Self.fieldTop + (wraps ? Self.titleLine : 0)
    }

    var body: some View {
        // The bubble's body starts at x 332 with its text at x 350; field and note share those edges.
        StageColumn(top: top, leading: 332, width: 315) {
            VStack(alignment: .leading, spacing: 12) {
                NameField(text: $model.nameDraft, isLocked: model.isGreeting, onSubmit: onSubmit)
                    .onboardingEntrance(1)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                    Text("Stays on this Mac. Change it any time in Settings.")
                        .font(.system(size: 12))
                }
                .foregroundStyle(.secondary)
                .padding(.leading, NameField.textInset)
                .onboardingEntrance(2)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: top)
        // The bunny follows along: its eyes read along the name, a smile when a name appears, an ear flick
        // now and then while you type, an ear back when the field is emptied.
        .onChange(of: model.nameDraft) { old, new in
            model.noticeNameTyping(from: old, to: new)
        }
    }
}

/// A big, calm text field on a sheet; the border turns orange while you type in it. Once the bunny says
/// hello the name is shown as settled text with a check, not as a greyed-out field. Still renders draw a
/// look-alike (AppKit fields do not draw there) with the text selected, as it is when the step opens.
private struct NameField: View {
    @Binding var text: String
    /// While the bunny says hello the name is kept as it is.
    var isLocked: Bool
    var onSubmit: () -> Void

    @Environment(\.onboardingSnapshot) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    static let placeholder = "Your first name"
    /// Left edge of the typed text inside the sheet; the bubble's text starts at the same x.
    static let textInset: CGFloat = 18

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let active = focused || snapshot || isLocked
        Group {
            if isLocked {
                settled
            } else if snapshot {
                still
            } else {
                TextField("Your name", text: $text, prompt: Text(Self.placeholder))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .tint(OnboardingPalette.orange)
                    .focused($focused)
                    .onSubmit(onSubmit)
                    .onChange(of: text) { _, new in
                        if new.count > UserName.maxLength { text = String(new.prefix(UserName.maxLength)) }
                    }
                    .accessibilityLabel("Your name")
            }
        }
        // The user's own words, in the system face (the rounded face is the bunny's voice).
        .font(.system(size: 19))
        .padding(.horizontal, Self.textInset)
        .frame(height: 50)
        .background {
            shape.fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            shape.strokeBorder(active ? OnboardingPalette.orange.opacity(0.7) : OnboardingPalette.sheetStroke,
                               lineWidth: active ? 1.5 : 1)
        }
        .contentShape(shape)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: focused)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: isLocked)
        .task {
            guard !snapshot else { return }
            // Wait for the step's slide to settle, then focus with the guess selected (typing replaces it).
            try? await Task.sleep(nanoseconds: 350_000_000)
            focused = true
            try? await Task.sleep(nanoseconds: 50_000_000)
            // Only into our own window: by now the user may have clicked another one of Tabbit's windows.
            guard focused, NSApp.keyWindow?.identifier?.rawValue == WindowID.onboarding else { return }
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }

    /// The name once given: plain text and an orange check while the bunny says hello.
    private var settled: some View {
        HStack(spacing: 8) {
            Text(text)
                .lineLimit(1)
                .accessibilityLabel("Your name: \(text)")
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(OnboardingPalette.orange)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .accessibilityHidden(true)
        }
    }

    /// The field as it looks right after the step opens: the guess selected, or the placeholder.
    @ViewBuilder private var still: some View {
        HStack(spacing: 0) {
            if text.isEmpty {
                Rectangle().fill(OnboardingPalette.orange).frame(width: 2, height: 24)
                Text(Self.placeholder).foregroundStyle(.tertiary).padding(.leading, 2)
            } else {
                Text(text)
                    .padding(.horizontal, 1)
                    .background(OnboardingPalette.selection, in: RoundedRectangle(cornerRadius: 3))
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Permissions

/// Two big switches, each with one line on why, that turn green by themselves once granted.
struct PermissionsContent: View {
    var permissions: PermissionsCenter
    /// Review renders only: the permissions drawn as granted.
    var grantedOverride: Set<PermissionKind>?
    /// Review renders only: drawn as needing a restart (nil reads the real state).
    var restartOverride: Bool?

    private var allGranted: Bool {
        grantedOverride.map { $0.isSuperset(of: [.accessibility, .inputMonitoring]) } ?? permissions.hasRequired
    }

    private func isGranted(_ kind: PermissionKind) -> Bool {
        grantedOverride.map { $0.contains(kind) } ?? permissions.isGranted(kind)
    }

    /// Both on, but macOS lets Tabbit use them only after it starts again.
    private var needsRestart: Bool {
        if let restartOverride { return restartOverride }
        return grantedOverride == nil && permissions.needsRestart
    }

    /// The one orange action on the page: the first switch still off.
    private var nextKind: PermissionKind? {
        [PermissionKind.accessibility, .inputMonitoring].first { !isGranted($0) }
    }

    var body: some View {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    PermissionTile(kind: .accessibility, symbol: "accessibility",
                                   why: "So I can find the text cursor and put my guesses right next to it.",
                                   granted: isGranted(.accessibility), isNext: nextKind == .accessibility,
                                   permissions: permissions)
                        .onboardingEntrance(1)
                    PermissionTile(kind: .inputMonitoring, symbol: "keyboard",
                                   why: "So I notice when you type, in any app, and know when to suggest.",
                                   granted: isGranted(.inputMonitoring), isNext: nextKind == .inputMonitoring,
                                   permissions: permissions)
                        .onboardingEntrance(2)
                }
                if allGranted && needsRestart {
                    RestartNote(text: "It takes a second, and your setup stays just as it is.")
                        .transition(.opacity)
                        .onboardingEntrance(3)
                } else if grantedOverride == nil && permissions.isLimitedToChosenApps {
                    RestartNote(text: PermissionGuideCopy.limitedDetail)
                        .transition(.opacity)
                        .onboardingEntrance(3)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(allGranted
                             ? "You can turn these off any time in System Settings › Privacy & Security."
                             : permissions.hasOverrideList
                             ? "macOS shows a big warning for the first one. I’ll show you each click, and what I really do with it."
                             : "Switch \(Brand.name) on in System Settings, then come back. This page notices by itself.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 4)
                    .onboardingEntrance(3)
                }
            }
        }
        .refreshesPermissions()
        // Coming back from System Settings: check at once, so the switch flips as the window comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard grantedOverride == nil else { return }
            permissions.refresh()
        }
        // Skipped, Continue or a dot: the helper card for this step goes with it.
        .onDisappear {
            guard grantedOverride == nil else { return }
            PermissionDragHelper.shared.ownerLeft(.tour)
        }
    }
}

/// Under the tiles once both are on but Tabbit has to start again to use them: a line and the Restart button.
/// The tour saved this step, so it opens right here again.
private struct RestartNote: View {
    var text: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Restart \(Brand.name)") { AppRelauncher.relaunch() }
                .buttonStyle(OnboardingPrimaryButtonStyle())
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
    }
}

/// One permission as a big tile. The whole tile (switch included) is the button that opens System Settings,
/// so the switch never pretends to be a control it is not. Only the next tile to switch on gets the orange
/// action; the other waits in a quiet style.
private struct PermissionTile: View {
    var kind: PermissionKind
    var symbol: String
    var why: String
    var granted: Bool
    var isNext: Bool
    var permissions: PermissionsCenter

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    /// 0 when the switch just flipped on, 1 at rest: a green ring swells out of the tile and fades, once.
    @State private var ring: CGFloat = 1
    /// Bumped once the check is on screen, so its symbol bounces (a value it was born with would never change).
    @State private var checkBounce = 0

    var body: some View {
        Button { permissions.requestWithDragHelper(kind, source: .tour) } label: { tile }
            .buttonStyle(PermissionTileButtonStyle())
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.positive, lineWidth: 2)
                    .scaleEffect(1 + 0.06 * ring)
                    .opacity(ring < 1 ? 0.55 * (1 - ring) : 0)
                    .allowsHitTesting(false)
            }
            .onChange(of: granted) { _, isOn in
                guard isOn, !reduceMotion, !snapshot else { return }
                ring = 0
                withAnimation(.easeOut(duration: 0.75)) { ring = 1 }
                // After the check has been inserted, as it scales in.
                DispatchQueue.main.async { checkBounce += 1 }
            }
            .disabled(granted)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(kind.title), \(granted ? "on" : "off")")
            .accessibilityHint(granted ? "" : "Opens System Settings")
            .accessibilityAddTraits(.isButton)
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(granted ? Theme.positive : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28, alignment: .leading)
                Spacer()
                LiveSwitch(isOn: granted)
            }
            Text(kind.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 16)
            Text(why)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 14)
            ZStack(alignment: .leading) {
                if granted {
                    // The check pops in and gives a little bounce.
                    Label {
                        Text("Switched on.")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolEffect(.bounce, value: checkBounce)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.positive)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.4, anchor: .leading).combined(with: .opacity))
                } else {
                    OnboardingActionLabel(title: "Open System Settings", prominent: isNext)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 34, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 196)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(granted ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                              lineWidth: granted ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: granted)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isNext)
    }
}

/// Lifts the whole tile a hair under the pointer and presses it in on click; a granted (disabled) tile stays
/// as it is. The "Make it yours" switches share it.
private struct PermissionTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Tile(configuration: configuration)
    }

    private struct Tile: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let lifted = hovering && isEnabled && !configuration.isPressed
            configuration.label
                .shadow(color: OnboardingPalette.shadow.opacity(lifted ? 0.9 : 0), radius: 14, x: 0, y: 8)
                .offset(y: lifted && !reduceMotion ? -2 : 0)
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(reduceMotion ? nil : OnboardingMotion.hover, value: lifted)
                .onHover { hovering = $0 }
        }
    }
}

// MARK: - Make it yours

/// What Tabbit may learn from your own writing: two switches as big tiles, like the permissions, then a slim one
/// for macOS's own grey suggestions and one plain line about where it all stays. Each writes the moment it flips.
struct PersonalizeContent: View {
    var model: OnboardingModel

    var body: some View {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    LearningTile(kind: .words, symbol: "textformat.abc",
                                 why: "Names, acronyms and other words you use that a dictionary doesn’t know.",
                                 demo: (typed: "Loop in Pri", ghost: "yanka and the QA team"),
                                 isOn: model.learns(.words), toggle: { model.toggleLearning(.words) })
                        .onboardingEntrance(1)
                    LearningTile(kind: .phrases, symbol: "text.quote",
                                 why: "Sentences you type again and again, so I can offer the rest after a few words.",
                                 demo: (typed: "Let me know ", ghost: "if you have any questions."),
                                 isOn: model.learns(.phrases), toggle: { model.toggleLearning(.phrases) })
                        .onboardingEntrance(2)
                }
                SystemPredictionsRow(isOff: model.systemPredictionsOff, toggle: model.toggleSystemPredictions)
                    .onboardingEntrance(3)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("What I learn stays on this Mac. You can see and delete it in Settings.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
                .onboardingEntrance(4)
            }
        }
        .onAppear { model.systemPredictions?.refresh() }
    }
}

/// macOS has grey suggestions of its own, in the very spot where Tabbit's go. The whole row is the switch.
private struct SystemPredictionsRow: View {
    var isOff: Bool
    var toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SystemPredictionsCopy.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(SystemPredictionsCopy.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                LiveSwitch(isOn: isOff)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(OnboardingPalette.sheet)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isOff ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                                  lineWidth: isOff ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: isOff)
        }
        .buttonStyle(PermissionTileButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(SystemPredictionsCopy.title), \(isOff ? "on" : "off")")
        .accessibilityHint(SystemPredictionsCopy.detail)
        .accessibilityAddTraits(.isToggle)
    }
}

/// One thing Tabbit may learn, as a big tile. The whole tile is the switch (AppKit switches do not draw in
/// still renders, so it is a SwiftUI look-alike). At the bottom, a small example of what it makes possible,
/// in the grey of a suggestion; it dims while the switch is off.
private struct LearningTile: View {
    var kind: LearningKind
    var symbol: String
    var why: String
    var demo: (typed: String, ghost: String)
    var isOn: Bool
    var toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) { tile }
            .buttonStyle(PermissionTileButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(kind.title), \(isOn ? "on" : "off")")
            .accessibilityHint(why)
            .accessibilityAddTraits(.isToggle)
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(isOn ? Theme.positive : .primary)
                    .frame(width: 28, height: 28, alignment: .leading)
                Spacer()
                LiveSwitch(isOn: isOn)
            }
            Text(kind.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.top, 10)
            Text(why)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Spacer(minLength: 6)
            // The user's own words in the system face, the guess in suggestion grey.
            (Text(demo.typed).foregroundStyle(.primary) + Text(demo.ghost).foregroundStyle(OnboardingPalette.ghost))
                .font(.system(size: 13))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .opacity(isOn ? 1 : 0.4)
                .frame(minHeight: 18, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 172)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isOn ? Theme.positive.opacity(0.45) : OnboardingPalette.sheetStroke,
                              lineWidth: isOn ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: isOn)
    }
}

// MARK: - Brain

/// Pick the model: the recommended local one first (download with progress), Apple Intelligence when the
/// Mac has it, or a file the user already has.
struct BrainContent: View {
    /// Review renders only: draw the recommended model as if it were in this state.
    var stateOverride: ModelInstallState?
    var advice = ModelAdvice.current

    private let store = ModelStore.shared
    @Bindable private var preferences = Preferences.shared
    @State private var appleStatus = AppleIntelligenceStatus.current
    @State private var estimates: [String: DownloadEstimate] = [:]

    private var offered: [ModelEntry] { OnboardingModelChoice.offered(in: store.catalog, advice: advice, appleIsAvailable: appleStatus.isAvailable) }
    /// Three choices are drawn a little lower, so the notes under them keep their place.
    private var rowHeight: CGFloat { offered.count > 1 && appleStatus.isAvailable ? 64 : 76 }

    var body: some View {
        ZStack(alignment: .topLeading) {
        StageColumn(top: 178) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(offered) { model in
                    localOption(model, recommended: model.id == offered.first?.id)
                        .onboardingEntrance(1)
                }
                if appleStatus.isAvailable {
                    option(selected: stateOverride == nil && preferences.provider == .apple) {
                        VendorBadge(vendor: .apple, size: 34, monochrome: true)
                    } title: {
                        Text("Apple Intelligence")
                    } detail: {
                        Text("Built into macOS. Nothing to download.")
                    } trailing: {
                        if stateOverride == nil && preferences.provider == .apple {
                            readyLabel
                        } else {
                            Button("Use") { store.selectProvider(.apple) }
                                .buttonStyle(.soft)
                        }
                    }
                    .onboardingEntrance(2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11))
                    Text(advice.note(appleIsAvailable: appleStatus.isAvailable))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .onboardingEntrance(3)
            }
        }
        // Set apart just above the footer: the way out for people who brought their own model.
        StageColumn(top: OnboardingStage.size.height - 66 - 34) {
            HStack(spacing: 6) {
                Text("Already have a .gguf file?")
                    .foregroundStyle(.secondary)
                Button("Open the models folder") {
                    store.openFolder()
                    store.refresh()
                }
                .buttonStyle(OnboardingLinkButtonStyle())
            }
            .font(.system(size: 12))
            .padding(.horizontal, 4)
            .onboardingEntrance(3)
        }
        }
        .onAppear {
            store.refresh()
            for model in offered { estimates[model.id] = DownloadEstimate() }
        }
    }

    private var readyLabel: some View {
        Label("Ready", systemImage: "checkmark.circle.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.positive)
    }

    private func localOption(_ model: ModelEntry, recommended: Bool) -> some View {
        let override: ModelInstallState? = recommended ? stateOverride : stateOverride.map { _ in .notInstalled }
        let state = override ?? store.state(for: model.id)
        let selected = override == .installed
            || (override == nil && preferences.provider == .llama && store.selectedID == model.id)
        return option(selected: selected || isDownloading(state)) {
            VendorBadge(vendor: model.vendor, size: 34, monochrome: true)
        } title: {
            HStack(spacing: 8) {
                Text(model.name)
                if recommended {
                    Text("Recommended")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(OnboardingPalette.orangeText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(OnboardingPalette.orange.opacity(0.12), in: Capsule())
                }
            }
        } detail: {
            if case .downloading(let progress) = state {
                Text(DownloadEstimate.text(progress: progress, totalBytes: model.sizeBytes,
                                           secondsLeft: estimates[model.id]?.update(progress)))
                    .monospacedDigit()
            } else if case .failed(let message) = state {
                Text(message)
                    .foregroundStyle(OnboardingPalette.orangeText)
                    .help(message)
            } else {
                Text(recommended ? model.detail : "\(ModelCatalog.formattedSize(model.sizeBytes)) · "
                    + (model.id == ModelAdvice.lighterModelID ? "the smallest, needs the least memory" : "a bit better, a bit slower"))
            }
        } trailing: {
            switch state {
            case .notInstalled, .failed:
                Button(state == .notInstalled ? "Download" : "Try again") {
                    store.download(model.id)
                    store.select(model.id)
                }
                .modifier(DownloadButtonLook(prominent: recommended && !hasBrain))
            case .downloading(let progress):
                HStack(spacing: 12) {
                    OnboardingProgressBar(value: progress)
                    Button("Cancel") { store.cancelDownload(model.id) }
                        .buttonStyle(.soft)
                }
            case .installed:
                if selected {
                    readyLabel
                } else {
                    Button("Use") { store.select(model.id) }
                        .buttonStyle(.soft)
                }
            }
        }
    }

    /// A brain is ready or on its way, so Continue is the main button and Download steps back.
    private var hasBrain: Bool {
        if stateOverride == nil && preferences.provider == .apple { return appleStatus.isAvailable }
        let state = stateOverride ?? store.state(for: store.selectedID)
        return state == .installed || isDownloading(state)
    }

    private func isDownloading(_ state: ModelInstallState) -> Bool {
        if case .downloading = state { return true }
        return false
    }

    private func option<Leading: View, Title: View, Detail: View, Trailing: View>(
        selected: Bool,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder title: () -> Title,
        @ViewBuilder detail: () -> Detail,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 14) {
            leading()
            VStack(alignment: .leading, spacing: 3) {
                title().font(.system(size: 15, weight: .semibold))
                detail()
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: rowHeight)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? OnboardingPalette.orange.opacity(0.7) : OnboardingPalette.sheetStroke,
                              lineWidth: selected ? 1.5 : 1)
        }
    }
}

/// One orange button on the page: the recommended model's.
private struct DownloadButtonLook: ViewModifier {
    var prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.buttonStyle(OnboardingPrimaryButtonStyle())
        } else {
            content.buttonStyle(.soft)
        }
    }
}

// MARK: - Done

/// The bunny looks up at its home in the menu bar; on the left, the four keys worth remembering, or what is
/// still missing before Tabbit can suggest anything.
struct DoneContent: View {
    var keys: PlaygroundKeys
    /// The user's first name; empty keeps the plain title.
    var firstName: String = ""
    var gaps: [SetupGap] = []
    /// Goes back to the step that fixes a gap.
    var onFix: (OnboardingStep) -> Void = { _ in }

    private var missing: [SetupGap] { gaps.filter(\.needsAction) }

    /// The keycaps sit in a fixed column on the title's left edge, so the descriptions line up too.
    private static let keyColumn: CGFloat = 88

    var body: some View {
        ZStack(alignment: .topLeading) {
            StageColumn(top: 84, leading: 48, width: 340) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                        .onboardingEntrance(0)
                    Text(!missing.isEmpty ? "\(Brand.name) can’t suggest anything without this."
                         : keys.rewrite == nil ? "Three keys. That’s all of it." : "Four keys. That’s all of it.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                        .onboardingEntrance(1)
                    if missing.isEmpty { keyList } else { gapList }
                }
            }
            MiniMenuBar()
                .onboardingEntrance(1)
                .offset(x: 416, y: 32)
        }
        .refreshesPermissions()
    }

    private var title: String {
        let start = missing.isEmpty ? "You’re all set" : "Almost there"
        return firstName.isEmpty ? "\(start)." : "\(start), \(firstName)."
    }

    private var keyList: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                row(keys.acceptWord, "Take the next word")
                    .onboardingEntrance(2)
                row(keys.acceptAll, "Take the rest of the line")
                    .onboardingEntrance(3)
                row(keys.undo, "Undo, right after a take")
                    .onboardingEntrance(4)
                if let rewrite = keys.rewrite {
                    row(rewrite, "Say the selection another way")
                        .onboardingEntrance(5)
                }
            }
            if let download = gaps.first(where: { !$0.needsAction }) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "arrow.down.circle")
                    Text("\(download.title). \(download.detail)")
                        .monospacedDigit()
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .onboardingEntrance(5)
            }
        }
        .padding(.top, 30)
    }

    /// One row per step to go back to; only the first has the orange button.
    private var gapList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach([OnboardingStep.permissions, .model].filter { step in missing.contains { $0.step == step } },
                    id: \.self) { step in
                gapRow(step, isFirst: missing.first?.step == step)
                    .onboardingEntrance(step == .permissions ? 2 : 3)
            }
        }
        .padding(.top, 26)
    }

    @ViewBuilder
    private func gapRow(_ step: OnboardingStep, isFirst: Bool) -> some View {
        let here = missing.filter { $0.step == step }
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(here.count > 1 ? "Two permissions are off" : here[0].title)
                    .font(.system(size: 14, weight: .semibold))
                Text(here.count > 1 ? "\(Brand.name) can’t see where or when you type." : here[0].detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            let label = switch here[0] {
            case .accessibility, .inputMonitoring: "Turn on"
            case .restart: "Restart"
            case .modelFailed: "Fix it"
            case .model, .appleIntelligence, .downloading: "Choose"
            }
            if isFirst {
                Button(label) { onFix(step) }.buttonStyle(OnboardingPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(label) { onFix(step) }.buttonStyle(.soft)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(OnboardingPalette.sheetStroke)
        }
        .accessibilityElement(children: .contain)
    }

    private func row(_ combo: KeyCombo, _ text: String) -> some View {
        HStack(spacing: 14) {
            BigKeyCapGroup(combo: combo, height: 34, minCapWidth: 40)
                .frame(width: Self.keyColumn, alignment: .leading)
            Text(text)
                .font(.system(size: 14))
        }
    }
}

/// A slice of the menu bar with the bunny's icon in it, so the user knows what to look for. The icon sends
/// out two soft rings once the bunny has said where it lives.
private struct MiniMenuBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    @State private var ping: CGFloat = 0

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(nsImage: MenuBarMarkImages.image(clap: 0, pointSize: 18))
                .renderingMode(.template)
                .padding(5)
                .background(OnboardingPalette.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(OnboardingPalette.orange.opacity(0.7), lineWidth: 1.2)
                }
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(OnboardingPalette.orange, lineWidth: 1.5)
                        .scaleEffect(1 + 0.9 * ping)
                        .opacity(ping > 0 && ping < 1 ? Double(1 - ping) * 0.7 : 0)
                }
                .task {
                    guard !reduceMotion, !snapshot else { return }
                    // Two rings, after the bubble has had a moment; then still.
                    for wait in [900_000_000, 1_000_000_000] as [UInt64] {
                        try? await Task.sleep(nanoseconds: wait)
                        guard !Task.isCancelled else { return }
                        ping = 0
                        withAnimation(.easeOut(duration: 0.9)) { ping = 1 }
                    }
                }
            Text("Mon 9:41")
                .font(.system(size: 13, weight: .medium))
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary.opacity(0.85))
        .padding(.horizontal, 16)
        .frame(width: 264, height: 36)
        .background {
            RoundedRectangle(cornerRadius: 18)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow.opacity(0.6), radius: 10, x: 0, y: 4)
        }
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(OnboardingPalette.sheetStroke) }
        .accessibilityHidden(true)
    }
}

/// Size and time left of a download, from how fast the progress moved since this step first saw it.
/// A plain class (not observed): updating it while drawing does not invalidate the view.
final class DownloadEstimate {
    private var start: (date: Date, progress: Double)?

    /// Remembers where the download was when first seen (a restart starts over).
    func record(_ progress: Double, now: Date = Date()) {
        if let start, progress >= start.progress { return }
        start = (now, progress)
    }

    /// Records `progress` and returns the seconds left.
    func update(_ progress: Double, now: Date = Date()) -> Double? {
        record(progress, now: now)
        return secondsLeft(progress: progress, now: now)
    }

    /// Seconds left at the speed so far; nil until there is enough to go on.
    func secondsLeft(progress: Double, now: Date = Date()) -> Double? {
        guard let start else { return nil }
        let elapsed = now.timeIntervalSince(start.date), moved = progress - start.progress
        guard elapsed > 2, moved > 0.01 else { return nil }
        return elapsed / moved * (1 - progress)
    }

    /// "1.3 of 3.1 GB · about 2 min left" (sizes in GB below 1 GB too, so the numbers do not jump units).
    static func text(progress: Double, totalBytes: Int64, secondsLeft: Double?) -> String {
        let total = Double(totalBytes) / 1_000_000_000
        let done = total * min(max(progress, 0), 1)
        var text = String(format: "%.1f of %.1f GB", locale: Locale(identifier: "en_US_POSIX"), done, total)
        if let secondsLeft {
            let minutes = Int((secondsLeft / 60).rounded())
            text += minutes < 1 ? " · less than a minute left" : " · about \(minutes) min left"
        }
        return text
    }
}
