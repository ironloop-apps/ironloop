import SwiftData
import SwiftUI

/// Add or edit a medicine.
struct MedEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let med: Medication?
    @Query private var allMeds: [Medication]

    @State private var name = ""
    @State private var dose = ""
    @State private var form: MedForm = .tablet
    @State private var instructions = ""
    @State private var times: [Date] = [MedEditView.date(minutes: 9 * 60)]
    /// One for each of `times`, so that a row stays itself when another is removed.
    @State private var timeIDs: [UUID] = [UUID()]
    @State private var everyDay = true
    @State private var weekdays: Set<Int> = []
    @State private var hasEnd = false
    @State private var endDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var trackStock = false
    @State private var stock = 30
    /// The stock when the sheet opened.
    @State private var loadedStock: Int?
    @State private var unitsPerDose = 1
    @State private var isActive = true
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var scanning = false
    @State private var scanned = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let name: String
        let dose: String
        let form: MedForm
        let instructions: String
        let times: [Int]
        let everyDay: Bool
        let weekdays: Set<Int>
        let hasEnd: Bool
        let endDay: Date?
        let trackStock: Bool
        let stock: Int?
        let unitsPerDose: Int?
        let isActive: Bool
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name,
            dose: dose,
            form: form,
            instructions: instructions,
            times: times.map(MedEditView.minutes(of:)),
            everyDay: everyDay,
            weekdays: weekdays,
            hasEnd: hasEnd,
            endDay: hasEnd ? Calendar.current.startOfDay(for: endDate) : nil,
            trackStock: trackStock,
            stock: trackStock ? stock : nil,
            unitsPerDose: trackStock ? unitsPerDose : nil,
            isActive: isActive
        )
    }

    /// Where a row's time is now, if it still is.
    private func timeIndex(_ id: UUID) -> Int? {
        guard let k = timeIDs.firstIndex(of: id), times.indices.contains(k) else { return nil }
        return k
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    private var tint: Color { Module.meds.tint }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScanPackRow(tint: tint) { scanning = true }
                } footer: {
                    if scanned { ScannedNote() }
                }
                Section {
                    TextField("Name, e.g. Vitamin D3", text: $name)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("med.name")
                    TextField("Dose, e.g. 1000 IU or 1 tablet", text: $dose)
                    Picker("Form", selection: $form) {
                        ForEach(MedForm.allCases) { f in
                            Label(f.title, systemImage: f.symbol).tag(f)
                        }
                    }
                }

                Section("When") {
                    ForEach(timeIDs, id: \.self) { id in
                        HStack {
                            DatePicker("Dose \((timeIDs.firstIndex(of: id) ?? 0) + 1)", selection: Binding(
                                get: { timeIndex(id).map { times[$0] } ?? .now },
                                set: { if let k = timeIndex(id) { times[k] = $0 } }), displayedComponents: .hourAndMinute)
                            if times.count > 1 {
                                Button(role: .destructive) {
                                    if let k = timeIndex(id) { times.remove(at: k); timeIDs.remove(at: k) }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.red)
                            }
                        }
                    }
                    Button("Add another time", systemImage: "plus.circle.fill") {
                        let next = MedLogic.nextTime(after: times.map(MedEditView.minutes(of:)), usual: usualTimes)
                        times.append(MedEditView.date(minutes: next))
                        timeIDs.append(UUID())
                    }
                    Toggle("Every day", isOn: $everyDay)
                    if !everyDay {
                        WeekdayPicker(selection: $weekdays, tint: tint)
                    }
                    Toggle("Ends on a date", isOn: $hasEnd)
                        .accessibilityIdentifier("med.hasEnd")
                    if hasEnd {
                        DatePicker("Last day", selection: $endDate, displayedComponents: .date)
                    }
                }

                Section("Notes") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MedLogic.noteChips, id: \.self) { chip in
                                let on = instructions.localizedCaseInsensitiveContains(chip)
                                Button { instructions = MedLogic.toggled(note: instructions, chip: chip) } label: {
                                    Chip(text: chip, tint: on ? tint : .secondary)
                                        .overlay(Capsule().stroke(on ? tint : .clear, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    TextField("e.g. after food, with water", text: $instructions, axis: .vertical)
                }

                Section {
                    Toggle("Track how many I have", isOn: $trackStock)
                    if trackStock {
                        Stepper("In stock: \(stock)", value: $stock, in: 0...999)
                        Stepper("Per dose: \(unitsPerDose)", value: $unitsPerDose, in: 1...10)
                    }
                } footer: {
                    if trackStock {
                        Text("You'll be warned a few days before you run out.")
                    }
                }

                if med != nil {
                    Section {
                        Toggle("Active", isOn: $isActive)
                            .accessibilityIdentifier("med.active")
                            // A course whose last day is past would be paused again at the next refresh: the end
                            // goes, in plain sight, and "Ends on a date" can be switched on again with a new day.
                            .onChange(of: isActive) { _, on in
                                if on, hasEnd, MedLogic.courseEnded(end: endDate, now: .now) { hasEnd = false }
                            }
                        Button("Delete medicine", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { delete() }
                            } message: {
                                Text("Its dose history is deleted too.")
                            }
                    } footer: {
                        Text("Pause instead of deleting to keep its history.")
                    }
                }
            }
            .tint(tint)
            .navigationTitle(med == nil ? "New medicine" : "Edit medicine")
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
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (!everyDay && weekdays.isEmpty))
                        .shortcut(.save, when: !scanning && !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("med.save")
                }
            }
            .sheet(isPresented: $scanning) {
                MedScanSheet(tint: tint, onResult: apply)
            }
            .onAppear(perform: load)
        }
        .unsavedFormGuard(hasChanges, canAsk: !scanning && !confirmDelete && !confirmDiscard) { dismiss() }
    }

    /// Times your other medicines use, most common first.
    private var usualTimes: [Int] {
        MedLogic.usualTimes(allMeds.filter { $0.isActive && $0.id != med?.id }.map(\.times))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let med {
            name = med.name
            dose = med.dose
            form = med.form
            instructions = med.instructions
            times = med.times.map(MedEditView.date(minutes:))
            timeIDs = times.map { _ in UUID() }
            everyDay = med.weekdays.isEmpty
            weekdays = Set(med.weekdays)
            hasEnd = med.endDate != nil
            endDate = med.lastDay ?? endDate
            trackStock = med.stock != nil
            stock = med.stock ?? 30
            loadedStock = med.stock
            unitsPerDose = med.unitsPerDose
            isActive = med.isActive
        } else {
            // New medicine: start on the time most of your others use.
            if let t = usualTimes.first { times = [MedEditView.date(minutes: t)]; timeIDs = [UUID()] }
        }
        initial = currentSnapshot
    }

    /// Fills the form from a scan. Blank scan fields leave what you typed alone.
    private func apply(_ r: ServerAPI.MedScan) {
        if !r.name.isEmpty { name = r.name }
        if !r.dose.isEmpty { dose = r.dose }
        form = MedScanLogic.form(r.form)
        if let q = r.quantity.map({ min(9999, $0) }), q > 0 {
            trackStock = true
            stock = q
        }
        scanned = true
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(med)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if med != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        let target = live ?? {
            let m = Medication(name: name)
            context.insert(m)
            return m
        }()
        if edits.changed(\.name) { target.name = name.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.dose) { target.dose = dose.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.form) { target.form = form }
        if edits.changed(\.instructions) { target.instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines) }
        if edits.changed(\.times) {
            let newTimes = Array(Set(times.map(MedEditView.minutes(of:)))).sorted()
            if live != nil { moveTodaysLogs(of: target, to: newTimes) }
            target.times = newTimes
        }
        if edits.changed(\.everyDay) || edits.changed(\.weekdays) { target.weekdays = everyDay ? [] : weekdays.sorted() }
        if edits.changed(\.hasEnd) || edits.changed(\.endDay) { target.lastDay = hasEnd ? endDate : nil }
        // Untouched, it stays what it is now: a dose may have been taken from the lock screen meanwhile.
        if edits.changed(\.trackStock) || edits.changed(\.stock) {
            if !trackStock {
                DoseSync.stockCounted(nil, of: target, context: context)
            } else if target.stock == nil || stock != loadedStock {
                DoseSync.stockCounted(stock, of: target, context: context)
            }
        }
        if edits.changed(\.unitsPerDose) { target.unitsPerDose = unitsPerDose }
        if edits.changed(\.isActive) { target.isActive = isActive }
        try? context.save()
        MedNotifier.reschedule(context: context)
        dismiss()
    }

    /// A dose already ticked today follows its time; so does last night's late one, while
    /// "took my meds" could still ask for it again.
    private func moveTodaysLogs(of target: Medication, to newTimes: [Int]) {
        let times = MedLogic.movedTimes(from: target.times, to: newTimes)
        guard !times.isEmpty else { return }
        let id = target.id, cal = Calendar.current, now = Date(), today = cal.startOfDay(for: now)
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today, from = yesterday.addingTimeInterval(-DoseLog.zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        func moved(_ time: Date) -> Date? {
            let day = cal.startOfDay(for: time)
            func at(_ minutes: Int) -> Date? { cal.clock(minutes, on: day) }
            guard day == today || day == yesterday,
                  let new = times.first(where: { at($0.key) == time }).flatMap({ at($0.value) }) else { return nil }
            return day == today || !DoseWindow.isMissed(new, at: now) ? new : nil
        }
        let undos = (try? context.fetch(FetchDescriptor<DoseUndo>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        target.save(target.doseStock(logs, undos).retimed(moved), logs)
        for log in logs {
            guard let new = moved(log.slot) else { continue }
            log.move(to: new, in: target.writesIn)
            // It came off the stock under its old time; under the new one it must not again.
            if log.takenAt != nil { log.loggedAt = nil }
        }
        for undo in undos {
            if let new = moved(undo.slot) { undo.move(to: new, in: target.writesIn) }
        }
    }

    private func delete() {
        guard let med else { return }
        let id = med.id
        try? context.delete(model: DoseLog.self, where: #Predicate { $0.medicationID == id })
        try? context.delete(model: DoseUndo.self, where: #Predicate { $0.medicationID == id })
        context.delete(med)
        try? context.save()
        MedNotifier.reschedule(context: context)
        dismiss()
    }

    static func date(minutes: Int) -> Date {
        Calendar.current.clock(minutes, on: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    static func minutes(of date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

/// Seven round day toggles.
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>
    let tint: Color

    var body: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { d in
                let on = selection.contains(d)
                Button {
                    if on { selection.remove(d) } else { selection.insert(d) }
                } label: {
                    Text(symbols[d - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? tint : Color(.tertiarySystemFill), in: Circle())
                        .foregroundStyle(on ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}
