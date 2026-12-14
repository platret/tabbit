import AppKit
import SwiftUI

// Look shared by the statistics views: rounded cards with a faint fill, grey secondary text,
// and a five-step greyscale for intensity. Prefixed with "Stats" so it cannot clash with UI/Components.

extension View {
    func statsCard(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
    }
}

enum StatsPalette {
    /// Fill for heatmap level 0...4, from empty to busiest.
    static func level(_ level: Int) -> Color {
        let opacities = [0.08, 0.28, 0.48, 0.7, 0.92]
        return Color.primary.opacity(opacities[min(max(level, 0), opacities.count - 1)])
    }

    static let bar = Color.primary.opacity(0.8)
    static let emptyBar = Color.primary.opacity(0.15)
}

/// "Title ........ trailing note" row used at the top of the larger cards.
struct StatsCardHeader: View {
    var title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            if let note {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// Icon of an app known only by its display name: a running app with that name, or an
/// installed bundle called "<name>.app" in the usual folders. Lookups are cached.
@MainActor
enum StatsAppIcon {
    private static var cache: [String: NSImage?] = [:]

    static func image(forAppNamed name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        let image = lookUp(name)
        cache[name] = image
        return image
    }

    private static func lookUp(_ name: String) -> NSImage? {
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }),
           let icon = running.icon {
            return icon
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = [
            "/Applications", "/Applications/Utilities", "/System/Applications",
            "/System/Applications/Utilities", "\(home)/Applications",
        ]
        for folder in folders {
            let path = "\(folder)/\(name).app"
            if FileManager.default.fileExists(atPath: path) {
                return NSWorkspace.shared.icon(forFile: path)
            }
        }
        return nil
    }
}
