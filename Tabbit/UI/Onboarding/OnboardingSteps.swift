import AppKit
import SwiftUI

/// Lays a step's content out on the stage: from `top` down, between the side margins.
struct StageColumn<Content: View>: View {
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
    @Bindable var model: OnboardingModel

    var body: some View {
        StageColumn(top: 282, leading: 372, width: 300) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                    Text(tr("Runs on your Mac. Nothing you type leaves it."))
                        .font(.system(size: 12))
                }
                .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    Image(systemName: "globe")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    AppLanguagePicker(language: $model.appLanguage)
                }
            }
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
                    Text(tr("Stays on this Mac. Change it any time in Settings."))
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

    static var placeholder: String { tr("Your first name") }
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
                TextField(tr("Your name"), text: $text, prompt: Text(Self.placeholder))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .tint(OnboardingPalette.orange)
                    .focused($focused)
                    .onSubmit(onSubmit)
                    .onChange(of: text) { _, new in
                        if new.count > UserName.maxLength { text = String(new.prefix(UserName.maxLength)) }
                    }
                    .accessibilityLabel(tr("Your name"))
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
                .accessibilityLabel(tr("Your name: \(text)"))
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
