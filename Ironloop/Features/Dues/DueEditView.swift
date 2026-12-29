import SwiftData
import SwiftUI

struct DueEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let kind: DueKind
    let item: DueItem?
    var inboxItem: InboxItem? = nil

    @State private var name = ""
    @State private var dueDay = 5
    @State private var date = Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now
    @State private var repeatRule: Repeat = .yearly
    @State private var amountText = ""
    @State private var notes = ""
    @State private var autoPays = false
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var scanning = false
    @State private var scanned = false
    @State private var loaded = false
    @State private var initial: Snapshot?
    @State private var inboxReading = false
    @State private var inboxError: String?
    @State private var inboxTask: Task<Void, Never>?

    private struct Snapshot: Equatable {
        let name: String
        let dueDay: Int
        let dateDay: Date
        let repeatRule: Repeat
        let amountText: String
        let notes: String
        let autoPays: Bool
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name,
            dueDay: dueDay,
            dateDay: Calendar.current.startOfDay(for: date),
            repeatRule: repeatRule,
            amountText: amountText,
            notes: notes,
            autoPays: autoPays
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    private var tint: Color { Module.dues.tint }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if inboxReading {
                        HStack(spacing: 14) {
                            ProgressView()
                                .tint(tint)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Reading statement…")
                                    .font(.headline)
                                Text("Claude is filling in the name, date and amount")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("due.inboxReading")
                    } else {
                        if let inboxError {
                            Label(inboxError, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                                .accessibilityIdentifier("due.inboxError")
                        }
                        ScanPackRow(tint: tint, title: scanTitle, subtitle: "Claude fills in the name, date and amount") { scanning = true }
                    }
                } footer: {
                    if inboxReading {
                        CarryOnNote()
                    } else if scanned {
                        ScannedNote()
                    }
                }
                Section {
                    TextField(placeholder, text: $name)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("due.name")
                }
                Section {
                    switch kind {
                    case .bill:
                        Picker("Repeats", selection: billRepeat) {
                            ForEach(Repeat.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("due.repeat")
                        if repeatRule == .monthly {
                            Picker("Due on", selection: $dueDay) {
                                ForEach(1...31, id: \.self) { Text(Self.ordinal($0)).tag($0) }
                            }
                        } else {
                            DatePicker(repeatRule == .none ? "Due" : "Next due", selection: $date, displayedComponents: .date)
                        }
                    case .renewal:
                        DatePicker("Next renewal", selection: $date, displayedComponents: .date)
                        Picker("Repeats", selection: $repeatRule) {
                            ForEach(Repeat.allCases) { Text($0.title).tag($0) }
                        }
                        .accessibilityIdentifier("due.repeat")
                    case .warranty:
                        DatePicker("Warranty ends", selection: $date, displayedComponents: .date)
                    }
                    if kind != .warranty {
                        HStack {
                            Text("₹")
                            TextField("Usual amount (optional)", text: $amountText)
                                .keyboardType(.decimalPad)
                        }
                        Toggle("Paid automatically", isOn: $autoPays)
                            .accessibilityIdentifier("due.auto")
                    }
                } footer: {
                    Text(footer)
                }
                Section("Notes") {
                    TextField(kind == .warranty ? "e.g. where the bill is, service centre" : "e.g. autopay from savings", text: $notes, axis: .vertical)
                }
                if item != nil {
                    Section {
                        Button("Delete", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { delete() }
                            } message: {
                                Text("Its calendar reminder is removed too.")
                            }
                    }
                }
            }
            .tint(tint)
            .navigationTitle(item == nil ? "New \(kind.title.lowercased())" : "Edit \(kind.title.lowercased())")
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
                        .accessibilityIdentifier("due.save")
                }
            }
            .sheet(isPresented: $scanning) {
                PhotoScanSheet(title: scanTitle, hint: scanHint, tint: tint) { jpegs in
                    let r = try await ServerAPI.scanDue(jpegs: jpegs, kind: kind.rawValue)
                    guard !r.unreadable, !r.name.isEmpty else { return false }
                    apply(r)
                    return true
                }
            }
            .onAppear(perform: load)
            .onDisappear { inboxTask?.cancel() }
        }
        .unsavedFormGuard(hasChanges, canAsk: !scanning && !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private var scanTitle: String {
        switch kind {
        case .bill: "Scan a statement"
        case .renewal: "Scan the policy or receipt"
        case .warranty: "Scan the invoice"
        }
    }

    private var scanHint: String {
        switch kind {
        case .bill: "Photograph the part of the statement with the due date and amount. Card numbers are never kept."
        case .renewal: "Photograph the page with the renewal or expiry date and the amount."
        case .warranty: "Photograph the invoice, and the warranty card if there is one."
        }
    }

    /// Fills the form from a scan. Blank scan fields leave what you typed alone.
    private func apply(_ r: ServerAPI.DueScan) {
        inboxError = nil
        if !r.name.isEmpty { name = r.name }
        if kind == .bill, let d = r.due_day, (1...31).contains(d) { dueDay = d }
        if let s = r.date, let d = Self.isoDay(s) { date = d }
        if kind == .renewal, let rule = Repeat(rawValue: r.repeat) { repeatRule = rule }
        if kind != .warranty, let a = r.amount, a > 0 { amountText = DueText.field(a) }
        if !r.notes.isEmpty {
            notes = MedScanLogic.merge(existing: notes, scanned: r.notes)
        }
        scanned = true
    }

    static func isoDay(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    private var placeholder: String {
        switch kind {
        case .bill: "Card name, e.g. HDFC Millennia"
        case .renewal: "e.g. Bike insurance, Netflix, domain"
        case .warranty: "e.g. Laptop, washing machine"
        }
    }

    private var footer: String {
        switch kind {
        case .bill where autoPays, .renewal where autoPays: "Added to your calendar with a reminder 2 days before. It moves on to the next date by itself."
        case .bill: "Added to your calendar with reminders 5 days before, 2 days before and on the day. Marking it paid clears the reminder until the next one."
        case .renewal: "Added to your calendar with reminders 5 days before, 2 days before and on the day."
        case .warranty: "Reminder a month before it ends and on the day."
        }
    }

    /// The bill's repeat picker: switching between "monthly on a day" and a date keeps the same next due date.
    private var billRepeat: Binding<Repeat> {
        Binding(get: { repeatRule }, set: { new in
            carryDate(from: repeatRule, to: new)
            repeatRule = new
        })
    }

    private func carryDate(from old: Repeat, to new: Repeat) {
        guard (old == .monthly) != (new == .monthly) else { return }
        if old == .monthly {
            // For a brand-new bill, pick the next upcoming occurrence rather than an unpaid past day.
            date = DueRule(kind: .bill, dueDay: dueDay, date: date, repeatRule: .monthly,
                           autoPays: item == nil || autoPays, since: item?.rule.since)
                .currentDue(now: .now, paidFor: item?.paidFor)
        } else {
            dueDay = Calendar.current.component(.day, from: date)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let item {
            name = item.name
            dueDay = item.dueDay
            date = item.dueDate
            repeatRule = item.repeatRule
            amountText = item.amount.map(DueText.field) ?? ""
            notes = item.notes
            autoPays = item.autoPays
        } else {
            if kind == .bill { repeatRule = .monthly }
        }
        initial = currentSnapshot
        if let inboxItem, item == nil, inboxTask == nil {
            inboxTask = Task { await readInbox(inboxItem) }
        }
    }

    private func readInbox(_ inboxItem: InboxItem) async {
        inboxError = nil
        inboxReading = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            inboxReading = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
        do {
            let maxSide: CGFloat = inboxItem.isPDF ? 2000 : MedScanLogic.maxPhotoSide
            let jpegs = try await HomeInbox.shared.jpegs(for: inboxItem, maxSide: maxSide)
            try Task.checkCancellation()
            let r = try await ServerAPI.scanDue(jpegs: jpegs, kind: kind.rawValue)
            try Task.checkCancellation()
            guard !r.unreadable, !r.name.isEmpty else {
                inboxError = "Couldn't read that statement. You can still type the details below."
                return
            }
            apply(r)
        } catch is CancellationError {
            return
        } catch {
            inboxError = error.localizedDescription
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(item)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if item != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        let target = live ?? {
            let i = DueItem(kind: kind, name: name)
            context.insert(i)
            return i
        }()
        let before = target.rule
        if edits.changed(\.name) { target.name = name.trimmingCharacters(in: .whitespaces) }
        // These three say one thing together.
        if edits.changed(\.dueDay) || edits.changed(\.dateDay) || edits.changed(\.repeatRule) {
            target.dueDay = dueDay
            target.dueDate = date
            target.repeatRule = kind == .warranty ? .none : repeatRule
        }
        if edits.changed(\.autoPays) { target.autoPays = kind != .warranty && autoPays }
        if live != nil { target.paidFor = before.carried(target.paidFor, to: target.rule, on: target.paidAt) }
        if edits.changed(\.amountText) { target.amount = DueText.amount(amountText) }
        if edits.changed(\.notes) { target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines) }
        try? context.save()
        Task { await DueCalendar.sync(context: context) }
        if let inboxItem {
            Task { await HomeInbox.shared.remove(inboxItem) }
        }
        dismiss()
    }

    private func delete() {
        guard let item else { return }
        Task {
            // Clear its calendar event first, then delete.
            await DueCalendar.remove(item)
            context.delete(item)
            try? context.save()
        }
        dismiss()
    }

    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
