import SwiftData
import SwiftUI

struct CabinetEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let kind: CabinetKind
    let item: CabinetItem?

    @State private var name = ""
    @State private var category = ""
    @State private var quantity = 1
    @State private var unit = ""
    @State private var warnLow = false
    @State private var lowAt = 1
    @State private var hasExpiry = false
    @State private var expiry = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var location = ""
    @State private var usedFor = ""
    @State private var notes = ""
    @State private var confirmDelete = false

    private var tint: Color { kind.module.tint }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(kind == .medical ? "Name, e.g. Paracetamol 650" : "Name, e.g. AA batteries", text: $name)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("cabinet.name")
                    if kind == .medical {
                        TextField("What it's for, e.g. fever, headache", text: $usedFor)
                    }
                    Picker("Category", selection: $category) {
                        ForEach(kind.categories, id: \.self) { Text($0).tag($0) }
                    }
                }

                Section("Amount") {
                    Stepper("Quantity: \(quantity)", value: $quantity, in: 0...999)
                    TextField(kind == .medical ? "Unit, e.g. tablets, ml" : "Unit, e.g. packs, bottles", text: $unit)
                    Toggle("Warn when running low", isOn: $warnLow)
                    if warnLow {
                        Stepper("Warn at \(lowAt) or fewer", value: $lowAt, in: 0...99)
                    }
                }

                Section {
                    Toggle("Has an expiry date", isOn: $hasExpiry)
                    if hasExpiry {
                        DatePicker("Expires", selection: $expiry, displayedComponents: .date)
                    }
                } footer: {
                    if hasExpiry { Text("You'll be reminded a month before and on the day.") }
                }

                Section("Where & notes") {
                    TextField("Where it's kept, e.g. bathroom drawer", text: $location)
                    TextField("Notes", text: $notes, axis: .vertical)
                }

                if item != nil {
                    Section {
                        Button("Delete", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .tint(tint)
            .navigationTitle(item == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("cabinet.save")
                }
            }
            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item { context.delete(item) }
                    try? context.save()
                    CabinetNotifier.reschedule(context: context)
                    dismiss()
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        category = kind.categories.first ?? "Other"
        guard let item else { return }
        name = item.name
        category = item.category
        quantity = item.quantity
        unit = item.unit
        warnLow = item.lowAt != nil
        lowAt = item.lowAt ?? 1
        hasExpiry = item.expiry != nil
        expiry = item.expiry ?? expiry
        location = item.location
        usedFor = item.usedFor
        notes = item.notes
    }

    private func save() {
        let target = item ?? {
            let i = CabinetItem(kind: kind, name: name)
            context.insert(i)
            return i
        }()
        target.name = name.trimmingCharacters(in: .whitespaces)
        target.category = category
        target.quantity = quantity
        target.unit = unit.trimmingCharacters(in: .whitespaces)
        target.lowAt = warnLow ? lowAt : nil
        target.expiry = hasExpiry ? expiry : nil
        target.location = location.trimmingCharacters(in: .whitespaces)
        target.usedFor = usedFor.trimmingCharacters(in: .whitespaces)
        target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        target.updatedAt = .now
        try? context.save()
        CabinetNotifier.reschedule(context: context)
        dismiss()
    }
}
