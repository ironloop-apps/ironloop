import SwiftUI

/// Pick the muscles you want to train and how long you have; get a workout you can
/// reshuffle, tweak one exercise at a time, then start or keep as a plan day.
struct FocusWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let history: GymHistory
    /// From the Plan screen: the only action is saving the day.
    var saveOnly = false
    /// Muscles ticked when the sheet opens, e.g. the ones suggested from your log.
    var initialAreas: Set<FocusArea> = []
    /// Shown under the muscles while they're still the ones given.
    var note: String?
    var onStart: (ProgramDay) -> Void = { _ in }
    let onSave: (ProgramDay) -> Void

    @State private var areas: Set<FocusArea>
    @AppStorage("gym.focus.minutes") private var minutes = 60
    @State private var seed: UInt64?
    @State private var day: ProgramDay?
    @State private var saved = false
    @State private var saving = false
    @State private var guide: Exercise?
    /// When each muscle was last trained, worked out once when the sheet opens.
    @State private var status: [FocusArea: GymCoach.AreaStatus]

    init(history: GymHistory, saveOnly: Bool = false, initialAreas: Set<FocusArea> = [], note: String? = nil,
         onStart: @escaping (ProgramDay) -> Void = { _ in }, onSave: @escaping (ProgramDay) -> Void) {
        self.history = history
        self.saveOnly = saveOnly
        self.initialAreas = initialAreas
        self.note = note
        self.onStart = onStart
        self.onSave = onSave
        // Set up front, so the sheet opens with the suggestion already built.
        _areas = State(initialValue: initialAreas)
        _status = State(initialValue: GymCoach.status(history.done, now: .now))
    }

    private let tint = Module.gym.tint

    private var familiar: [String: Int] {
        FocusWorkout.familiarity(history.sessions.map { $0.sets.filter(\.done).map(\.exerciseID) })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Three beside each other would cut the names at the largest text sizes.
                    let areas = FocusArea.allCases, across = typeSize >= .accessibility3 ? 1 : typeSize.isAccessibilitySize ? 2 : 3
                    Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                        ForEach(Array(stride(from: 0, to: areas.count, by: across)), id: \.self) { start in
                            GridRow {
                                ForEach(Array(areas[start..<min(start + across, areas.count)])) { area in
                                    areaChip(area)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("What do you want to train?")
                } footer: {
                    if let note, !initialAreas.isEmpty, areas == initialAreas {
                        Label(note, systemImage: "sparkles")
                            .accessibilityIdentifier("focus.note")
                    }
                }
                Section {
                    Picker("Time", selection: $minutes) {
                        ForEach(FocusWorkout.lengths, id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("focus.minutes")
                } header: {
                    Text("Time you have")
                }
                if let day, !day.slots.isEmpty {
                    Section {
                        ForEach(Array(day.slots.enumerated()), id: \.element.exerciseID) { i, slot in
                            row(slot, at: i)
                        }
                        .onDelete { idx in
                            self.day = ProgramDay(id: day.id, title: day.title, slots: day.slots.enumerated().filter { !idx.contains($0.offset) }.map(\.element))
                        }
                        Button {
                            withAnimation(.snappy) { seed = UInt64.random(in: 1...UInt64.max) }
                        } label: {
                            Label("Shuffle all", systemImage: "shuffle")
                        }
                        .accessibilityIdentifier("focus.shuffle")
                        if !saveOnly {
                            Button { save(keepOpen: true) } label: {
                                Label(saved ? "Added to your plan" : "Also keep it as a plan day", systemImage: saved ? "checkmark" : "plus")
                            }
                            .disabled(saved)
                            .accessibilityIdentifier("focus.addToPlan")
                        }
                    } header: {
                        Text("\(day.slots.count) exercises · about \(GymPlan.estimatedMinutes(day)) min")
                    } footer: {
                        Text("Tap a photo for how to do it, ↻ to swap one exercise, swipe to remove it. Ones you've done before come up more, so your weights carry on.")
                    }
                }
            }
            .navigationTitle(saveOnly ? "New day" : "Build a workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .shortcut(.cancelAction, when: guide == nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saveOnly {
                        Button("Add to plan") { save() }
                            .fontWeight(.semibold)
                            .disabled(day?.slots.isEmpty ?? true)
                            .shortcut(.save, when: guide == nil)
                            .accessibilityIdentifier("focus.save")
                    } else {
                        Button("Start") {
                            guard let day, !saving else { return }
                            saving = true
                            onStart(day)
                        }
                        .fontWeight(.semibold)
                        .disabled(day?.slots.isEmpty ?? true)
                        .shortcut(.save, when: guide == nil)
                        .accessibilityIdentifier("focus.start")
                    }
                }
            }
            .navigationDestination(item: $guide) { ExerciseDetailView(exercise: $0) }
            .onChange(of: areas, initial: true) { rebuild() }
            .onChange(of: minutes) { rebuild() }
            .onChange(of: seed) { rebuild() }
        }
        .tint(tint)
    }

    private func areaChip(_ area: FocusArea) -> some View {
        let on = areas.contains(area)
        return Button {
            withAnimation(.snappy) {
                if on { areas.remove(area) } else { areas.insert(area) }
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: area.symbol).font(.title3)
                Text(area.title).font(.subheadline.weight(.semibold))
                // When you last trained it, so a rested muscle is easy to spot.
                Text(caption(area))
                    .font(.caption2)
                    .opacity(0.75)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("focus.area.\(area.rawValue)")
    }

    private func caption(_ area: FocusArea) -> String {
        GymCoach.lastTrainedText(status[area]?.lastWorked, now: .now) ?? "Not yet"
    }

    private func row(_ slot: ProgramDay.Slot, at i: Int) -> some View {
        let ex = ExerciseLibrary.exercise(slot.exerciseID)
        return HStack(spacing: 12) {
            if let ex {
                // Same as the workout and plan rows: the photo opens the form guide.
                Button { guide = ex } label: { ExerciseThumb(exercise: ex, size: 56) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Form guide for \(ex.name)")
                    .accessibilityIdentifier("focus.guide.\(i)")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(ex?.name ?? slot.exerciseID).font(.body.weight(.medium))
                Text("\(slot.prescription.label) \(ex?.measure.unit ?? "reps") · rest \(RestFormat.short(slot.restSeconds))")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                guard let day else { return }
                withAnimation(.snappy) { self.day = FocusWorkout.swap(day, at: i, familiar: familiar, seed: UInt64.random(in: 1...UInt64.max)) }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Swap \(ex?.name ?? "exercise")")
            .accessibilityIdentifier("focus.swap.\(i)")
        }
    }

    private func rebuild() {
        saved = false
        day = areas.isEmpty ? nil : FocusWorkout.build(areas, minutes: minutes, familiar: familiar, seed: seed)
    }

    private func save(keepOpen: Bool = false) {
        guard let day else { return }
        if !keepOpen {
            guard !saving else { return }
            saving = true
        }
        onSave(day)
        saved = true
        if !keepOpen { dismiss() }
    }
}
