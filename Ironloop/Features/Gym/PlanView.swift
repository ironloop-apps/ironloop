import SwiftData
import SwiftUI

/// Your plan: the days you rotate through. Everything here is editable.
struct PlanView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @State private var choosingTemplate = false
    @State private var building = false
    @Query private var weeks: [GymWeekRecord]
    @State private var showWeek = false

    /// This week's changes, to look at again or take back once they are decided.
    private var decided: Bool {
        let key = WeekClock.key(WeekClock.planned(.now))
        return weeks.contains { $0.week == key && !$0.changes.isEmpty }
    }

    var body: some View {
        List {
            if days.isEmpty {
                ContentUnavailableView {
                    Label("No plan yet", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Start from a ready-made split, build a day by muscle group, or add an empty day and fill it yourself.")
                } actions: {
                    Button("Choose a split") { choosingTemplate = true }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                }
            } else {
                Section {
                    ForEach(days) { day in
                        NavigationLink(value: day) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(day.name.isEmpty ? "Untitled day" : day.name).font(.headline)
                                Text(summary(day)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .padding(.vertical, 4)
                        }
                        .accessibilityIdentifier("plan.day.\(day.order)")
                    }
                    .onMove(perform: move)
                    .onDelete(perform: delete)
                } header: {
                    Text("Days")
                } footer: {
                    Text("You go through the days in this order, then start again. Drag to reorder, swipe to delete.")
                }
            }
            if decided {
                Section {
                    Button { showWeek = true } label: { Label("This week's changes", systemImage: "calendar") }
                        .accessibilityIdentifier("plan.week")
                }
            }
            Section {
                Button { building = true } label: { Label("Build a day by muscle group", systemImage: "figure.strengthtraining.traditional") }
                    .accessibilityIdentifier("plan.build")
                Button { choosingTemplate = true } label: { Label("Add a ready-made split", systemImage: "square.stack.3d.up") }
                    .accessibilityIdentifier("plan.templates")
                Button { addDay() } label: { Label("Add an empty day", systemImage: "plus.circle") }
                    .accessibilityIdentifier("plan.addDay")
            }
        }
        .navigationTitle("Plan")
        .navigationDestination(for: WorkoutDay.self) { StillThere(model: $0) { DayEditView(day: $0) } }
        .toolbar { if !days.isEmpty { EditButton() } }
        .tint(Module.gym.tint)
        .sheet(isPresented: $choosingTemplate) {
            TemplatePicker(hasExistingDays: !days.isEmpty) { template, replace in
                let familiar = FocusWorkout.familiarity(GymHistory(sessions).sessions.map { $0.sets.filter(\.done).map(\.exerciseID) })
                let newDays = template.days(familiar: familiar)
                if replace {
                    GymSeed.replaceDays(newDays, context: context)
                } else {
                    GymSeed.addDays(newDays, context: context)
                }
                choosingTemplate = false
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showWeek) { GymWeekSheet() }
        .sheet(isPresented: $building) {
            FocusWorkoutSheet(history: GymHistory(sessions), saveOnly: true, onSave: { day in
                GymSeed.addDays([day], context: context)
            })
        }
    }

    private func summary(_ day: WorkoutDay) -> String {
        let names = day.sortedSlots.compactMap { ExerciseLibrary.exercise($0.exerciseID)?.name }
        if names.isEmpty { return "No exercises yet" }
        return "\(names.count) exercise\(names.count == 1 ? "" : "s") · about \(GymPlan.estimatedMinutes(day.program)) min · " + names.joined(separator: ", ")
    }

    private func addDay() {
        let day = WorkoutDay(name: "Day \(days.count + 1)", order: (days.map(\.order).max() ?? -1) + 1)
        context.insert(day)
        try? context.save()
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var list = days
        list.move(fromOffsets: from, toOffset: to)
        for (i, d) in list.enumerated() { d.order = i }
        try? context.save()
    }

    private func delete(_ offsets: IndexSet) {
        for i in offsets { context.delete(days[i]) }
        try? context.save()
    }
}

/// Ready-made splits; replace the current plan or add after existing days.
private struct TemplatePicker: View {
    @Environment(\.dismiss) private var dismiss
    let hasExistingDays: Bool
    let onPick: (PlanTemplate, Bool) -> Void
    @State private var picked: PlanTemplate?

    private var footerText: String {
        hasExistingDays ? "Replace your current plan or add these days after it. Change any exercise afterwards." : "Change any exercise afterwards."
    }
    private var question: String { picked.map { "Use \($0.title)?" } ?? "" }
    private var asking: Binding<Bool> {
        Binding(get: { picked != nil }, set: { if !$0 { picked = nil } })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(PlanTemplate.allCases) { t in
                        Button {
                            if hasExistingDays { picked = t } else { onPick(t, false) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(t.title).font(.headline).foregroundStyle(.primary)
                                Text(t.subtitle).font(.footnote).foregroundStyle(.secondary)
                                Text(t.days().map(\.title).joined(separator: " → ")).font(.footnote.weight(.medium)).foregroundStyle(Module.gym.tint)
                            }
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("template.\(t.rawValue)")
                    }
                } footer: {
                    Text(footerText)
                }
            }
            .navigationTitle("Ready-made splits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .confirmationDialog(
                question,
                isPresented: asking,
                titleVisibility: .visible,
                presenting: picked
            ) { template in
                Button("Replace current plan", role: .destructive) { onPick(template, true) }
                Button("Add after current days") { onPick(template, false) }
                Button("Cancel", role: .cancel) { picked = nil }
            } message: { _ in
                Text("Past workouts stay in your history either way.")
            }
        }
        .tint(Module.gym.tint)
    }
}

/// One day: its name and exercises.
struct DayEditView: View {
    @Bindable var day: WorkoutDay
    @Environment(\.modelContext) private var context
    @State private var picking = false
    @State private var editing: DaySlot?
    @State private var swapping: DaySlot?
    @State private var guide: Exercise?

    var body: some View {
        List {
            Section("Name") {
                TextField("Day name", text: $day.name)
                    .accessibilityIdentifier("day.name")
            }
            Section {
                ForEach(day.sortedSlots) { slot in
                    let ex = ExerciseLibrary.exercise(slot.exerciseID)
                    HStack(spacing: 12) {
                        if let ex {
                            Button { guide = ex } label: { ExerciseThumb(exercise: ex, size: 56) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Form guide for \(ex.name)")
                                .accessibilityIdentifier("day.guide.\(slot.order)")
                        }
                        Button { editing = slot } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ex?.name ?? "Deleted exercise").foregroundStyle(Color.primary) // plain .primary is the tint in a borderless button
                                    Text(slotLine(slot, ex)).font(.footnote.monospacedDigit()).foregroundStyle(Color.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("day.slot.\(slot.order)")
                    }
                    .swipeActions(edge: .leading) {
                        Button("Swap") { swapping = slot }.tint(.blue)
                    }
                }
                .onMove(perform: move)
                .onDelete(perform: delete)
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("day.add")
            } header: {
                Text("Exercises")
            } footer: {
                Text("Tap a photo for how to do it, tap an exercise to change its sets, reps and rest. Swipe right to swap it, left to remove it.")
            }
        }
        .navigationTitle(day.name.isEmpty ? "Day" : day.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $guide) { ExerciseDetailView(exercise: $0) }
        .toolbar { EditButton() }
        .tint(Module.gym.tint)
        .onDisappear { try? context.save() }
        .sheet(isPresented: $picking) {
            NavigationStack {
                LibraryView(onPick: { ex in
                    add(ex)
                    picking = false
                }, onCancel: {
                    picking = false
                })
            }
        }
        .sheet(item: $swapping) { slot in
            NavigationStack {
                LibraryView(onPick: { ex in
                    // Another way of counting (reps, seconds, minutes): its own sets and reps, not the old ones.
                    if ex.measure != ExerciseLibrary.exercise(slot.exerciseID)?.measure {
                        let p = ex.measure.defaultPrescription
                        slot.sets = p.sets
                        slot.low = p.low
                        slot.high = p.high
                    }
                    slot.exerciseID = ex.id
                    try? context.save()
                    swapping = nil
                }, onCancel: {
                    swapping = nil
                })
            }
        }
        .sheet(item: $editing) { slot in
            SlotEditSheet(slot: slot)
                .presentationDetents([.large])
        }
    }

    private func slotLine(_ slot: DaySlot, _ ex: Exercise?) -> String {
        let unit = ex?.measure.unit ?? "reps"
        let p = slot.prescription
        let range = p.low == p.high ? "\(p.low)" : "\(p.low)–\(p.high)"
        return "\(p.sets) × \(range) \(unit) · rest \(RestFormat.short(slot.restSeconds))"
    }

    private func add(_ ex: Exercise) {
        let order = (day.slots.map(\.order).max() ?? -1) + 1
        day.slots.append(DaySlot(exerciseID: ex.id, order: order, prescription: ex.measure.defaultPrescription, restSeconds: GymPlan.defaultRest))
        try? context.save()
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var list = day.sortedSlots
        list.move(fromOffsets: from, toOffset: to)
        for (i, s) in list.enumerated() { s.order = i }
        try? context.save()
    }

    private func delete(_ offsets: IndexSet) {
        let list = day.sortedSlots
        for i in offsets { context.delete(list[i]) }
        try? context.save()
    }
}

/// Sets, rep range and rest for one exercise in a day.
struct SlotEditSheet: View {
    @Bindable var slot: DaySlot
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    private var ex: Exercise? { ExerciseLibrary.exercise(slot.exerciseID) }
    private var unit: String { ex?.measure.unit ?? "reps" }
    private var step: Int { ex?.measure == .seconds ? 5 : 1 }
    @State private var guide: Exercise?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Group {
                if context.still(slot) != nil {
                    form
                } else {
                    Color.clear
                        .onAppear {
                            if guide == nil { dismiss() }
                        }
                }
            }
            .navigationDestination(item: $guide) { ExerciseDetailView(exercise: $0) }
        }
        .tint(Module.gym.tint)
        .onChange(of: guide) {
            if guide == nil, context.still(slot) == nil { dismiss() }
        }
    }

    private var form: some View {
        Form {
            if let ex {
                // The movement itself, big enough to recognise; tap for the full form guide.
                Section {
                    Button { guide = ex } label: {
                        ExerciseMotion(exercise: ex)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("slot.photo")
                }
            }
            Section {
                Stepper("Sets: \(slot.sets)", value: $slot.sets, in: 1...10)
                    .accessibilityIdentifier("slot.sets")
                Stepper("From \(slot.low) \(unit)", value: Binding(get: { slot.low }, set: { slot.low = $0; if slot.high < $0 { slot.high = $0 } }),
                        in: 1...600, step: step)
                Stepper("Up to \(slot.high) \(unit)", value: Binding(get: { slot.high }, set: { slot.high = max($0, slot.low) }),
                        in: 1...600, step: step)
            } footer: {
                Text(ex?.measure == .weightReps
                     ? "Ironloop adds \(unit) inside this range first, then raises the weight once you hit the top on every set."
                     : "Ironloop adds \(unit) inside this range as you get stronger.")
            }
            Section {
                Picker("Rest after each set", selection: $slot.restSeconds) {
                    ForEach(RestFormat.choices, id: \.self) { Text(RestFormat.short($0)).tag($0) }
                }
            }
        }
        .navigationTitle(ex?.name ?? "Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { save() }
                    .fontWeight(.semibold)
                    .shortcut(.save, when: guide == nil)
            }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        if context.still(slot) != nil { try? context.save() }
        dismiss()
    }
}

enum RestFormat {
    static let choices = [30, 45, 60, 75, 90, 120, 150, 180, 240, 300]

    static func short(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let m = seconds / 60, s = seconds % 60
        return s == 0 ? "\(m) min" : "\(m):\(String(format: "%02d", s))"
    }
}
