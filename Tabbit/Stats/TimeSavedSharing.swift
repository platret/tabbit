import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

/// "Share…", "Save Image…" and "Copy Image" for the month card. The picture is drawn only when one is clicked.
struct TimeSavedShareButtons: View {
    var model: TimeSavedCardModel

    @State private var anchor = TimeSavedShareAnchor()
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let view = anchor.view { TimeSavedSharing.share(model, from: view) }
            } label: {
                Label(tr("Share…"), systemImage: "square.and.arrow.up")
            }
            .background(TimeSavedShareAnchorView(anchor: anchor))
            Button(tr("Save Image…")) {
                TimeSavedSharing.save(model, in: anchor.view?.window)
            }
            Button(copied ? tr("Copied") : tr("Copy Image")) {
                guard TimeSavedSharing.copy(model) else { return }
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
        }
        .buttonStyle(.soft)
    }
}

/// Where the month image goes: the share picker, a file the user picks, or the clipboard.
@MainActor
enum TimeSavedSharing {
    /// The picture handed to the share picker is written here first (the picker shares files best).
    static var temporaryFileURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(Brand.name) month.png")
    }

    private static let logger = Logger(subsystem: "app.tabbit.Tabbit", category: "Stats")

    static func share(_ model: TimeSavedCardModel, from view: NSView) {
        guard let data = TimeSavedShareImage.pngData(model) else { return }
        do {
            try data.write(to: temporaryFileURL, options: .atomic)
        } catch {
            logger.error("Writing the month image failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let picker = NSSharingServicePicker(items: [temporaryFileURL])
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    static func save(_ model: TimeSavedCardModel, in window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = model.imageFileName
        panel.canCreateDirectories = true
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url,
                  let data = TimeSavedShareImage.pngData(model) else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                logger.error("Saving the month image failed: \(error.localizedDescription, privacy: .public)")
                NSAlert(error: error).runModal()
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: write)
        } else {
            panel.begin(completionHandler: write)
        }
    }

    /// Puts the picture on the clipboard. False when it could not be drawn.
    @discardableResult
    static func copy(_ model: TimeSavedCardModel, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let image = TimeSavedShareImage.render(model) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([image])
    }
}

/// Holds the share button's view so the share picker can point at it.
final class TimeSavedShareAnchor {
    weak var view: NSView?
}

private struct TimeSavedShareAnchorView: NSViewRepresentable {
    var anchor: TimeSavedShareAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
    }
}
