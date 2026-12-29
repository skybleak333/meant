import SwiftUI

/// A group of rows with thin lines between them.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider().padding(.leading, 16) }
                    row.padding(.horizontal, 16).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.06)) }
    }
}

/// A name, a line of explanation if it is needed, and a control.
struct Row<Control: View>: View {
    let title: Text
    var detail: Text?
    let control: Control

    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        self.init(Text(title), detail.map { Text($0) }, control: control)
    }

    init(_ title: Text, _ detail: Text? = nil, @ViewBuilder control: () -> Control) {
        (self.title, self.detail, self.control) = (title, detail, control())
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                title.font(.system(size: 13.5))
                detail?.font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            control.labelsHidden()
        }
        .frame(minHeight: 26)
    }
}

/// A word that can be taken away.
struct Chip: View {
    let title: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text(verbatim: title).font(.system(size: 13))
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(title)")
        }
        .padding(.leading, 11)
        .padding(.trailing, 9)
        .frame(height: 26)
        .background(.primary.opacity(0.08), in: .capsule)
    }
}

/// Puts views in lines, like words.
struct Flow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func places(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
