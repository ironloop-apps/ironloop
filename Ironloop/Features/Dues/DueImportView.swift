import SwiftData
import SwiftUI

struct DueImport: Identifiable {
    let id = UUID()
    let drafts: [DueDraft]
}

/// What a link wants to put in Dues. Nothing is added until you say so.
struct DueImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var items: [DueItem]
    let drafts: [DueDraft]
    @State private var saving = false

    private var fresh: [DueDraft] { DueDraft.new(drafts, existing: items.map(\.name)) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(drafts) { draft in
                        let known = !fresh.contains(draft)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(draft.name).font(.body.weight(.semibold))
                            Text(known ? "Already in Dues" : line(draft)).font(.footnote).foregroundStyle(.secondary)
                        }
                        .opacity(known ? 0.5 : 1)
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("Each one goes into your calendar with reminders. You can change or delete them in Dues.")
                }
            }
            .navigationTitle("Add renewals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(fresh.isEmpty ? "Add" : "Add \(fresh.count)") { add() }
                        .fontWeight(.semibold)
                        .disabled(fresh.isEmpty)
                        .keyboardShortcut(.save)
                        .accessibilityIdentifier("dues.import.add")
                }
            }
        }
        .tint(Module.dues.tint)
    }

    private func line(_ d: DueDraft) -> String {
        var parts = [d.repeats.title]
        if let a = d.amount { parts.append("₹\(Int(safe: a).formatted())") }
        if let day = d.day() { parts.append("next \(day.formatted(date: .abbreviated, time: .omitted))") }
        if d.autoPays == true { parts.append("paid automatically") }
        return parts.joined(separator: " · ")
    }

    private func add() {
        guard !saving else { return }
        saving = true
        for d in fresh {
            guard let day = d.day() else { continue }
            let item = DueItem(kind: .renewal, name: d.name.trimmingCharacters(in: .whitespaces))
            item.dueDate = day
            item.repeatRule = d.repeats
            item.amount = d.amount
            item.autoPays = d.autoPays ?? false
            item.notes = d.notes ?? ""
            context.insert(item)
        }
        try? context.save()
        Task { await DueCalendar.sync(context: context) }
        dismiss()
    }
}
