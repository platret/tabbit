import SwiftUI

/// A small key hint, like the Tab chip next to suggestions.
struct RewriteKeycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 15)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.45), lineWidth: 0.75)
            )
    }
}

/// A chip with an optional icon, a title and its number key, if it has one: a preset, Translate or a language.
struct RewriteChip: View {
    let title: String
    var symbolName: String?
    let number: Int?
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                        .frame(width: 14)
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if let number {
                    RewriteKeycap(label: "\(number)")
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, number == nil ? 8 : 5)
            .padding(.vertical, 5)
            .frame(minHeight: 25)
            .background(background)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(number.map { tr("Number key \($0)") } ?? "")
    }

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return shape
            .fill(isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(isHovered ? 0.1 : 0.055))
            .overlay(shape.strokeBorder(isActive ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: 0.75))
    }
}

/// Grey placeholder lines with a moving sheen, shown until the first words arrive.
struct RewriteShimmer: View {
    @State private var sweep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            line(widthFraction: 1)
            line(widthFraction: 0.92)
            line(widthFraction: 0.58)
        }
        .mask(alignment: .leading) {
            GeometryReader { proxy in
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.45), location: 0),
                        .init(color: .black, location: 0.5),
                        .init(color: .black.opacity(0.45), location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: proxy.size.width * 2)
                .offset(x: sweep ? 0 : -proxy.size.width)
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { sweep = true }
        }
        .accessibilityLabel(tr("Writing"))
    }

    private func line(widthFraction: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.primary.opacity(0.12))
                .frame(width: proxy.size.width * widthFraction)
        }
        .frame(height: 9)
    }
}

/// Lays chips out left to right and wraps onto new rows. A chip wider than a row is cut to it.
struct RewriteFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, maxWidth: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = size(of: subviews[index], maxWidth: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func size(of subview: Subviews.Element, maxWidth: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        return ideal.width <= maxWidth ? ideal : subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = size(of: subviews[index], maxWidth: maxWidth)
            let widthWithItem = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if widthWithItem > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// The mascot, drawn from the asset catalog.
struct RewriteMascot: View {
    var size: CGFloat

    var body: some View {
        ClappingMascot(size: size)
            .accessibilityHidden(true)
    }
}
