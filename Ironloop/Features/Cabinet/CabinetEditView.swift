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
    // On by default, so running low lands on the shopping list without setting anything up.
    @State private var warnLow = true
    @State private var lowAt = 0
    @State private var hasExpiry = false
    @State private var expiry = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    @State private var location = ""
    @State private var usedFor = ""
    @State private var notes = ""
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var scanning = false
    @State private var scanned = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let name: String
        let category: String
        let quantity: Int
        let unit: String
        let warnLow: Bool
        let lowAt: Int?
        let hasExpiry: Bool
        let expiryDay: Date?
        let location: String
        let usedFor: String
        let notes: String
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name,
            category: category,
            quantity: quantity,
            unit: unit,
            warnLow: warnLow,
            lowAt: warnLow ? lowAt : nil,
            hasExpiry: hasExpiry,
            expiryDay: hasExpiry ? Calendar.current.startOfDay(for: expiry) : nil,
            location: location,
            usedFor: usedFor,
            notes: notes
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    @Query private var allItems: [CabinetItem]

    private var tint: Color { kind.module.tint }

    /// Categories you've used in this cabinet first, then the suggestions. Type anything to make a new one.
    private var categoryOptions: [String] {
        var list: [String] = []
        for c in allItems.filter({ $0.kind == kind }).map(\.category) + kind.categories
        where !c.isEmpty && !list.contains(where: { $0.caseInsensitiveCompare(c) == .orderedSame }) {
            list.append(c)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if kind == .medical {
                        ScanPackRow(tint: tint) { scanning = true }
                    } else {
                        ScanPackRow(tint: tint, title: "Scan the product",
                                    subtitle: "Claude reads the name, size and best-before date") { scanning = true }
                    }
                } footer: {
                    if scanned { ScannedNote() }
                }
                Section {
                    TextField(kind == .medical ? "Name, e.g. Paracetamol 650" : "Name, e.g. AA batteries", text: $name)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("cabinet.name")
                    if kind == .medical {
                        TextField("What it's for, e.g. fever, headache", text: $usedFor)
                    }
                    HStack {
                        Text("Category").foregroundStyle(.secondary)
                        TextField("e.g. Skin", text: $category)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("cabinet.category")
                        Menu {
                            ForEach(categoryOptions, id: \.self) { c in
                                Button(c) { category = c }
                            }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.footnote.weight(.semibold))
                                .frame(width: 32, height: 32)
                                .background(Color(.tertiarySystemFill), in: Circle())
                        }
                        .accessibilityLabel("Pick a category")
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
                            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    if let item { context.delete(item) }
                                    try? context.save()
                                    CabinetNotifier.reschedule(context: context)
                                    dismiss()
                                }
                            }
                    }
                }
            }
            .tint(tint)
            .navigationTitle(item == nil ? "New item" : "Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard, shortcutActive: !scanning && !confirmDelete) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .shortcut(.save, when: !scanning && !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("cabinet.save")
                }
            }
            .sheet(isPresented: $scanning) {
                MedScanSheet(tint: tint, categories: categoryOptions, home: kind == .home, inCabinet: kind == .medical, onResult: apply)
            }
            .onAppear(perform: load)
        }
        .unsavedFormGuard(hasChanges, canAsk: !scanning && !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        category = kind.categories.first ?? "Other"
        if let item {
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
        initial = currentSnapshot
    }

    /// Fills the form from a scan. Blank scan fields leave what you typed alone.
    private func apply(_ r: ServerAPI.MedScan) {
        if !r.name.isEmpty { name = r.name }
        if kind == .medical, !r.used_for.isEmpty { usedFor = r.used_for }
        if !r.category.isEmpty { category = r.category }
        if let q = r.quantity, q > 0 {
            quantity = q
            // A quarter of the pack; a single bottle or bag warns only when it runs out.
            lowAt = q >= 4 ? q / 4 : 0
        }
        if !r.unit.isEmpty { unit = r.unit }
        if let date = MedScanLogic.expiryDate(r.expiry) {
            hasExpiry = true
            expiry = date
        }
        notes = MedScanLogic.merge(existing: notes, scanned: MedScanLogic.notes(r))
        scanned = true
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(item)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if item != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        let before = live?.quantity
        let target = live ?? {
            let i = CabinetItem(kind: kind, name: name)
            context.insert(i)
            return i
        }()
        if edits.changed(\.name) { target.name = name.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.category) {
            let trimmed = category.trimmingCharacters(in: .whitespaces)
            target.category = trimmed.isEmpty ? "Other" : trimmed
        }
        if edits.changed(\.quantity) { target.quantity = quantity }
        if edits.changed(\.unit) { target.unit = unit.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.warnLow) || edits.changed(\.lowAt) { target.lowAt = warnLow ? lowAt : nil }
        if edits.changed(\.hasExpiry) || edits.changed(\.expiryDay) { target.expiry = hasExpiry ? expiry : nil }
        if edits.changed(\.location) { target.location = location.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.usedFor) { target.usedFor = usedFor.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.notes) { target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines) }
        target.updatedAt = .now
        if let before, ShoppingLogic.justRestocked(before: before, after: target.quantity, lowAt: target.lowAt) {
            Shopping.bought(target.name, context: context)
        } else if let before, ShoppingLogic.justWentLow(before: before, after: target.quantity, lowAt: target.lowAt) {
            Shopping.add(target.name, context: context)
        }
        try? context.save()
        CabinetNotifier.reschedule(context: context)
        dismiss()
    }
}
