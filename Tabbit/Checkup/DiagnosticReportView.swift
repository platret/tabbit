import AppKit
import SwiftUI

/// The "Not working here?" window: the exact report Tabbit made about an app, to read, copy or send as a GitHub
/// issue. Nothing is sent anywhere unless the user clicks "Report on GitHub", which opens their browser.
struct DiagnosticReportView: View {
    static let size = CGSize(width: 540, height: 690)
    /// The button that closes the window (Esc too). Nothing is pending, so it is not "Cancel".
    static var closeTitle: String { tr("Done") }

    var snapshot: DiagnosticSnapshot
    var onClose: () -> Void = {}

    @State private var copied = false

    private var report: String { DiagnosticReport.text(for: snapshot) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Not working here?"))
                    .font(.system(size: 22, weight: .bold))
                Text(tr("Here's what \(Brand.name) sees in \(snapshot.appName). No text from your fields, only checks and settings."))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                Text(report)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Theme.cardStroke)
            }
            .accessibilityLabel(tr("Report"))

            Text(tr("\"Report on GitHub\" opens a new issue in your browser with this report filled in. You can read and edit it before sending."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button(Self.closeTitle, action: onClose)
                    .buttonStyle(.soft)
                    .keyboardShortcut(.cancelAction)
                Button(copied ? tr("Copied") : tr("Copy")) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(report, forType: .string)
                    copied = true
                }
                .buttonStyle(.soft)
                Button(tr("Report on GitHub")) {
                    NSWorkspace.shared.open(DiagnosticReport.issueURL(for: snapshot))
                }
                .buttonStyle(.softProminent)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .padding(.bottom, 24)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.canvas)
        .ignoresSafeArea()
    }
}

#Preview("Not working here?") {
    DiagnosticReportView(snapshot: DiagnosticSnapshot(
        tabbitVersion: "0.3.0", tabbitBuild: "30", macOSVersion: "Version 26.1 (Build 25B78)",
        macModel: "Mac14,2", architecture: "arm64", appName: "Slack", bundleID: "com.tinyspeck.slackmacgap",
        appVersion: "4.41.105", family: .electron,
        probe: FocusProbe(elementFound: true, role: "AXTextArea", isEditable: true, hasSelectedRange: true,
                          textReadable: true, textLength: 42, caretSource: .textMarker),
        appBlocked: false, suggestionsOn: true, provider: .llama, modelID: "gemma-3-1b", modelState: "ready",
        accessibilityGranted: true, inputMonitoringGranted: true))
}
