import SwiftUI

/// Waiting items shared from the iOS share sheet, shown at the top of Recipes and Dues.
struct InboxRows: View {
    let items: [InboxItem]
    let tint: Color
    let onTap: (InboxItem) -> Void
    let onRemove: (InboxItem) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach(items) { item in
                InboxRow(item: item, tint: tint, onTap: { onTap(item) }, onRemove: { onRemove(item) })
            }
        }
    }
}

private struct InboxRow: View {
    let item: InboxItem
    let tint: Color
    let onTap: () -> Void
    let onRemove: () -> Void
    @State private var confirming = false

    private var title: String { InboxLogic.rowTitle(for: item) }
    private var subtitle: String { InboxLogic.rowSubtitle(for: item) }

    private var symbol: String {
        if item.isLink { return "link" }
        if item.isPDF { return "doc.text.fill" }
        return item.kind == .recipe ? "fork.knife" : "creditcard.fill"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 14) {
                    IconBadge(symbol: symbol, tint: tint, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding([.leading, .vertical], 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title). \(subtitle)")
            .accessibilityIdentifier("inbox.row.\(item.id)")
            // These pages scroll freely, where a row can't be swiped: the way out is in sight instead.
            Button { confirming = true } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 48)
                    .frame(minHeight: 48, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title)")
            .accessibilityIdentifier("inbox.remove.\(item.id)")
            .confirmationDialog("Remove \(title)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Remove", role: .destructive, action: onRemove)
            } message: {
                Text("What you shared hasn't been saved yet.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            Button("Remove", systemImage: "trash", role: .destructive) { confirming = true }
        }
    }
}
