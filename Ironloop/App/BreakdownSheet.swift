import SwiftUI

/// Shows a `Breakdown`: the total on top, then each part with a bar for its share.
struct BreakdownSheet: View {
    let breakdown: Breakdown
    let tint: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(breakdown.total)
                        .font(.largeTitle.bold().monospacedDigit())
                        .accessibilityIdentifier("breakdown.total")
                }
                ForEach(breakdown.sections, id: \.self) { section in
                    Section {
                        if section.rows.isEmpty, !section.detail.isEmpty {
                            Text(section.detail).font(.footnote).foregroundStyle(Color.secondary)
                        }
                        // By position: two rows can read the same.
                        ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                            BreakdownRow(row: row, largest: breakdown.largest, tint: tint)
                        }
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            Text(section.shown).monospacedDigit()
                        }
                    } footer: {
                        if !section.rows.isEmpty, !section.detail.isEmpty { Text(section.detail) }
                    }
                }
                if !breakdown.notes.isEmpty {
                    Section {
                        ForEach(breakdown.notes, id: \.self) { note in
                            Label(note, systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            .navigationTitle(breakdown.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("breakdown.done")
                }
            }
            .accessibilityIdentifier("breakdown.sheet")
        }
        .tint(tint)
        .presentationDetents([.medium, .large])
        // Solid, so buttons on the screen behind don't show through the numbers.
        .presentationBackground(Color(.systemGroupedBackground))
        .onAppear { ModalState.shared.openCount += 1 }
        .onDisappear { ModalState.shared.openCount = max(0, ModalState.shared.openCount - 1) }
    }
}

private struct BreakdownRow: View {
    let row: Breakdown.Row
    let largest: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .foregroundStyle(row.isAdjustment ? Color.secondary : Color.primary)
                        .italic(row.isAdjustment)
                    if !row.detail.isEmpty {
                        Text(row.detail).font(.caption).foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                Text(row.shown)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.secondary)
            }
            if !row.isAdjustment, let v = row.value, largest > 0 {
                GeometryReader { g in
                    Capsule().fill(tint.opacity(0.7))
                        .frame(width: max(4, g.size.width * min(1, abs(v) / largest)))
                }
                .frame(height: 5)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Makes a stat tappable to open its breakdown, with a small chevron hint.
struct BreakdownButton<Label: View>: View {
    let make: () -> Breakdown?
    let tint: Color
    var id: String
    @ViewBuilder var label: Label
    @State private var shown: Breakdown?

    var body: some View {
        Button {
            shown = make()
        } label: {
            label.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityHint("Shows where this number comes from")
        .sheet(item: $shown) { BreakdownSheet(breakdown: $0, tint: tint) }
    }
}
