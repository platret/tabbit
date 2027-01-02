import AppKit
import SwiftUI

/// The practice step: a little message with scripted ghost text, the key to press glowing underneath, and
/// the bunny talking you through each lesson. Keys arrive from `OnboardingView`'s key monitor.
struct PlaygroundView: View {
    var model: OnboardingModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    /// 1 right after a success, then fades: the field's orange glow.
    @State private var glow: Double = 0

    private var script: PlaygroundScript { model.script }

    /// The animation, or none under Reduce Motion.
    private func motion(_ animation: Animation) -> Animation? { reduceMotion ? nil : animation }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LessonChips(current: script.lesson, completed: script.completed) { lesson in
                withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.82))) { model.start(lesson) }
            }
            .onboardingEntrance(1)
            sheet
                .onboardingEntrance(2)
            hint
                .onboardingEntrance(3)
        }
        .frame(width: 640, alignment: .topLeading)
        .offset(x: 40, y: 178)
        .onChange(of: model.successes) { _, _ in flashGlow() }
        .frame(width: OnboardingStage.size.width, height: OnboardingStage.size.height, alignment: .topLeading)
    }

    // MARK: The message

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(String(script.recipient.prefix(1)))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.08), in: Circle())
                Text(tr("To: \(script.recipient)"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(tr("Practice. Nothing is sent."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Divider().opacity(0.6)
            PracticeText(script: script, canReselect: script.lesson == .tone && script.pickedTone != nil)
                .onTapGesture {
                    guard script.lesson == .tone, script.pickedTone != nil else { return }
                    withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.8))) { model.openTones() }
                }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(height: 104, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.sheet)
                .shadow(color: OnboardingPalette.shadow, radius: 16, x: 0, y: 6)
                .shadow(color: OnboardingPalette.orange.opacity(0.35 * glow), radius: 22, x: 0, y: 0)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(OnboardingPalette.sheetStroke)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(OnboardingPalette.orange.opacity(0.8 * glow), lineWidth: 1.5)
        }
        .scaleEffect(reduceMotion ? 1 : 1 + 0.012 * glow)
        .overlay(alignment: .bottom) {
            if script.tonesOpen {
                ToneMenu { tone in
                    withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.8))) { model.pick(tone) }
                }
                .offset(y: 104)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85, anchor: .top).combined(with: .opacity))
            }
        }
        .zIndex(1)
    }

    /// The field lights up orange and swells a hair, then settles (a fade only under Reduce Motion).
    private func flashGlow() {
        guard !snapshot else { return }
        if reduceMotion {
            glow = 0.7
            withAnimation(.easeOut(duration: 0.6)) { glow = 0 }
            return
        }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { glow = 1 }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            withAnimation(.spring(response: 0.7, dampingFraction: 0.9)) { glow = 0 }
        }
    }

    // MARK: The hint under the message

    /// One thing to do at a time: the key to press (glowing), or after a win the single orange way on.
    private var hint: some View {
        HStack(spacing: 12) {
            if script.isLessonDone, let next = script.lesson.next {
                Button(tr("Next: \(next.title)")) {
                    withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.82))) { model.start(next) }
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else if let combo = model.keys.expected(for: script.lesson) {
                Text(tr("Press"))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                BigKeyCapGroup(combo: combo, pressed: model.pressedKey, isGlowing: true, height: 44)
                    .modifier(Wiggle(amount: CGFloat(model.nudges)))
                    .animation(motion(.linear(duration: 0.35)), value: model.nudges)
                Text(action)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            } else if script.lesson == .tone {
                Button(script.pickedTone == nil ? tr("Rewrite") : tr("Try another tone")) {
                    withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.8))) { model.openTones() }
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
            }
            Spacer()
            if let next = script.lesson.next, !script.isLessonDone {
                Button(tr("Skip lesson")) {
                    withAnimation(motion(.spring(response: 0.45, dampingFraction: 0.82))) { model.start(next) }
                }
                .buttonStyle(OnboardingQuietButtonStyle())
            }
        }
        .frame(height: 50)
        .opacity(script.tonesOpen ? 0 : 1)
        .animation(motion(.spring(response: 0.4, dampingFraction: 0.8)), value: script.isLessonDone)
    }

    private var action: String {
        switch script.lesson {
        case .word: return tr("to take one word")
        case .line: return tr("to take the rest")
        case .undo: return tr("to take it back")
        case .typo: return tr("to take the fix")
        case .tone: return script.pickedTone == nil ? tr("to rewrite") : tr("to try another tone")
        }
    }
}

/// The practice text: what is written, the caret, grey ghost text, a misspelt word with its fix waiting as a
/// ghost chip, the span the undo key would take back, and the selected sentence of the tone lesson.
private struct PracticeText: View {
    var script: PlaygroundScript
    /// The rewritten sentence can be clicked to try another tone (hover shows it).
    var canReselect = false

    @Environment(\.onboardingSnapshot) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Group {
            if snapshot || reduceMotion {
                text(caretVisible: true)
            } else {
                TimelineView(.periodic(from: .now, by: 0.53)) { context in
                    let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.53)
                    text(caretVisible: tick % 2 == 0)
                }
            }
        }
        .onHover { inside in
            hovering = inside && canReselect
            (hovering ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .onChange(of: canReselect) { _, can in if !can { hovering = false } }
    }

    private func text(caretVisible: Bool) -> some View {
        Text(attributed(caretVisible: caretVisible))
            .font(.system(size: 19))
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // the fixed typo swaps in with a short crossfade
            .contentTransition(.opacity)
            .animation(reduceMotion || snapshot ? nil : .easeInOut(duration: 0.25), value: script.typo == nil)
            .accessibilityLabel(script.committed + script.ghost)
    }

    private func attributed(caretVisible: Bool) -> AttributedString {
        var result: AttributedString
        if let pending = script.pendingUndo {
            // what the undo key would take back: faintly underlined in orange
            // the leading space stays plain, so the mark starts at the first word
            let marked = pending.drop { $0 == " " }
            result = AttributedString(String(script.committed.dropLast(marked.count)))
            var taken = AttributedString(String(marked))
            taken.underlineStyle = Text.LineStyle(pattern: .solid, color: OnboardingPalette.orange.opacity(0.6))
            result += taken
        } else {
            result = AttributedString(script.committed)
        }
        if script.isSelected {
            result.backgroundColor = OnboardingPalette.selection
        } else if hovering && canReselect {
            result.backgroundColor = OnboardingPalette.selection.opacity(0.5)
        }
        if let typo = script.typo {
            var word = AttributedString(typo.wrong)
            word.underlineStyle = Text.LineStyle(pattern: .dot, color: OnboardingPalette.orange)
            result += word
        }
        if !script.isSelected {
            var caret = AttributedString("\u{200A}|\u{200A}")
            caret.foregroundColor = caretVisible ? OnboardingPalette.orange : .clear
            caret.font = .system(size: 20, weight: .light)
            result += caret
        }
        if let typo = script.typo {
            // the fix waits after the caret, like the real overlay's correction chip
            var fix = AttributedString("\u{2192} \(typo.right)")
            fix.foregroundColor = OnboardingPalette.ghost
            result += fix
        }
        var ghost = AttributedString(script.ghost)
        ghost.foregroundColor = OnboardingPalette.ghost
        result += ghost
        result += AttributedString(script.trailing)
        return result
    }
}

/// The five lessons as chips: done ones get a check, the current one is outlined orange. Click to jump.
private struct LessonChips: View {
    var current: PlaygroundLesson
    var completed: Set<PlaygroundLesson>
    var select: (PlaygroundLesson) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: PlaygroundLesson?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(PlaygroundLesson.allCases) { lesson in
                Button { select(lesson) } label: { chip(lesson) }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = lesson } else if hovered == lesson { hovered = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private func chip(_ lesson: PlaygroundLesson) -> some View {
        let isCurrent = lesson == current
        let isDone = completed.contains(lesson)
        return HStack(spacing: 6) {
            ZStack {
                Circle().fill(isDone ? OnboardingPalette.orange : Color.primary.opacity(isCurrent ? 0.12 : 0.07))
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                } else {
                    Text("\(lesson.rawValue + 1)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                }
            }
            .frame(width: 18, height: 18)
            Text(lesson.title)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                .foregroundStyle(isCurrent ? .primary : .secondary)
        }
        .padding(.leading, 5)
        .padding(.trailing, 11)
        .frame(height: 28)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isCurrent ? OnboardingPalette.sheet : (hovered == lesson ? Theme.control : .clear))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(isCurrent ? OnboardingPalette.orange.opacity(0.75) : .clear, lineWidth: 1.5)
                }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: isCurrent)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: isDone)
    }
}

/// A small copy of the rewrite panel's tones: click one, or press its number.
private struct ToneMenu: View {
    var pick: (RewriteTone) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(RewriteTone.allCases) { tone in
                Button { pick(tone) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tone.symbolName)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                            .frame(height: 18)
                        Text(tone.title)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Text("\(tone.shortcutNumber)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Theme.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .frame(width: 80, height: 74)
                    .background(Theme.control.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingPalette.bubble)
                .shadow(color: OnboardingPalette.shadow, radius: 18, x: 0, y: 8)
        }
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(OnboardingPalette.sheetStroke) }
    }
}
