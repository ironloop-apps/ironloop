import SwiftData
import SwiftUI

/// Your plan: the days you rotate through. Everything here is editable.
struct PlanView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @State private var confirmTemplate = false

    var body: some View {
        List {
            if days.isEmpty {
                ContentUnavailableView {
                    Label("No plan yet", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Add a day and fill it with exercises, or start from the beginner full-body plan.")
                } actions: {
                    Button("Use the beginner plan") { GymSeed.addBeginnerPlan(context) }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                }
            } else {
                Section {
                    ForEach(days) { day in
                        NavigationLink { DayEditView(day: day) } label: {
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
            Section {
                Button { addDay() } label: { Label("Add a day", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("plan.addDay")
                if !days.isEmpty {
                    Button { confirmTemplate = true } label: { Label("Add the beginner A/B days", systemImage: "square.stack.3d.up") }
                }
            }
        }
        .navigationTitle("Plan")
        .toolbar { if !days.isEmpty { EditButton() } }
        .tint(Module.gym.tint)
        .confirmationDialog("Add the beginner days?", isPresented: $confirmTemplate, titleVisibility: .visible) {
            Button("Add Full body A and B") { GymSeed.addBeginnerPlan(context) }
        } message: {
            Text("They're added after your current days. Nothing is removed.")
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

/// One day: its name and exercises.
struct DayEditView: View {
    @Bindable var day: WorkoutDay
    @Environment(\.modelContext) private var context
    @State private var picking = false
    @State private var editing: DaySlot?
    @State private var swapping: DaySlot?

    var body: some View {
        List {
            Section("Name") {
                TextField("Day name", text: $day.name)
                    .accessibilityIdentifier("day.name")
            }
            Section {
                ForEach(day.sortedSlots) { slot in
                    let ex = ExerciseLibrary.exercise(slot.exerciseID)
                    Button { editing = slot } label: {
                        HStack(spacing: 12) {
                            if let ex { ExerciseThumb(exercise: ex, size: 56) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex?.name ?? "Deleted exercise").foregroundStyle(.primary)
                                Text(slotLine(slot, ex)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading) {
                        Button("Swap") { swapping = slot }.tint(.blue)
                    }
                    .accessibilityIdentifier("day.slot.\(slot.order)")
                }
                .onMove(perform: move)
                .onDelete(perform: delete)
                Button { picking = true } label: { Label("Add exercise", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("day.add")
            } header: {
                Text("Exercises")
            } footer: {
                Text("Tap an exercise to change its sets, reps and rest. Swipe right to swap it, left to remove it.")
            }
        }
        .navigationTitle(day.name.isEmpty ? "Day" : day.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .tint(Module.gym.tint)
        .onDisappear { try? context.save() }
        .sheet(isPresented: $picking) {
            NavigationStack {
                LibraryView { ex in
                    add(ex)
                    picking = false
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picking = false } } }
            }
        }
        .sheet(item: $swapping) { slot in
            NavigationStack {
                LibraryView { ex in
                    slot.exerciseID = ex.id
                    try? context.save()
                    swapping = nil
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { swapping = nil } } }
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
    @State private var showGuide = false

    var body: some View {
        NavigationStack {
            Form {
                if let ex {
                    // The movement itself, big enough to recognise; tap for the full form guide.
                    Section {
                        Button { showGuide = true } label: {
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
                    Text("Ironloop adds \(unit) inside this range first, then raises the weight once you hit the top on every set.")
                }
                Section {
                    Picker("Rest after each set", selection: $slot.restSeconds) {
                        ForEach(RestFormat.choices, id: \.self) { Text(RestFormat.short($0)).tag($0) }
                    }
                }
            }
            .navigationTitle(ex?.name ?? "Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showGuide) {
                if let ex { ExerciseDetailView(exercise: ex) }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        try? context.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(Module.gym.tint)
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
