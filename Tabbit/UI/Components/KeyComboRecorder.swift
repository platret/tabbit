import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What a key press means while the recorder is listening.
enum KeyRecordingOutcome: Equatable {
    case cancel
    case restoreDefault
    case record(KeyCombo)
    /// A key that would break normal typing if it accepted suggestions (letters, digits, Space, Return).
    case rejected
}

enum KeyRecordingRules {
    static let relevantModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    static func outcome(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> KeyRecordingOutcome {
        let modifiers = modifiers.intersection(relevantModifiers)
        if modifiers.isEmpty {
            switch Int(keyCode) {
            case kVK_Escape: return .cancel
            case kVK_Delete, kVK_ForwardDelete: return .restoreDefault
            case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter: return .rejected
            default:
                if typingKeyCodes.contains(Int(keyCode)) { return .rejected }
            }
        }
        if modifiers == .shift, typingKeyCodes.contains(Int(keyCode)) {
            return .rejected
        }
        return .record(KeyCombo(keyCode: keyCode, modifiers: modifiers.rawValue))
    }

    /// Letter and digit keys of the ANSI layout (same positions on every layout).
    private static let typingKeyCodes: Set<Int> = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
        kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P,
        kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z, kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
}

/// Shows a key combination as caps; click it, press a key to record. Esc cancels, Delete restores the default.
struct KeyComboRecorder: View {
    @Binding var combo: KeyCombo
    var defaultCombo: KeyCombo
    var accessibilityName: String

    @State private var isRecording = false
    @State private var showsRejection = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: toggleRecording) {
            Group {
                if isRecording {
                    Text(showsRejection ? tr("Pick another key") : tr("Press a key…"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(showsRejection ? Theme.destructive : Color.accentColor)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 24)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.6))
                        }
                } else {
                    KeyCapGroup(labels: KeyComboFormatter.capLabels(for: combo))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tr("Click, then press a key. Esc cancels, Delete restores the default."))
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(KeyComboFormatter.capLabels(for: combo).joined(separator: " "))
        .accessibilityHint(tr("Activate to record a new key"))
        .onDisappear(perform: stopRecording)
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        showsRejection = false
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        showsRejection = false
    }

    private func handle(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        switch KeyRecordingRules.outcome(keyCode: event.keyCode, modifiers: event.modifierFlags) {
        case .cancel:
            stopRecording()
        case .restoreDefault:
            combo = defaultCombo
            stopRecording()
        case .record(let newCombo):
            combo = newCombo
            stopRecording()
        case .rejected:
            showsRejection = true
            NSSound.beep()
        }
    }
}

#Preview("Recorder") {
    @Previewable @State var combo = KeyCombo.tab
    KeyComboRecorder(combo: $combo, defaultCombo: .tab, accessibilityName: "Accept next word")
        .padding()
}
