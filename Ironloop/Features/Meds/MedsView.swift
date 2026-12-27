import SwiftData
import SwiftUI

/// A scheduled dose for display: the medicine, when, and what happened.
struct DoseItem: Identifiable {
    let med: Medication
    let time: Date
    let log: DoseLog?
    var id: String { "\(med.id)-\(time.timeIntervalSince1970)" }

    func state(now: Date) -> DoseState {
        MedLogic.state(scheduled: time, takenAt: log?.takenAt, skipped: log?.skipped ?? false, now: now)
    }
}

/// A dose whose time is being set. Values only: its record is replaced as soon as that is saved.
private struct TakenTime: Identifiable {
    let med: Medication
    let slot: Date
    /// When it was taken by what is noted now; nil when it isn't ticked.
    let taken: Date?
    var id: String { "\(med.id)-\(slot.timeIntervalSince1970)" }
}

struct MedsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Medication.name) private var meds: [Medication]
    @Query private var logs: [DoseLog]
    @Query private var undos: [DoseUndo]
    @State private var editing: Medication?
    @State private var adding = false
    @State private var restocking: Medication?
    @State private var timing: TakenTime?
    @State private var showYesterday = false
    @State private var isFront = false
    @AppStorage(DeviceSettings.remindersKey) private var remindersHere = DeviceSettings.defaultRemindersHere

    private let tint = Module.meds.tint
    private var active: [Medication] { meds.filter(\.isActive) }

    /// Today's doses, and around midnight those next to it that can be taken now.
    private func listed(now: Date) -> [DoseItem] {
        let from = Calendar.current.startOfDay(for: now).addingTimeInterval(-DoseWindow.grace)
        let recent = DoseLog.standing(logs.filter { $0.scheduledFor >= from.addingTimeInterval(-DoseLog.zones) && $0.slot >= from }, undos)
        return active.flatMap { med in
            MedLogic.listed(med.schedule, addedAt: med.createdAt, now: now).map { t in
                DoseItem(med: med, time: t, log: DoseLog.counting(recent.filter { $0.medicationID == med.id && $0.slot == t }))
            }
        }
        .sorted { $0.time < $1.time }
    }

    private func yesterday(now: Date) -> [DoseItem] {
        let today = Calendar.current.startOfDay(for: now), from = today.addingTimeInterval(-86_400 - 7200)
        let recent = DoseLog.standing(logs.filter { $0.scheduledFor >= from.addingTimeInterval(-DoseLog.zones) && $0.slot >= from && $0.slot < today }, undos)
        return active.flatMap { med in
            let mine = recent.filter { $0.medicationID == med.id }
            return MedLogic.yesterday(med.schedule, addedAt: med.createdAt, marked: mine.map(\.slot), now: now).map { t in
                DoseItem(med: med, time: t, log: DoseLog.counting(mine.filter { $0.slot == t }))
            }
        }
        .sorted { $0.time < $1.time }
    }

    private var lowStock: [(Medication, Int)] {
        active.compactMap { med in
            guard let left = MedLogic.daysLeft(stock: med.stock, unitsPerDose: med.unitsPerDose, dosesPerDay: med.schedule.dosesPerDay),
                  left <= med.refillWarnDays else { return nil }
            return (med, left)
        }
    }

    var body: some View {
        let _ = DayClock.shared.now
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            List {
                RemindersOffNote(plain: true)
                if meds.isEmpty {
                    emptyState
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    if !active.isEmpty {
                        PermissionNote(kind: .notifications, plain: true)
                        Section {
                            summary(now: ctx.date)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }
                        if !lowStock.isEmpty {
                            Section {
                                refillCard
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                            }
                        }
                        doseList(now: ctx.date)
                        yesterdayList(now: ctx.date)
                    }
                    medicineList
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Meds")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add medicine")
                    .accessibilityIdentifier("meds.add")
            }
        }
        .sheet(isPresented: $adding) {
            MedEditView(med: nil)
        }
        .sheet(item: $editing) { med in
            MedEditView(med: med)
        }
        .sheet(item: $restocking) { med in
            RestockView(med: med)
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(260)])
        }
        .sheet(item: $timing) { TakenTimeView(dose: $0) }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && editing == nil && restocking == nil && timing == nil
                ? CommandAction(title: "New medicine") { adding = true }
                : nil
        )
    }

    // MARK: Sections

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: "pills.fill", tint: tint, size: 72)
            Text("No medicines yet").font(.title2.bold())
            Text(remindersHere
                 ? "Add what you take and when. You'll get a reminder at each time and can tick doses off here."
                 : "Add what you take and when to track and tick doses off here.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add a medicine").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.top, 60)
    }

    private func summary(now: Date) -> some View {
        let all = listed(now: now)
        // The ring counts today; last night's late dose shows as due.
        let items = all.filter { Calendar.current.isDate($0.time, inSameDayAs: now) }
        let taken = items.filter { if case .taken = $0.state(now: now) { return true }; return false }.count
        let next = all.first { [.due, .upcoming].contains($0.state(now: now)) }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: items.isEmpty ? 0 : CGFloat(taken) / CGFloat(items.count))
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(taken)/\(items.count)").font(.headline.monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.4).padding(12)
            }
            .frame(width: 74, height: 74)
            VStack(alignment: .leading, spacing: 4) {
                Text("TODAY").font(.caption.weight(.bold)).opacity(0.8)
                if let next {
                    let due = all.filter { $0.state(now: now) == .due }
                    Text(next.state(now: now) == .due ? "Due now" : "Next at \(next.time.formatted(date: .omitted, time: .shortened))")
                        .font(.title2.bold())
                    Text(due.count > 1 ? due.map(\.med.name).joined(separator: ", ") : next.med.name)
                        .font(.subheadline).opacity(0.85).lineLimit(2)
                    if due.count > 1 {
                        Button {
                            for item in due { apply(.take, to: item) }
                        } label: {
                            Label("Take all \(due.count)", systemImage: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(.white, in: Capsule())
                                .foregroundStyle(tint)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        .accessibilityIdentifier("meds.takeAll")
                    }
                } else if items.isEmpty {
                    Text("Nothing due").font(.title2.bold())
                } else if taken == items.count {
                    Text("All done").font(.title2.bold())
                } else {
                    Text("\(items.count - taken) not taken").font(.title2.bold())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .padding(22)
        .background(
            LinearGradient(colors: [tint, .blue.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .accessibilityIdentifier("meds.summary")
    }

    private var refillCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Running low", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                ForEach(lowStock, id: \.0.id) { med, left in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(med.name).font(.body.weight(.medium))
                            Text(MedLogic.stockLeft(stock: med.stock ?? 0, days: left, perDose: med.unitsPerDose))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Refilled") { restocking = med }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                    }
                }
            }
        }
    }

    private func doseList(now: Date) -> some View {
        let items = listed(now: now)
        return Section {
            if items.isEmpty {
                Text("No doses scheduled today.").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                row(item, now: now, day: item.time < Calendar.current.startOfDay(for: now) ? "Last night" : nil)
            }
        } header: {
            Text("Schedule").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
        }
    }

    /// For one you took and forgot to tick, folded away. Gone once all of them are marked, but not under your finger.
    @ViewBuilder
    private func yesterdayList(now: Date) -> some View {
        let items = yesterday(now: now)
        if !items.isEmpty, showYesterday || items.contains(where: { $0.log == nil }) {
            Section {
                Button { withAnimation { showYesterday.toggle() } } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Yesterday").font(.body.weight(.medium)).foregroundStyle(Color.primary)
                            Text("Took one and forgot to tick it?").font(.footnote).foregroundStyle(Color.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showYesterday ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showYesterday ? "Open" : "Closed")
                .accessibilityIdentifier("meds.yesterday")
                if showYesterday {
                    ForEach(items) { row($0, now: now, day: "Yesterday") }
                }
            }
        }
    }

    private func row(_ item: DoseItem, now: Date, day: String?) -> some View {
        let state = item.state(now: now)
        let isTaken: Bool = if case .taken = state { true } else { false }
        return DoseRow(item: item, state: state, day: day, tint: tint) { apply($0, to: item) }
            .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            // Never by one long swipe, on either side: scrolling with a slanting thumb would mark a dose.
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                if isTaken {
                    Button { apply(.undo, to: item) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .tint(.secondary)
                } else {
                    Button { apply(.take, to: item) } label: { Label("Taken", systemImage: "checkmark") }
                        .tint(tint)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if isTaken {
                    EmptyView()
                } else if state == .skipped {
                    Button { apply(.undo, to: item) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .tint(.secondary)
                } else {
                    Button { apply(.skip, to: item) } label: { Label("Skip", systemImage: "forward") }
                        .tint(.orange)
                }
            }
    }

    private var medicineList: some View {
        Section {
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(meds.enumerated()), id: \.element.id) { i, med in
                        Button { editing = med } label: {
                            HStack(spacing: 14) {
                                IconBadge(symbol: med.form.symbol, tint: med.isActive ? tint : .gray, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(med.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text(scheduleLine(med)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("meds.item.\(i)")
                        if i < meds.count - 1 { Divider().padding(.leading, 62) }
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("Your medicines").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
        }
    }

    private func scheduleLine(_ med: Medication) -> String {
        guard med.isActive else {
            if let end = med.lastDay, MedLogic.courseEnded(end: end, now: .now) {
                return "Course finished \(end.formatted(.dateTime.day().month(.abbreviated)))"
            }
            return "Paused"
        }
        let times = med.times.map(MedLogic.timeLabel(minutes:)).joined(separator: ", ")
        let days = med.weekdays.isEmpty ? "Daily" : med.weekdays.sorted().map { Calendar.current.shortWeekdaySymbols[$0 - 1] }.joined(separator: " ")
        return [med.dose, "\(days) · \(times)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Actions

    enum DoseAction { case take, skip, undo, time }

    private func apply(_ action: DoseAction, to item: DoseItem) {
        let a: MedActions.Action? = switch action {
        case .take: .take
        case .skip: .skip
        case .undo: .undo
        case .time: nil
        }
        guard let a else {
            timing = TakenTime(med: item.med, slot: item.time, taken: item.log?.takenAt)
            return
        }
        // Yesterday's wasn't taken just now.
        let past = item.time < Calendar.current.startOfDay(for: .now) && DoseWindow.isMissed(item.time, at: .now)
        MedActions.apply(a, med: item.med, scheduled: item.time, takenAt: past ? item.time : nil, context: context)
    }
}

private struct DoseRow: View {
    let item: DoseItem
    let state: DoseState
    /// "Last night", when it isn't today's.
    let day: String?
    let tint: Color
    let onAction: (MedsView.DoseAction) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            VStack(alignment: big ? .leading : .center, spacing: 2) {
                Text(Self.clock.string(from: item.time))
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if Self.uses12Hour {
                    Text(Self.ampm.string(from: item.time))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: big ? nil : 58)
            if isTaken {
                // Ticked later than you took it: the time is one tap away.
                Button { onAction(.time) } label: { words(editable: true) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Change when you took it")
                    .accessibilityIdentifier("dose.time.\(slotID)")
            } else {
                words(editable: false)
            }
            Button {
                onAction(isTaken ? .undo : .take)
            } label: {
                Image(systemName: isTaken ? "checkmark" : "circle")
                    .font(.headline)
                    .frame(width: 42, height: 42)
                    .background(isTaken ? tint : Color(.tertiarySystemFill), in: Circle())
                    .foregroundStyle(isTaken ? .white : .secondary)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: isTaken)
            .accessibilityLabel(isTaken ? "Taken, tap to undo" : "Mark as taken")
            .accessibilityIdentifier("dose.\(slotID)")
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(statusColor).frame(width: 4).padding(.vertical, 14)
        }
        .contextMenu {
            if isTaken {
                Button("Change the time", systemImage: "clock") { onAction(.time) }
                Button("Undo", systemImage: "arrow.uturn.backward") { onAction(.undo) }
            } else if state == .skipped {
                Button("Undo", systemImage: "arrow.uturn.backward") { onAction(.undo) }
                Button("Taken", systemImage: "checkmark") { onAction(.take) }
            } else {
                Button("Taken", systemImage: "checkmark") { onAction(.take) }
                if state != .upcoming { Button("Taken earlier", systemImage: "clock") { onAction(.time) } }
                Button("Skip this dose", systemImage: "forward") { onAction(.skip) }
            }
        }
    }

    /// The same medicine can be there several times a day, and yesterday's below today's.
    private var slotID: String {
        let c = Calendar.current.dateComponents([.day, .hour, .minute], from: item.time)
        return "\(item.med.name).\(c.day ?? 0).\((c.hour ?? 0) * 60 + (c.minute ?? 0))"
    }

    private func words(editable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.med.name).font(.body.weight(.semibold))
            HStack(spacing: 5) {
                Text(day.map { "\($0) · \(detail)" } ?? detail)
                if editable { Image(systemName: "pencil").imageScale(.small).accessibilityHidden(true) }
            }
            .font(.footnote)
            .foregroundStyle(statusColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var isTaken: Bool { if case .taken = state { return true }; return false }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("hmm")
        f.amSymbol = ""
        f.pmSymbol = ""
        return f
    }()

    /// False under a 24-hour clock, where there is no AM/PM to show.
    private static var uses12Hour: Bool {
        (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "").contains("a")
    }

    private static let ampm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "a"
        return f
    }()

    private var detail: String {
        let base = [item.med.dose, item.med.instructions].filter { !$0.isEmpty }.joined(separator: " · ")
        switch state {
        case .taken(let at): return "Taken at \(at.formatted(date: .omitted, time: .shortened))"
        case .skipped: return "Skipped"
        case .missed: return "Missed" + (base.isEmpty ? "" : " · \(base)")
        case .due: return "Due now" + (base.isEmpty ? "" : " · \(base)")
        case .upcoming: return base.isEmpty ? "Upcoming" : base
        }
    }

    private var statusColor: Color {
        switch state {
        case .taken: tint
        case .skipped: .secondary
        case .missed: .red
        case .due: .orange
        case .upcoming: .secondary
        }
    }
}

/// When a dose was really taken, if that wasn't when it was ticked.
private struct TakenTimeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let dose: TakenTime
    @State private var picked: Date
    @State private var saving = false

    init(dose: TakenTime) {
        self.dose = dose
        _picked = State(initialValue: dose.taken ?? min(dose.slot, .now))
    }

    private var time: Date {
        // As it was, until you turn the wheel.
        if let taken = dose.taken, picked == taken { return taken }
        return MedLogic.takenTime(like: picked, dose: dose.slot, now: .now)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                DatePicker("Taken at", selection: $picked, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                // The wheel knows no day: last night's can be from before midnight or after.
                Text(time.formatted(.dateTime.weekday(.wide).hour().minute()))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("dose.takenAt")
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .navigationTitle("When did you take it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.shortcut(.cancelAction, when: true)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .shortcut(.save, when: true)
                        .accessibilityIdentifier("dose.time.save")
                }
            }
        }
        .tint(Module.meds.tint)
        .presentationDetents([.medium])
        .countsAsModal()
    }

    private func save() {
        guard !saving else { return }
        saving = true
        defer { dismiss() }
        // Deleted on another device meanwhile.
        guard let med = context.still(dose.med) else { return }
        guard let taken = dose.taken else {
            MedActions.apply(.take, med: med, scheduled: dose.slot, takenAt: time, context: context)
            return
        }
        // Left as it was, it keeps its seconds too.
        guard !Calendar.current.isDate(time, equalTo: taken, toGranularity: .minute) else { return }
        MedActions.setTime(time, med: med, scheduled: dose.slot, context: context)
    }
}

private struct RestockView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var med: Medication
    @State private var added = 30
    @State private var initialAdded = 30
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false

    private var hasChanges: Bool { added != initialAdded }

    private var lastKey: String { MedActions.lastRefillKey(med) }
    private var unitWord: String { med.form == .tablet || med.form == .capsule ? med.form.title.lowercased() + "s" : "units" }
    private var choices: [Int] {
        var list: [Int] = []
        let last = UserDefaults.standard.integer(forKey: lastKey)
        for n in [last, 10, 15, 30] where n > 0 && !list.contains(n) { list.append(n) }
        return list
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 8) {
                        ForEach(choices, id: \.self) { n in
                            Button { added = n } label: {
                                Text("\(n)")
                                    .font(.headline.monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(added == n ? Module.meds.tint : Color(.tertiarySystemFill), in: Capsule())
                                    .foregroundStyle(added == n ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Stepper("Add \(added) \(unitWord)", value: $added, in: 1...500)
                    LabeledContent("New total", value: "\((med.stock ?? 0) + added)")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let last = UserDefaults.standard.integer(forKey: lastKey)
                if last > 0 { added = last }
                initialAdded = added
            }
            .interactiveDismissDisabled(hasChanges)
            .navigationTitle("Refill \(med.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .shortcut(.save, when: !confirmDiscard)
                }
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        MedActions.refill(med, by: added, context: context)
        dismiss()
    }
}
