import SwiftData
import SwiftUI

enum GoalKind: String, Codable, CaseIterable, Identifiable {
    /// Lift a target weight on an exercise (from Gym history).
    case lift
    /// Complete a number of workouts.
    case workouts
    /// Reach a streak on a habit.
    case streak
    /// Anything else, progress entered by hand.
    case manual
    /// Reach a body weight (from Body readings). `current` holds the starting weight.
    case weight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lift: "Lift a weight"
        case .workouts: "Workouts done"
        case .streak: "Habit streak"
        case .manual: "Custom"
        case .weight: "Body weight"
        }
    }

    var symbol: String {
        switch self {
        case .lift: "dumbbell.fill"
        case .workouts: "figure.strengthtraining.traditional"
        case .streak: "flame.fill"
        case .manual: "flag.fill"
        case .weight: "scalemass.fill"
        }
    }
}

@Model
final class Goal {
    var id: UUID = UUID()
    var title: String = ""
    var kindRaw: String = GoalKind.manual.rawValue
    var target: Double = 1
    /// Manual goals: current value.
    var current: Double = 0
    var unit: String = ""
    /// Lift goals: exercise id. Streak goals: habit id string.
    var ref: String = ""
    var deadline: Date?
    var createdAt: Date = Date()
    var completedAt: Date?

    init(title: String, kind: GoalKind, target: Double) {
        self.title = title
        self.kindRaw = kind.rawValue
        self.target = target
    }

    var kind: GoalKind { GoalKind(rawValue: kindRaw) ?? .manual }

    /// The title as shown. Lift targets are stored in kg and shown in your gym unit, so
    /// switching kg/lb in Settings changes "Bench 20 kg" to "Bench 45 lb" too.
    var shownTitle: String {
        guard kind == .lift else { return title }
        let name = ExerciseLibrary.exercise(ref)?.name ?? "Lift"
        return "\(name) \(WeightUnit.current.format(target))"
    }
}

/// Computes a goal's current value from the other modules' data.
struct GoalProgress {
    let sessions: [WorkoutSession]
    let habits: [Habit]
    let checks: [HabitCheck]
    var body: [BodyReading] = []

    /// Most recent weight from Body, if any.
    var latestWeight: Double? { body.filter { $0.kind == .weight }.max { $0.date < $1.date }?.value }

    func value(_ g: Goal) -> Double {
        switch g.kind {
        case .weight:
            return latestWeight ?? g.current
        case .manual:
            return g.current
        case .lift:
            return GymHistory(sessions).bestWeight(of: g.ref) ?? 0
        case .workouts:
            return Double(GymHistory(sessions).sessions.filter { $0.startedAt >= g.createdAt }.count)
        case .streak:
            guard let habit = habits.first(where: { $0.id.uuidString == g.ref }) else { return 0 }
            let done = Set(checks.filter { $0.habitID == habit.id }.map(\.day))
            return Double(HabitLogic.streak(done: done, weekdays: habit.weekdays, created: habit.createdAt))
        }
    }

    func fraction(_ g: Goal) -> Double { fraction(g, value: g.kind == .weight ? 0 : value(g)) }

    /// Whether `breakdown` has something to show, without working it out.
    func hasBreakdown(_ g: Goal) -> Bool {
        switch g.kind {
        case .manual: false
        case .streak: habits.contains { $0.id.uuidString == g.ref }
        default: true
        }
    }

    /// `value`: what `value(g)` gave, for whoever has it already.
    func fraction(_ g: Goal, value v: Double) -> Double {
        if g.kind == .weight {
            // Set before any weight was logged: start from the first one logged after.
            let start = g.current > 0 ? g.current
                : body.filter { $0.kind == .weight && $0.date >= g.createdAt }.min { $0.date < $1.date }?.value
            guard let start, let now = latestWeight else { return 0 }
            return Self.weightFraction(start: start, now: now, target: g.target)
        }
        guard g.target > 0 else { return 0 }
        return min(1, max(0, v / g.target))
    }
}

extension GoalProgress {
    /// Share of the way from the starting weight to the target, losing or gaining.
    static func weightFraction(start: Double, now: Double, target: Double) -> Double {
        let span = target - start
        guard abs(span) > 0.05 else { return abs(now - target) <= 0.05 ? 1 : 0 }
        return min(1, max(0, (now - start) / span))
    }
}

extension GoalProgress {
    /// What a goal's progress is made of. Nil for hand-tracked goals: only their total is kept.
    func breakdown(_ g: Goal) -> Breakdown? {
        func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        let percent = "\(Int((fraction(g) * 100).rounded()))%"
        switch g.kind {
        case .manual:
            return nil
        case .lift:
            let unit = WeightUnit.current
            let past = GymHistory(sessions).history(of: g.ref)
            let best = value(g)
            // The first time you lifted it is the one that counts.
            let bestDate = past.last { $0.sets.contains { $0.weight == best } }?.date
            let rows = past.compactMap { h -> Breakdown.Row? in
                guard let top = h.sets.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) else { return nil }
                let isBest = h.date == bestDate
                return .init(title: day(h.date), detail: "\(top.reps) reps" + (isBest ? " · your best" : ""),
                             value: top.weight, shown: unit.format(top.weight))
            }
            var section = Breakdown.Section(title: "Heaviest set each workout", rows: rows)
            if rows.isEmpty { section.detail = "Not done in a workout yet." }
            return Breakdown(title: g.shownTitle, total: "\(unit.format(best)) of \(unit.format(g.target))", sections: [section],
                             notes: ["\(percent) is your heaviest set ever, as a share of the target."])
        case .workouts:
            let counted = GymHistory(sessions).sessions.filter { $0.startedAt >= g.createdAt }
            let rows = counted.map { s in
                Breakdown.Row(title: s.title.isEmpty ? "Workout" : s.title, detail: day(s.startedAt), value: nil,
                              shown: "\(s.sets.filter(\.done).count) sets")
            }
            var section = Breakdown.Section(title: "Workouts", rows: rows)
            if rows.isEmpty { section.detail = "None finished yet." }
            let n = Int(safe: g.target)
            return Breakdown(title: g.shownTitle, total: "\(counted.count) of \(n) workout\(n == 1 ? "" : "s")", sections: [section],
                             notes: ["Counts workouts finished since you set this goal on \(day(g.createdAt))."])
        case .streak:
            guard let habit = habits.first(where: { $0.id.uuidString == g.ref }) else { return nil }
            var b = HabitLogic.breakdown(name: habit.name, done: Set(checks.filter { $0.habitID == habit.id }.map(\.day)),
                                         weekdays: habit.weekdays, created: habit.createdAt)
            b.total = "\(Int(safe: value(g))) of \(Int(safe: g.target)) days"
            return b
        case .weight:
            func kg(_ v: Double) -> String { "\(BodyLogic.display(.weight, value: v, value2: nil)) kg" }
            let readings = body.filter { $0.kind == .weight }.sorted { $0.date > $1.date }
            let since = readings.filter { $0.date >= g.createdAt }
            var facts: [Breakdown.Row] = []
            if let start = g.current > 0 ? g.current : since.last?.value { facts.append(.init(title: "Start", value: nil, shown: kg(start))) }
            if let now = latestWeight { facts.append(.init(title: "Now", value: nil, shown: kg(now))) }
            facts.append(.init(title: "Target", value: nil, shown: kg(g.target)))
            var log = Breakdown.Section(title: "Weights since you set it", rows: since.map {
                .init(title: day($0.date), detail: $0.note == BodyLogic.healthNote ? $0.note : "", value: nil, shown: kg($0.value))
            })
            if since.isEmpty { log.detail = "None logged since then." }
            return Breakdown(title: g.shownTitle, total: "\(percent) of the way", sections: [.init(title: "Progress", rows: facts), log],
                             notes: ["\(percent) is how far you've moved from the start towards the target."])
        }
    }
}

extension GoalProgress {
    /// Also run whenever the app opens: a streak reached and then broken before you looked at
    /// Goals was still reached.
    @MainActor
    static func markCompleted(_ context: ModelContext) {
        let open = ((try? context.fetch(FetchDescriptor<Goal>())) ?? []).filter { $0.completedAt == nil }
        guard !open.isEmpty else { return }
        let progress = GoalProgress(sessions: (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [],
                                    habits: (try? context.fetch(FetchDescriptor<Habit>())) ?? [],
                                    checks: HabitCheck.standing(context: context),
                                    body: (try? context.fetch(FetchDescriptor<BodyReading>())) ?? [])
        let reached = open.filter { progress.fraction($0) >= 1 }
        guard !reached.isEmpty else { return }
        for g in reached { g.completedAt = .now }
        try? context.save()
    }
}

struct GoalsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Goal.createdAt) private var goals: [Goal]
    @Query private var sessions: [WorkoutSession]
    @Query private var habits: [Habit]
    @Query private var checks: [HabitCheck]
    @Query private var undos: [HabitUndo]
    @Query private var bodyReadings: [BodyReading]
    @State private var adding = false
    @State private var editing: Goal?
    @State private var addingTo: Goal?
    @State private var amount = ""
    @State private var isFront = false

    private let tint = Module.goals.tint
    private var progress: GoalProgress { GoalProgress(sessions: sessions, habits: habits, checks: HabitCheck.standing(checks, undos), body: bodyReadings) }

    var body: some View {
        let _ = DayClock.shared.now
        // Once per redraw: it reads every set of every workout.
        let progress = progress
        ScrollView {
            VStack(spacing: 14) {
                if goals.isEmpty {
                    emptyState
                } else {
                    if !active.isEmpty {
                        SideBySide(spacing: 14) {
                            ForEach(active) { g in
                                let value = progress.value(g)
                                GoalCard(goal: g, value: value, fraction: progress.fraction(g, value: value),
                                         breakdown: progress.hasBreakdown(g) ? { progress.breakdown(g) } : nil,
                                         onAdd: g.kind == .manual ? { amount = ""; addingTo = g } : nil)
                                    .contentShape(Rectangle())
                                    .onTapGesture { editing = g }
                                    .accessibilityAddTraits(.isButton)
                            }
                        }
                    }
                    if !done.isEmpty { doneList }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Goals")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add goal")
                    .accessibilityIdentifier("goals.add")
            }
        }
        .sheet(isPresented: $adding) { GoalEditView(goal: nil) }
        .sheet(item: $editing) { GoalEditView(goal: $0) }
        .alert(addingTo.map { "Add to \($0.shownTitle)" } ?? "", isPresented: Binding(get: { addingTo != nil }, set: { if !$0 { addingTo = nil } })) {
            TextField(addingTo.map { GoalCard.isMoney($0.unit) ? "\($0.unit) to add" : ($0.unit.isEmpty ? "How much" : "How many \($0.unit)") } ?? "",
                      text: $amount)
                .keyboardType(.decimalPad)
            Button("Add") {
                if let g = addingTo, let v = NumberText.parse(amount), v != 0 {
                    g.current += v
                    try? context.save()
                    markCompleted()
                }
                addingTo = nil
            }
            Button("Cancel", role: .cancel) { addingTo = nil }
        } message: {
            if let g = addingTo { Text("Now at \(GoalCard.amount(g.current, unit: g.unit)) of \(GoalCard.amount(g.target, unit: g.unit)).") }
        }
        .onAppear {
            if CloudSync.caughtUp { markCompleted() }
            isFront = true
        }
        .onDisappear { isFront = false }
        .onChange(of: goals.map { [$0.target, $0.current] }) { markCompleted() }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && editing == nil && addingTo == nil
                ? CommandAction(title: "New goal") { adding = true }
                : nil
        )
    }

    private var active: [Goal] { goals.filter { $0.completedAt == nil } }
    private var done: [Goal] { goals.filter { $0.completedAt != nil }.sorted { $0.completedAt! > $1.completedAt! } }

    /// Goals that reached their target move to Done by themselves, and stay there.
    private func markCompleted() { GoalProgress.markCompleted(context) }

    private var doneList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Done").font(.title3.bold()).padding(.leading, 4).padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(done) { g in
                    Button { editing = g } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.seal.fill").font(.title3).foregroundStyle(.green)
                            Text(g.shownTitle).foregroundStyle(.primary).lineLimit(1)
                            Spacer()
                            if let at = g.completedAt {
                                Text(at, format: .dateTime.day().month(.abbreviated).year()).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if g.id != done.last?.id { Divider().padding(.leading, 50) }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .accessibilityIdentifier("goals.done")
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.goals.symbol, tint: tint, size: 72)
            Text("Set a goal").font(.title2.bold())
            Text("Bench \(WeightUnit.current == .lb ? "100 lb" : "40 kg"), 30 workouts, a 21-day streak — progress fills in by itself from Gym and Habits. Anything else you can update by hand.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add a goal").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.top, 60)
    }
}

private struct GoalCard: View {
    let goal: Goal
    let value: Double
    let fraction: Double
    /// Where the percentage comes from; nil when it's entered by hand.
    var breakdown: (() -> Breakdown?)?
    /// Hand-tracked goals: add progress without opening the form.
    var onAdd: (() -> Void)?

    private var tint: Color { Module.goals.tint }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let _ = DayClock.shared.now
        let big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        VStack(alignment: .leading, spacing: 14) {
            layout {
                IconBadge(symbol: goal.kind.symbol, tint: fraction >= 1 ? .green : .orange, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(goal.shownTitle).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(big ? 3 : 1).minimumScaleFactor(0.85)
                    if let deadline = goal.deadline, fraction < 1 {
                        let days = CountdownLogic.days(to: deadline)
                        Text(days >= 0 ? (days == 0 ? "Due today" : "\(DueText.span(days: days)) left") : "Past deadline")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(days >= 0 ? Color.secondary : Color.red)
                    }
                }
                if !big { Spacer() }
                if let breakdown {
                    BreakdownButton(make: breakdown, tint: tint, id: "goal.breakdown.\(goal.title)") {
                        HStack(spacing: 5) {
                            percent
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                } else {
                    percent
                }
                if let onAdd {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .font(.headline)
                            .frame(width: 38, height: 38)
                            .background(tint.opacity(0.15), in: Circle())
                            .foregroundStyle(tint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add progress")
                    .accessibilityIdentifier("goal.add.\(goal.title)")
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule()
                        .fill(LinearGradient(colors: fraction >= 1 ? [.green, .mint] : [.orange, tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(10, geo.size.width * fraction))
                }
            }
            .frame(height: 10)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var percent: some View {
        Text("\(Int((fraction * 100).rounded()))%")
            .font(.title2.bold().monospacedDigit())
            .foregroundStyle(fraction >= 1 ? .green : .primary)
    }

    private var detail: String {
        let v = Self.fmt(value), t = Self.fmt(goal.target)
        var s: String
        switch goal.kind {
        case .lift:
            let u = WeightUnit.current
            s = "\(Self.fmt(u.shown(value))) of \(Self.fmt(u.shown(goal.target))) \(u.label)"
        case .workouts:
            let n = Int(safe: goal.target)
            s = "\(v) of \(t) workout\(n == 1 ? "" : "s")"
        case .streak: s = "\(v) of \(t) days"
        case .weight: s = "\(v) kg now · target \(t) kg"
        case .manual:
            s = Self.isMoney(goal.unit)
                ? "\(Self.amount(value, unit: goal.unit)) of \(Self.amount(goal.target, unit: goal.unit))"
                : "\(Self.grouped(value)) of \(Self.amount(goal.target, unit: goal.unit))"
        }
        return s
    }

    static func isMoney(_ unit: String) -> Bool { ["₹", "$", "€", "£"].contains(unit) }

    /// "₹22,000", "4 books", "3".
    static func amount(_ v: Double, unit: String) -> String {
        if isMoney(unit) { return unit + grouped(v) }
        return grouped(v) + (unit.isEmpty ? "" : " \(unit)")
    }

    /// Indian digit grouping (1,00,000) for whole numbers, one decimal otherwise.
    static func grouped(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(v.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1)).locale(Locale(identifier: "en_IN")))
    }

    static func fmt(_ v: Double) -> String {
        v.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(safe: v))" : String(format: "%.1f", v)
    }
}

struct GoalEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Habit> { !$0.archived }) private var habits: [Habit]
    @Query private var planSlots: [DaySlot]
    @Query private var loggedSets: [LoggedSet]
    @Query(sort: \BodyReading.date, order: .reverse) private var bodyReadings: [BodyReading]
    let goal: Goal?

    private var latestWeight: Double? { bodyReadings.first { $0.kind == .weight }?.value }

    @State private var kind: GoalKind = .lift
    @State private var title = ""
    @State private var target = 40.0
    @State private var current = 0.0
    @State private var unit = ""
    @State private var exerciseID = "db-bench-press"
    @State private var habitID = ""
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?
    private let liftUnit = WeightUnit.current

    private struct Snapshot: Equatable {
        let kind: GoalKind
        let title: String
        let target: Double
        let current: Double
        let unit: String
        let exerciseID: String
        let habitID: String
        let hasDeadline: Bool
        let deadlineDay: Date?
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            kind: kind,
            title: title,
            target: target,
            current: current,
            unit: unit,
            exerciseID: exerciseID,
            habitID: habitID,
            hasDeadline: hasDeadline,
            deadlineDay: hasDeadline ? Calendar.current.startOfDay(for: deadline) : nil
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    /// The target in kg, as stored: lift targets are edited in your gym unit.
    private var targetKg: Double { kind == .lift ? liftUnit.kg(target) : target }

    /// Guided exercises plus anything in your plan, your own, or already logged; not all 880.
    private var liftable: [Exercise] {
        var ids = ExerciseLibrary.guided.map(\.id)
        let extra = planSlots.map(\.exerciseID) + ExerciseLibrary.custom.keys.sorted() + loggedSets.map(\.exerciseID) + [exerciseID]
        for id in extra where !ids.contains(id) { ids.append(id) }
        return ids.compactMap(ExerciseLibrary.exercise).filter { $0.measure == .weightReps }
    }

    var body: some View {
        NavigationStack {
            Form {
                if goal == nil {
                    Section {
                        Picker("Type", selection: $kind) {
                            ForEach(GoalKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                    }
                }
                Section {
                    switch kind {
                    case .lift:
                        Picker("Exercise", selection: $exerciseID) {
                            ForEach(liftable) { Text($0.name).tag($0.id) }
                        }
                        // Typed in your gym unit; stored in kg on save.
                        Stepper("Target: \(GoalCard.fmt(target)) \(liftUnit.label)", value: $target,
                                in: liftUnit == .lb ? 5...700 : 1...300, step: liftUnit.defaultStep)
                    case .workouts:
                        let n = Int(safe: target)
                        Stepper("Target: \(n) workout\(n == 1 ? "" : "s")", value: $target, in: 1...365, step: 1)
                    case .streak:
                        Picker("Habit", selection: $habitID) {
                            Text("Choose…").tag("")
                            ForEach(habits) { Text($0.name).tag($0.id.uuidString) }
                        }
                        Stepper("Target: \(Int(safe: target)) days", value: $target, in: 2...365, step: 1)
                    case .weight:
                        Stepper("Target: \(GoalCard.fmt(target)) kg", value: $target, in: 30...200, step: 0.5)
                        if let w = latestWeight {
                            LabeledContent("Now", value: "\(GoalCard.fmt((w * 10).rounded() / 10)) kg")
                        } else {
                            Text("Add a weight in Body and progress fills in from there.").font(.footnote).foregroundStyle(.secondary)
                        }
                    case .manual:
                        TextField("Goal, e.g. Save for a laptop", text: $title)
                        TextField("Unit, e.g. ₹, km, books", text: $unit)
                        HStack {
                            Text("Target")
                            NumberField("Target", value: $target).multilineTextAlignment(.trailing)
                        }
                        HStack {
                            Text("Now at")
                            NumberField("Current", value: $current).multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    if kind != .manual { Text("Progress updates automatically.") }
                }
                Section {
                    Toggle("Deadline", isOn: $hasDeadline)
                    if hasDeadline { DatePicker("By", selection: $deadline, displayedComponents: .date) }
                }
                if goal != nil {
                    Section {
                        Button("Delete goal", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete this goal?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    if let goal { context.delete(goal) }
                                    try? context.save()
                                    dismiss()
                                }
                            }
                    }
                }
            }
            .tint(Module.goals.tint)
            .navigationTitle(goal == nil ? "New goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard, shortcutActive: !confirmDelete) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled((kind == .manual && title.trimmingCharacters(in: .whitespaces).isEmpty) || (kind == .streak && habitID.isEmpty))
                        .shortcut(.save, when: !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("goal.save")
                }
            }
            .onChange(of: kind) { _, k in
                // New goals start on a sensible target for the type.
                guard goal == nil else { return }
                switch k {
                case .weight: target = ((latestWeight ?? 75) - 3).rounded()
                case .lift: target = liftUnit == .lb ? 95 : 40
                case .workouts: target = 30
                case .streak: target = 21
                case .manual: target = 1
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let goal {
                    kind = goal.kind
                    title = goal.title
                    target = goal.kind == .lift ? liftUnit.shown(goal.target) : goal.target
                    current = goal.current
                    unit = goal.unit
                    if goal.kind == .lift { exerciseID = goal.ref }
                    if goal.kind == .streak { habitID = goal.ref }
                    hasDeadline = goal.deadline != nil
                    deadline = goal.deadline ?? deadline
                } else {
                    target = liftUnit == .lb ? 95 : 40
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(goal)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if goal != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        // Compared as shown, so editing only the deadline keeps a lift target's exact kg.
        let targetChanged = edits.changed(\.target)
        let target = live ?? {
            let g = Goal(title: "", kind: kind, target: targetKg)
            context.insert(g)
            return g
        }()
        target.kindRaw = kind.rawValue
        // An unchanged lift target keeps its exact kg (shown rounds to the half pound).
        if targetChanged { target.target = targetKg }
        if kind == .weight {
            // Progress is measured from the weight when the goal was set (or its target changed).
            if targetChanged { target.current = latestWeight ?? 0 }
        } else if edits.changed(\.current) {
            // Untouched, it stays what it is now: more may have been added on another device.
            target.current = current
        }
        if edits.changed(\.unit) { target.unit = unit.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.hasDeadline) || edits.changed(\.deadlineDay) { target.deadline = hasDeadline ? deadline : nil }
        // A new target is re-checked on the Goals screen, so a raised one goes back in progress.
        if targetChanged { target.completedAt = nil }
        // The title follows from what is stored now, which another device may have changed meanwhile.
        switch kind {
        case .lift:
            if edits.changed(\.exerciseID) { target.ref = exerciseID }
            target.title = "\(ExerciseLibrary.exercise(target.ref)?.name ?? "Lift") \(liftUnit.format(target.target))"
        case .workouts:
            let n = Int(safe: target.target)
            target.title = "\(n) workout\(n == 1 ? "" : "s")"
        case .streak:
            if edits.changed(\.habitID) { target.ref = habitID }
            let name = habits.first { $0.id.uuidString == target.ref }?.name ?? "Habit"
            target.title = "\(Int(safe: target.target))-day streak: \(name)"
        case .manual:
            if edits.changed(\.title) { target.title = title.trimmingCharacters(in: .whitespaces) }
        case .weight:
            target.title = "Reach \(GoalCard.fmt(target.target)) kg"
        }
        try? context.save()
        dismiss()
    }
}
