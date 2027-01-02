import AppKit
import SwiftUI

/// Colours of the onboarding: the logo's carrot orange on calm neutral grounds.
enum OnboardingPalette {
    static let orange = BunnyStyle.brandOrange
    /// A deeper orange for filled buttons, so white labels stay readable.
    static let orangeDeep = Color(red: 0xE0 / 255, green: 0x4E / 255, blue: 0x0B / 255)
    /// Orange for small text (links, labels): deeper on light grounds, lighter on dark, so it stays readable.
    static let orangeText = Color(light: NSColor(srgbRed: 0xC4 / 255, green: 0x45 / 255, blue: 0x08 / 255, alpha: 1),
                                  dark: NSColor(srgbRed: 1, green: 0x8C / 255, blue: 0x4E / 255, alpha: 1))
    /// Text selection in the practice field.
    static let selection = Color(light: NSColor(srgbRed: 0.95, green: 0.39, blue: 0.10, alpha: 0.20),
                                 dark: NSColor(srgbRed: 0.95, green: 0.39, blue: 0.10, alpha: 0.34))
    /// The grey of ghost text: lighter than secondary text, like the real overlay.
    static let ghost = Color(light: NSColor(white: 0, alpha: 0.30), dark: NSColor(white: 1, alpha: 0.32))
    static let sheet = Color(light: .white, dark: NSColor(white: 0.155, alpha: 1))
    static let sheetStroke = Color(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.08))
    static let bubble = Color(light: .white, dark: NSColor(white: 0.19, alpha: 1))
    static let keyFace = Color(light: .white, dark: NSColor(white: 0.24, alpha: 1))
    static let keySide = Color(light: NSColor(white: 0.80, alpha: 1), dark: NSColor(white: 0.08, alpha: 1))
    static let shadow = Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 0, alpha: 0.45))
}

/// Tells onboarding views they are being drawn for a still review render (no typing, no blinking).
private struct OnboardingSnapshotKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var onboardingSnapshot: Bool {
        get { self[OnboardingSnapshotKey.self] }
        set { self[OnboardingSnapshotKey.self] = newValue }
    }
}

/// The filled orange button that moves the onboarding forward. It brightens and lifts a hair under the
/// pointer, and presses in on click.
struct OnboardingPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButton(configuration: configuration)
    }

    private struct PrimaryButton: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let pressed = configuration.isPressed
            let lit = hovering && isEnabled && !pressed
            // Disabled, it turns into a soft neutral capsule (a faded orange reads as muddy brown in dark mode).
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isEnabled ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tertiary))
                .padding(.horizontal, 18)
                .frame(minHeight: 34)
                .background {
                    Capsule(style: .continuous)
                        .fill(isEnabled ? OnboardingPalette.orangeDeep : Color.primary.opacity(0.07))
                        .overlay {
                            // a soft sheen on hover, a shade on press
                            Capsule(style: .continuous)
                                .fill(pressed ? Color.black.opacity(0.14) : Color.white.opacity(lit ? 0.12 : 0))
                        }
                        .shadow(color: OnboardingPalette.orangeDeep.opacity(isEnabled ? (lit ? 0.38 : 0.18) : 0),
                                radius: lit ? 10 : 4, x: 0, y: lit ? 4 : 2)
                }
                .scaleEffect(pressed ? 0.96 : (lit && !reduceMotion ? 1.03 : 1))
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: pressed)
                .animation(reduceMotion ? nil : OnboardingMotion.hover, value: lit)
                .animation(.easeOut(duration: 0.15), value: isEnabled)
                .contentShape(Capsule(style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

/// What a button looks like when its whole container is the button (the permission tiles): filled orange for
/// the one next action, a soft neutral capsule otherwise.
struct OnboardingActionLabel: View {
    var title: String
    var prominent: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 34)
            .background(prominent ? OnboardingPalette.orangeDeep : Color.primary.opacity(0.07),
                        in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous).strokeBorder(Color.primary.opacity(prominent ? 0 : 0.1), lineWidth: 1)
            }
    }
}

/// A quiet text button (Back, Skip): a soft capsule appears under the pointer and darkens on click.
struct OnboardingQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButton(configuration: configuration)
    }

    private struct QuietButton: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background(configuration.isPressed ? Theme.controlPressed : (hovering ? Theme.control : .clear),
                            in: Capsule(style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .contentShape(Capsule(style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

/// Which edge of the bubble the tail sits on, pointing at the bunny.
enum BubbleTail: Equatable {
    case leading, trailing, top
}

/// The bunny's speech bubble: a big first line, then a sentence that types itself out.
struct SpeechBubble: View {
    var line: BubbleLine
    var tail: BubbleTail = .leading
    /// Where along its edge the tail sits, from the top (leading, trailing) or the left (top).
    var tailOffset: CGFloat = 30
    var titleSize: CGFloat = 26

    var body: some View {
        // No full-width frame: the bubble hugs its words (up to the width it is offered).
        VStack(alignment: .leading, spacing: 6) {
            if let title = line.title {
                TypewriterText(text: title, delay: 0)
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    // A long name ("Nice to meet you, Bartholomew!") shrinks a little rather than run to 3 lines.
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            Group {
                if let demo = line.demo {
                    GhostDemoText(demo: demo, delay: titleDelay)
                } else {
                    TypewriterText(text: line.text, delay: titleDelay)
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(.primary.opacity(0.82))
            .lineSpacing(2.5)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background {
            // Strokes first, fills on top: only the outer half of the hairline shows, so the body and the
            // tail read as one shape.
            ZStack {
                BubbleShape(part: .body, tail: tail, tailOffset: tailOffset).stroke(OnboardingPalette.sheetStroke, lineWidth: 2)
                BubbleShape(part: .tail, tail: tail, tailOffset: tailOffset).stroke(OnboardingPalette.sheetStroke, lineWidth: 2)
                BubbleShape(part: .body, tail: tail, tailOffset: tailOffset).fill(OnboardingPalette.bubble)
                BubbleShape(part: .tail, tail: tail, tailOffset: tailOffset).fill(OnboardingPalette.bubble)
            }
            .compositingGroup()
            .shadow(color: OnboardingPalette.shadow, radius: 14, x: 0, y: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([line.title, line.text].compactMap { $0 }.joined(separator: " "))
    }

    private var titleDelay: Double { line.title == nil ? 0 : Double(line.title?.count ?? 0) / 48 }

    /// How wide a title is drawn on one line at `size` (the bubble's bold rounded face), so a step can make room
    /// when it is going to wrap.
    static func titleWidth(_ title: String, size: CGFloat) -> CGFloat {
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }
}

/// The welcome bubble showing what Tabbit does instead of saying it: a sentence types itself, its ending
/// waits as grey ghost text, then gets accepted (the bunnies clap) and a question follows. The whole text is
/// laid out from the start, so the bubble never resizes. Reduce Motion shows the finished sentence; still
/// renders show the moment the ghost text waits.
struct GhostDemoText: View {
    var demo: BubbleLine.Demo
    var delay: Double = 0
    var charactersPerSecond: Double = 52

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot

    private enum Phase: Int { case typing, waiting, accepted }
    @State private var typed = 0
    @State private var phase = Phase.typing
    @State private var askedCount = 0

    var body: some View {
        let typedChars = Array(demo.typed), asked = Array(demo.then)
        let (shownTyped, shownPhase, shownAsked): (Int, Phase, Int) =
            reduceMotion ? (typedChars.count, .accepted, asked.count)
                : snapshot ? (typedChars.count, .waiting, 0)
                : (typed, phase, askedCount)
        let ghost = Text(demo.ghost).foregroundColor(shownPhase == .accepted ? nil
                                                     : shownPhase == .waiting ? OnboardingPalette.ghost : .clear)
        (Text(String(typedChars.prefix(shownTyped)))
            + Text(String(typedChars.dropFirst(shownTyped))).foregroundColor(.clear)
            + ghost
            + Text(String(asked.prefix(shownAsked)))
            + Text(String(asked.dropFirst(shownAsked))).foregroundColor(.clear))
            .task(id: demo) {
                guard !(reduceMotion || snapshot) else { return }
                typed = 0
                askedCount = 0
                phase = .typing
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                await typeOut(typedChars.count) { typed = $0 }
                guard !Task.isCancelled else { return }
                phase = .waiting
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard !Task.isCancelled else { return }
                phase = .accepted
                MascotClap.shared.clap()
                try? await Task.sleep(nanoseconds: 350_000_000)
                await typeOut(asked.count) { askedCount = $0 }
            }
    }

    private func typeOut(_ count: Int, _ set: (Int) -> Void) async {
        let start = Date()
        var shown = 0
        while shown < count, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 16_000_000)
            shown = min(Int(Date().timeIntervalSince(start) * charactersPerSecond), count)
            set(shown)
        }
        set(count)
    }
}

/// The two parts of a speech bubble: a rounded rectangle and a small rounded tail on one edge.
struct BubbleShape: Shape {
    enum Part { case body, tail }

    var part: Part
    var tail: BubbleTail
    var tailOffset: CGFloat

    var animatableData: CGFloat {
        get { tailOffset }
        set { tailOffset = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 18
        if part == .body { return Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
        var tailPath = Path()
        switch tail {
        case .leading, .trailing:
            let y = min(max(rect.minY + tailOffset, rect.minY + radius + 4), rect.maxY - radius - 4)
            let edge = tail == .leading ? rect.minX : rect.maxX
            let out: CGFloat = tail == .leading ? -11 : 11
            tailPath.move(to: CGPoint(x: edge - out * 0.3, y: y - 10))
            tailPath.addQuadCurve(to: CGPoint(x: edge + out, y: y + 2), control: CGPoint(x: edge + out * 0.25, y: y - 3))
            tailPath.addQuadCurve(to: CGPoint(x: edge - out * 0.3, y: y + 10), control: CGPoint(x: edge + out * 0.25, y: y + 7))
        case .top:
            let x = min(max(rect.minX + tailOffset, rect.minX + radius + 4), rect.maxX - radius - 4)
            tailPath.move(to: CGPoint(x: x - 10, y: rect.minY + 3))
            tailPath.addQuadCurve(to: CGPoint(x: x - 2, y: rect.minY - 11), control: CGPoint(x: x - 3, y: rect.minY - 2))
            tailPath.addQuadCurve(to: CGPoint(x: x + 10, y: rect.minY + 3), control: CGPoint(x: x + 5, y: rect.minY - 1))
        }
        tailPath.closeSubpath()
        return tailPath
    }
}

/// Text that types itself out, a few characters per frame. The full text is laid out from the start (the
/// rest is clear), so the bubble never changes size while typing. Reduce Motion shows it at once.
struct TypewriterText: View {
    var text: String
    /// Seconds before typing starts (so a sentence waits for its title).
    var delay: Double = 0
    var charactersPerSecond: Double = 52

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    @State private var shown = 0

    var body: some View {
        let characters = Array(text)
        let count = reduceMotion || snapshot ? characters.count : min(shown, characters.count)
        (Text(String(characters.prefix(count))) + Text(String(characters.dropFirst(count))).foregroundColor(.clear))
            .task(id: text) {
                guard !(reduceMotion || snapshot) else { return }
                shown = 0
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                let start = Date()
                while shown < characters.count, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 16_000_000)
                    shown = Int(Date().timeIntervalSince(start) * charactersPerSecond)
                }
                shown = characters.count
            }
    }
}

/// A big physical keycap: a face over a darker side that presses down, and a soft orange glow when it is
/// the key to press.
struct BigKeyCap: View {
    var label: String
    var isPressed = false
    var isGlowing = false
    var height: CGFloat = 40
    /// Narrowest cap; nil is a square-ish cap (a little wider than tall).
    var minWidth: CGFloat?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingSnapshot) private var snapshot
    @State private var pulse = false

    private var depth: CGFloat { height * 0.1 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height * 0.22, style: .continuous)
        Text(label)
            .font(.system(size: height * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, height * 0.34)
            .frame(minWidth: minWidth ?? height * 1.05, minHeight: height - depth)
            .background { shape.fill(OnboardingPalette.keyFace) }
            .overlay { shape.strokeBorder(isGlowing ? OnboardingPalette.orange : OnboardingPalette.sheetStroke,
                                          lineWidth: isGlowing ? 1.5 : 1) }
            .offset(y: isPressed ? depth : 0)
            .background(alignment: .bottom) {
                shape.fill(isGlowing ? OnboardingPalette.orange.opacity(0.55) : OnboardingPalette.keySide)
                    .frame(height: height - depth)
                    .offset(y: depth)
            }
            .padding(.bottom, depth)
            .background {
                if isGlowing {
                    shape.stroke(OnboardingPalette.orange.opacity(pulse ? 0 : 0.45), lineWidth: 3)
                        .scaleEffect(pulse ? 1.28 : 1.02)
                        .padding(.bottom, depth)
                }
            }
            .animation(.spring(response: 0.18, dampingFraction: 0.55), value: isPressed)
            .onAppear { startPulse() }
            .onChange(of: isGlowing) { _, _ in startPulse() }
            .accessibilityLabel(label)
    }

    private func startPulse() {
        pulse = false
        guard isGlowing, !reduceMotion, !snapshot else { return }
        withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { pulse = true }
    }
}

/// A row of big caps for a key combination.
struct BigKeyCapGroup: View {
    var combo: KeyCombo
    var pressed: KeyCombo?
    var isGlowing = false
    var height: CGFloat = 40
    var minCapWidth: CGFloat?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(KeyComboFormatter.capLabels(for: combo).enumerated()), id: \.offset) { _, label in
                BigKeyCap(label: label, isPressed: pressed?.keyCode == combo.keyCode, isGlowing: isGlowing, height: height,
                          minWidth: minCapWidth)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(KeyComboFormatter.capLabels(for: combo).joined(separator: " "))
    }
}

/// A sideways shake, for "not that key".
struct Wiggle: GeometryEffect {
    var amount: CGFloat

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 5 * sin(amount * .pi * 4), y: 0))
    }
}

// MARK: - Ground

/// The window's own material (vibrancy) behind the onboarding. Not drawn in still renders, where
/// AppKit views do not draw.
private struct OnboardingMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The ground of the onboarding: the window material under a calm neutral wash, and one soft carrot light
/// that sits behind the bunny and travels with it from step to step, with a contact shadow under its feet.
struct OnboardingBackdrop: View {
    /// Centre of the light (the bunny's centre), in stage points.
    var light: CGPoint
    /// Radius of the light; it shrinks with the bunny.
    var radius: CGFloat
    /// Where the bunny's feet are and how wide its shadow is.
    var floor: CGPoint
    var floorWidth: CGFloat

    @Environment(\.onboardingSnapshot) private var snapshot
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            if snapshot {
                Theme.canvas
            } else {
                OnboardingMaterial()
                Theme.canvas.opacity(0.82)
            }
            Circle()
                .fill(RadialGradient(colors: [OnboardingPalette.orange.opacity(scheme == .dark ? 0.24 : 0.16),
                                              OnboardingPalette.orange.opacity(scheme == .dark ? 0.08 : 0.05),
                                              OnboardingPalette.orange.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: radius))
                .frame(width: radius * 2, height: radius * 2)
                .position(light)
            Ellipse()
                .fill(Color.black.opacity(scheme == .dark ? 0.40 : 0.11))
                .frame(width: floorWidth, height: max(floorWidth * 0.13, 5))
                .blur(radius: floorWidth * 0.06)
                .position(floor)
        }
        .frame(width: OnboardingStage.size.width, height: OnboardingStage.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A small copy of a System Settings switch, with no action of its own: it is part of its tile's button. On a
/// permission tile it flips on by itself, with a spring, once the permission is really granted (clicking opens
/// System Settings rather than lying); on a "Make it yours" tile the click flips it.
struct LiveSwitch: View {
    var isOn: Bool

    var body: some View {
        Capsule(style: .continuous)
            .fill(isOn ? Theme.positive : Color.primary.opacity(0.22))
            .overlay {
                Capsule(style: .continuous).strokeBorder(Color.primary.opacity(isOn ? 0 : 0.12), lineWidth: 0.5)
            }
            .frame(width: 40, height: 23)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 1)
                    .padding(2.5)
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.62), value: isOn)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isOn ? tr("On") : tr("Off"))
    }
}

/// A slim orange download bar with the percentage rolling beside it.
struct OnboardingProgressBar: View {
    var value: Double

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous).fill(Color.primary.opacity(0.09))
                    Capsule(style: .continuous)
                        .fill(OnboardingPalette.orange)
                        .frame(width: max(proxy.size.width * min(max(value, 0), 1), 6))
                }
            }
            .frame(width: 116, height: 6)
            .animation(.smooth(duration: 0.3), value: value)
            Text(tr("\(Int((min(max(value, 0), 1) * 100).rounded()))%"))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Downloading, \(Int(value * 100)) percent"))
    }
}

/// An inline text button in the accent colour (drawn by SwiftUI, so it also shows in still renders).
struct OnboardingLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(OnboardingPalette.orangeText)
            .underline(configuration.isPressed)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}
