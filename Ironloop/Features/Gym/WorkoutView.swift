import ActivityKit
import SwiftData
import SwiftUI
import UserNotifications

/// Shared rest timer state so the workout screen and Lock Screen / Dynamic Island intents
/// read and mutate the same timer and keep the local notification in sync.
@MainActor
@Observable
final class RestTimer {
    static let shared = RestTimer()

    private static let restKey = "gym.rest"
    private static let metaKey = "gym.rest.meta"

    private struct Meta: Codable {
        var sessionID: String
        var workout: String
        var next: String
        /// Missing in one from before it was kept.
        var after: UUID?
    }

    private(set) var sessionID: UUID?
    private(set) var ends: Date?
    private(set) var workoutTitle: String = "Workout"
    private(set) var nextLabel: String = "Next set"
    /// The set whose tick began it. Kept with the rest, which outlives the screen.
    private var after: UUID?

    private init() {
        loadFromDefaults()
    }

    func ends(for sessionID: UUID) -> Date? {
        guard self.sessionID == sessionID else { return nil }
        return ends
    }

    func resume(for sessionID: UUID) {
        if self.sessionID == sessionID, let ends, ends > .now { return }
        loadFromDefaults()
        if self.sessionID == sessionID, let ends, ends <= .now {
            clear(for: sessionID)
        }
    }

    func start(for sessionID: UUID, until end: Date, workout: String, next: String, after set: UUID?) {
        self.sessionID = sessionID
        self.ends = end
        self.after = set
        self.workoutTitle = workout
        self.nextLabel = next
        persist()
        RestNotifier.schedule(at: end)
        RestLive.start(ends: end, workout: workout, next: next)
    }

    func adjust(for sessionID: UUID, by seconds: Int) {
        guard self.sessionID == sessionID,
              let newEnd = RestTimerLogic.adjusted(end: ends, by: seconds, now: .now) else { return }
        start(for: sessionID, until: newEnd, workout: workoutTitle, next: nextLabel, after: after)
    }

    /// From the Lock Screen, where iOS may have started the app only for this: it is all done when this returns.
    func addTimeFromIntent(seconds: Int) async {
        if ends == nil { loadFromDefaults() }
        let liveActivity = RestLive.running
        let currentEnd = ends ?? liveActivity?.content.state.ends
        guard let newEnd = RestTimerLogic.adjusted(end: currentEnd, by: seconds, now: .now) else { return }
        let workout = liveActivity?.attributes.workout ?? workoutTitle
        let next = liveActivity?.content.state.next ?? nextLabel
        self.ends = newEnd
        self.workoutTitle = workout
        self.nextLabel = next
        persist()
        RestNotifier.schedule(at: newEnd)
        RestLive.start(ends: newEnd, workout: workout, next: next)
        await settle()
    }

    func skipFromIntent() async {
        clear()
        await settle()
    }

    private func settle() async {
        await PendingReminders.settle()
        await RestLive.settle()
    }

    /// The rest of this workout is over. Saving an earlier one leaves the rest of the one going on alone.
    func clear(for sessionID: UUID) {
        guard self.sessionID == nil || self.sessionID == sessionID else { return }
        clear()
    }

    /// These sets aren't done after all: the rest that one of them began goes with it, and its alert.
    func taken(back sets: [UUID], for sessionID: UUID) {
        guard let after, sets.contains(after) else { return }
        clear(for: sessionID)
    }

    private func clear() {
        ends = nil
        sessionID = nil
        after = nil
        UserDefaults.standard.removeObject(forKey: Self.restKey)
        UserDefaults.standard.removeObject(forKey: Self.metaKey)
        RestNotifier.cancel()
    }

    private func loadFromDefaults() {
        guard let dict = UserDefaults.standard.dictionary(forKey: Self.restKey) as? [String: Date],
              let (key, date) = dict.first,
              let id = UUID(uuidString: key) else {
            sessionID = nil
            ends = nil
            after = nil
            return
        }
        sessionID = id
        ends = date
        after = nil
        if let data = UserDefaults.standard.data(forKey: Self.metaKey),
           let meta = try? JSONDecoder().decode(Meta.self, from: data),
           meta.sessionID == key {
            workoutTitle = meta.workout
            nextLabel = meta.next
            after = meta.after
        }
    }

    private func persist() {
        guard let sessionID, let ends else {
            UserDefaults.standard.removeObject(forKey: Self.restKey)
            UserDefaults.standard.removeObject(forKey: Self.metaKey)
            return
        }
        let key = sessionID.uuidString
        UserDefaults.standard.set([key: ends], forKey: Self.restKey)
        let meta = Meta(sessionID: key, workout: workoutTitle, next: nextLabel, after: after)
        if let data = try? JSONEncoder().encode(meta) {
            UserDefaults.standard.set(data, forKey: Self.metaKey)
        }
    }
}

/// The exercises put off in each workout still going on, on this device.
@MainActor
@Observable
final class PutOffExercises {
    static let shared = PutOffExercises()
    private static let key = "gym.putOff"

    private var all: [String: [String]]

    private init() {
        all = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
    }

    func ids(of session: UUID) -> [String] { all[session.uuidString] ?? [] }

    func set(_ ids: [String], of session: UUID) {
        guard ids != self.ids(of: session) else { return }
        all[session.uuidString] = ids.isEmpty ? nil : ids
        if all.isEmpty { UserDefaults.standard.removeObject(forKey: Self.key) } else { UserDefaults.standard.set(all, forKey: Self.key) }
    }
}

/// Logs a session set by set, with a rest timer after each completed set. Exercises and sets
/// can be added, swapped or removed while you train.
struct WorkoutView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var session: WorkoutSession
    let history: GymHistory
    /// Set when logging a workout done earlier: no rest timer, and saving moves it to that
    /// date. Until then it stays dated now, so the stale-workout tidy never sweeps it away.
    var past: PastLog? = nil
    private var isPast: Bool { past != nil }
    /// A finished workout opened from history: changes save as you make them.
    private var isEditing: Bool { session.isFinished }
    /// Logging after the fact (past or editing): no rest timer, no finish prompt.
    private var isAfterTheFact: Bool { isPast || isEditing }

    struct PastLog: Equatable {
        let start: Date
        let duration: TimeInterval
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var phase
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    private var restTimer: RestTimer { .shared }
    private var putOff: PutOffExercises { .shared }
    private var restEnds: Date? { restTimer.ends(for: session.id) }
    @State private var guide: Exercise?
    @ObservedObject private var modals = ModalState.shared
    @State private var confirmFinishToolbar = false
    @State private var alertFinish = false
    @State private var confirmReset = false
    @State private var confirmDiscard = false
    @State private var editingDate = false
    @State private var confirmDeleteEmpty = false
    @State private var adding = false
    @State private var swapping: String?
    @State private var saving = false
    /// What Health had when a finished workout was opened to edit.
    @State private var healthBefore: HealthWorkouts.Item?

    private let tint = Module.gym.tint

    private var planDay: ProgramDay? { days.first { $0.id == session.dayID }?.program }
    private var doneCount: Int { session.sets.filter(\.done).count }

    /// Exercise ids in display order, including any from older sessions without an order.
    private var exerciseIDs: [String] { session.exerciseIDs }

    private func slot(for id: String) -> ProgramDay.Slot {
        if let s = planDay?.slots.first(where: { $0.exerciseID == id }) { return s }
        let measure = ExerciseLibrary.exercise(id)?.measure ?? .weightReps
        return ProgramDay.Slot(exerciseID: id, prescription: measure.defaultPrescription)
    }

    /// The exercise you are on: the first one with a set still to do.
    private var currentID: String? {
        exerciseIDs.first { id in session.sets(for: id).contains { !$0.done } }
    }

    var body: some View {
        NavigationStack {
            withDialogs(withSheets(
                scrollContent
                    .moduleBackground()
                    .navigationTitle(Self.title(of: session, days: days.map(\.program)))
                    .navigationBarTitleDisplayMode(.inline)
                    .tint(tint)
                    .toolbar { toolbarItems }
                    .safeAreaInset(edge: .bottom) {
                        if let restEnds {
                            RestBanner(ends: restEnds, next: upNext, tint: tint,
                                       onAdjust: { adjustRest(by: $0) }) { restTimer.clear(for: session.id) }
                                .tint(tint)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.snappy, value: restEnds)
                    // Close the workout and open it again: the rest that is still counting is still shown.
                    .onAppear {
                        StaleWorkout.opened(session, isLive: !isAfterTheFact)
                        restTimer.resume(for: session.id)
                    }
                    .onDisappear {
                        if StaleWorkout.onScreen == session.id {
                            StaleWorkout.onScreen = nil
                            StaleWorkout.liveOnScreen = false
                        }
                        DeepLink.shared.flushAfterWorkout()
                    }
                    .onChange(of: Permissions.shared.notifications) { _, status in
                        if status == .fine, !isAfterTheFact, let restEnds, restEnds > .now {
                            RestNotifier.schedule(at: restEnds)
                        }
                    }
                    .onAppear { if isEditing, healthBefore == nil { healthBefore = healthItem } }
            ))
        }
        // Weights and reps changed since the last tick are safe too when iOS closes the app.
        .onChange(of: phase) { _, now in
            if now != .active { try? context.save() }
        }
    }

    // Split out of `body` so the compiler can type-check each part in reasonable time.

    private var scrollContent: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 16) {
                progressHeader
                if !isAfterTheFact {
                    ForEach(visiblePutOffIDs, id: \.self) { id in
                        if let ex = ExerciseLibrary.exercise(id) {
                            putOffRow(ex)
                        }
                    }
                    PermissionNote(
                        kind: .notifications,
                        onlyIfRemindersHere: false,
                        message: "Notifications are off for Ironloop, so rest alerts won't come."
                    )
                }
                ForEach(exerciseIDs, id: \.self) { id in
                    if let ex = ExerciseLibrary.exercise(id) {
                        let slot = slot(for: id)
                        let later: (() -> Void)? = canDoLater(id) ? { withAnimation(.snappy) { doLater(id) } } : nil
                        ExerciseCard(
                            exercise: ex,
                            isCurrent: id == currentID,
                            target: history.target(for: slot),
                            lastCardio: history.lastCardio(of: id, before: session),
                            showsTarget: !isAfterTheFact,
                            allowsQuickActions: !isAfterTheFact && setsPending(id),
                            sets: session.sets(for: id),
                            onGuide: { guide = ex },
                            onToggle: { set in
                                try? context.save()
                                guard !isAfterTheFact else { return }
                                guard set.done else { return restTimer.taken(back: [set.id], for: session.id) }
                                if session.sets.allSatisfy(\.done) {
                                    // Last set of the workout: no rest needed, offer to finish.
                                    restTimer.clear(for: session.id)
                                    alertFinish = true
                                } else {
                                    startRest(slot.restSeconds, after: set.id)
                                }
                            },
                            onAddSet: { addSet(id) },
                            onRemoveSet: { removeLastSet(id) },
                            onSwap: { swapping = id },
                            onLater: later,
                            onRemove: { remove(id) }
                        )
                        .id(id)
                    }
                }
                Button { adding = true } label: {
                    Label("Add exercise", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(tint)
                .accessibilityIdentifier("workout.addExercise")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
            // Full screen with no title to line up with: wide enough for the photo beside the sets.
            .readableColumn(860)
        }
        // Finishing an exercise brings the next one into view.
        .onChange(of: currentID) { old, new in
            guard old != nil, let new else { return }
            withAnimation(.snappy) { proxy.scrollTo(new, anchor: .top) }
        }
        }
    }

    private var hasModalOpen: Bool {
        modals.openCount > 0 || confirmFinishToolbar || alertFinish || confirmReset || confirmDiscard || confirmDeleteEmpty
            || editingDate || guide != nil || adding || swapping != nil || DeepLink.shared.confirmDuringWorkout != nil
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .cancellationAction) {
                Menu {
                    Button { editingDate = true } label: { Label("Change date and time", systemImage: "calendar") }
                        .accessibilityIdentifier("workout.editDate")
                    Button(role: .destructive) { confirmDiscard = true } label: {
                        Label("Delete workout", systemImage: "trash")
                    }
                    .accessibilityIdentifier("workout.delete")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("workout.more")
                .confirmationDialog("Delete this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Delete workout", role: .destructive) { discard() }
                    Button("Keep it", role: .cancel) {}
                } message: {
                    Text("It leaves your history and progress charts.")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { doneEditing() }
                    .fontWeight(.semibold)
                    .shortcut(.save, when: !hasModalOpen)
                    .accessibilityIdentifier("workout.doneEditing")
                    .confirmationDialog("No sets ticked", isPresented: $confirmDeleteEmpty, titleVisibility: .visible) {
                        Button("Delete workout", role: .destructive) { discard() }
                        Button("Keep editing", role: .cancel) {}
                    } message: {
                        Text("A workout with no ticked sets can't stay in your history.")
                    }
            }
        } else if isPast {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { if doneCount > 0 { confirmDiscard = true } else { discard() } }
                    .shortcut(.cancelAction, when: !hasModalOpen)
                    .accessibilityIdentifier("workout.cancelPast")
                    .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("Discard workout", role: .destructive) { discard() }
                        Button("Keep going", role: .cancel) {}
                    } message: {
                        Text("Nothing from it is saved.")
                    }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { finish() }
                    .fontWeight(.semibold)
                    .disabled(doneCount == 0)
                    .shortcut(.save, when: !hasModalOpen)
                    .accessibilityIdentifier("workout.save")
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Pause") { close() }
                    .shortcut(.cancelAction, when: !hasModalOpen)
                    .accessibilityHint("Leaves the workout running in the background")
                    .accessibilityIdentifier("workout.close")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { confirmReset = true } label: {
                        Label("Start over", systemImage: "arrow.counterclockwise")
                    }
                    .accessibilityIdentifier("workout.reset")
                    Button(role: .destructive) { confirmDiscard = true } label: {
                        Label("Discard workout", systemImage: "trash")
                    }
                    .accessibilityIdentifier("workout.discard")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("workout.more")
                .confirmationDialog("Start this workout over?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Start over", role: .destructive) { reset() }
                        .accessibilityIdentifier("workout.resetConfirm")
                    Button("Keep going", role: .cancel) {}
                } message: {
                    Text(planDay == nil
                         ? "Ticked sets are cleared, the exercises stay and the timer restarts."
                         : "Ticked sets and changes are cleared, the plan's exercises come back and the timer restarts.")
                }
                .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Discard workout", role: .destructive) { discard() }
                    Button("Keep going", role: .cancel) {}
                } message: {
                    Text("Nothing from it is saved.")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Finish") { confirmFinishToolbar = true }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("workout.finish")
                    .confirmationDialog("Finish workout?", isPresented: $confirmFinishToolbar, titleVisibility: .visible) {
                        if WorkoutLeavePolicy.canFinish(doneCount: doneCount) {
                            Button("Finish and save") { finish() }
                        }
                        Button("Keep going", role: .cancel) {}
                    } message: {
                        Text(finishMessage)
                    }
            }
        }
    }

    private var finishMessage: String {
        WorkoutLeavePolicy.canFinish(doneCount: doneCount)
            ? "\(doneCount) of \(session.sets.count) sets done." + (session.distanceKm > 0 ? " \(CardioFormat.distance(session.distanceKm)) covered." : "")
            : "No sets ticked off yet. Tap Pause to leave it running in the background, or Discard in More."
    }

    private func withSheets<V: View>(_ content: V) -> some View {
        content
        .sheet(item: $guide) { ex in
            NavigationStack {
                ExerciseDetailView(exercise: ex)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { guide = nil }
                                .fontWeight(.semibold)
                                .keyboardShortcut(.cancelAction)
                        }
                    }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                LibraryView(onPick: { ex in
                    addExercise(ex.id)
                    adding = false
                }, onCancel: {
                    adding = false
                })
            }
        }
        .sheet(item: Binding(get: { swapping.map(SwapTarget.init) }, set: { swapping = $0?.id })) { target in
            NavigationStack {
                SwapExerciseSheet(
                    exerciseID: target.id,
                    used: Set(exerciseIDs),
                    history: history,
                    canDoLater: canDoLater(target.id),
                    onPick: { id in
                        swap(target.id, to: id)
                        swapping = nil
                    },
                    onLater: {
                        doLater(target.id)
                        swapping = nil
                    },
                    onCancel: { swapping = nil }
                )
            }
        }
    }

    private func withDialogs<V: View>(_ content: V) -> some View {
        content
        .alert("Finish workout?", isPresented: $alertFinish) {
            if WorkoutLeavePolicy.canFinish(doneCount: doneCount) {
                Button("Finish and save") { finish() }
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(finishMessage)
        }
        .confirmationDialog(
            "Leave this workout?",
            isPresented: Binding(
                get: { DeepLink.shared.confirmDuringWorkout != nil },
                // After the button's own action, in whichever order SwiftUI calls the two.
                set: { if !$0 { Task { @MainActor in DeepLink.shared.dialogDismissedDuringWorkout() } } }
            ),
            titleVisibility: .visible,
            presenting: DeepLink.shared.confirmDuringWorkout
        ) { target in
            Button("Open \(DeepLink.title(for: target))") {
                leaveForLink()
            }
            Button("Keep working out", role: .cancel) {
                DeepLink.shared.cancelWorkoutSwitch()
            }
        } message: { _ in
            Text(isAfterTheFact
                 ? "You can reopen it from Gym if you need to finish editing."
                 : (StaleWorkout.isUntouched(session)
                    ? "Nothing is logged yet, so this workout will be discarded."
                    : "Your workout stays in progress so you can resume it later."))
        }
        .sheet(isPresented: $editingDate) {
            WorkoutDateSheet(session: session) {
                if let item = healthItem {
                    HealthWorkouts.replace(item)
                    healthBefore = item
                }
            }
        }
    }

    /// This workout as Apple Health should have it, once it is finished.
    private var healthItem: HealthWorkouts.Item? {
        HealthWorkouts.item(for: session, days: days.map(\.program), context: context)
    }

    private struct SwapTarget: Identifiable { let id: String }

    static func title(of session: WorkoutSession, days: [ProgramDay]) -> String {
        if !session.title.isEmpty { return session.title }
        if let d = days.first(where: { $0.id == session.dayID }) { return d.title }
        if let d = BeginnerProgram.days.first(where: { $0.id == session.dayID }) { return d.title }
        return "Workout"
    }

    /// Adds sets for an exercise using its suggested target, and puts it at the end of the order.
    static func addSets(to session: WorkoutSession, exerciseID: String, prescription: Prescription, history: GymHistory) {
        let target = history.target(for: ProgramDay.Slot(exerciseID: exerciseID, prescription: prescription))
        let start = session.sets(for: exerciseID).count
        for i in 0..<prescription.sets {
            session.sets.append(LoggedSet(exerciseID: exerciseID, index: start + i, weight: target.weight, reps: target.reps))
        }
        if !session.order.contains(exerciseID) { session.order.append(exerciseID) }
    }

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(doneCount) of \(session.sets.count) sets")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isEditing {
                    Button { editingDate = true } label: {
                        Label(session.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()), systemImage: "calendar")
                            .font(.subheadline)
                    }
                    .accessibilityIdentifier("workout.date")
                } else if isPast {
                    Text((past?.start ?? session.startedAt).formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text(session.startedAt, style: .timer)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            ProgressView(value: Double(doneCount), total: Double(max(session.sets.count, 1)))
                .tint(tint)
        }
        .padding(.top, 8)
    }

    private func addExercise(_ id: String) {
        if session.order.isEmpty { session.order = exerciseIDs }
        Self.addSets(to: session, exerciseID: id, prescription: slot(for: id).prescription, history: history)
        try? context.save()
    }

    private func addSet(_ id: String) {
        let sets = session.sets(for: id)
        let last = sets.last
        let fallback = history.target(for: slot(for: id))
        session.sets.append(LoggedSet(exerciseID: id, index: (last?.index ?? -1) + 1,
                                      weight: last?.weight ?? fallback.weight, reps: last?.reps ?? fallback.reps))
        try? context.save()
    }

    private func removeLastSet(_ id: String) {
        guard let last = session.sets(for: id).last(where: { !$0.done }) else { return }
        context.delete(last)
        try? context.save()
    }

    private func setsPending(_ id: String) -> Bool {
        session.sets(for: id).contains { !$0.done }
    }

    /// Kept with the workout: closed and opened again, what you put off is still there to take back.
    private var putOffIDs: [String] {
        get { putOff.ids(of: session.id) }
        nonmutating set { putOff.set(newValue, of: session.id) }
    }

    private var visiblePutOffIDs: [String] {
        ExerciseOrder.visiblePutOff(putOffIDs, currentID: currentID, isPending: setsPending)
    }

    private func putOffRow(_ exercise: Exercise) -> some View {
        let big = dynamicTypeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
                Text("Put off: \(exercise.name)")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(big ? 2 : 1)
            }
            if !big { Spacer(minLength: 4) }
            HStack(spacing: 8) {
                Button("Back") {
                    withAnimation(.snappy) { bringBack(exercise.id) }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityLabel("Bring \(exercise.name) back")
                .accessibilityIdentifier("putOff.back.\(exercise.id)")
                Button {
                    swapping = exercise.id
                } label: {
                    Label("Swap", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityLabel("Swap \(exercise.name)")
                .accessibilityIdentifier("putOff.swap.\(exercise.id)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("putOff.row.\(exercise.id)")
    }

    /// Something else is still to do after this one, so it can wait for a busy machine.
    private func canDoLater(_ id: String) -> Bool {
        guard !isAfterTheFact else { return false }
        let pending = exerciseIDs.filter { session.sets(for: $0).contains { !$0.done } }
        return pending.contains(id) && pending.last != id
    }

    /// Moves an exercise to the end of today's workout, for when its machine is taken.
    private func doLater(_ id: String) {
        session.order = ExerciseOrder.putOff(id, order: session.order, allIDs: exerciseIDs)
        if !putOffIDs.contains(id) { putOffIDs.append(id) }
        try? context.save()
    }

    private func bringBack(_ id: String) {
        session.order = ExerciseOrder.bringBack(id, order: session.order, allIDs: exerciseIDs, isPending: setsPending)
        putOffIDs.removeAll { $0 == id }
        try? context.save()
    }

    private func remove(_ id: String) {
        if session.order.isEmpty { session.order = exerciseIDs }
        let sets = session.sets(for: id)
        restTimer.taken(back: sets.map(\.id), for: session.id)
        for set in sets { context.delete(set) }
        session.order.removeAll { $0 == id }
        putOffIDs.removeAll { $0 == id }
        try? context.save()
    }

    /// Replaces an exercise for today. Sets already done stay with the old exercise.
    private func swap(_ old: String, to new: String) {
        guard old != new else { return }
        if session.order.isEmpty { session.order = exerciseIDs }
        let pending = session.sets(for: old).filter { !$0.done }
        let count = max(pending.count, 1)
        pending.forEach(context.delete)
        let anyDone = session.sets(for: old).contains(where: \.done)
        if let i = session.order.firstIndex(of: old) {
            if anyDone { session.order.insert(new, at: i + 1) } else { session.order[i] = new }
        }
        putOffIDs.removeAll { $0 == old }
        var p = slot(for: new).prescription
        p = Prescription(sets: count, low: p.low, high: p.high)
        Self.addSets(to: session, exerciseID: new, prescription: p, history: history)
        try? context.save()
    }

    private func startRest(_ seconds: Int, after set: UUID) {
        scheduleRest(until: Date().addingTimeInterval(TimeInterval(seconds)), after: set)
    }

    /// −15 / +15 s from the rest banner, like the Clock timer. Never below a few seconds left.
    private func adjustRest(by seconds: Int) {
        restTimer.adjust(for: session.id, by: seconds)
    }

    private func scheduleRest(until end: Date, after set: UUID) {
        var next = "Next set"
        if let id = currentID, let ex = ExerciseLibrary.exercise(id) {
            let sets = session.sets(for: id)
            let n = (sets.firstIndex { !$0.done } ?? 0) + 1
            next = "\(ex.name) · set \(n) of \(sets.count)"
        }
        restTimer.start(for: session.id, until: end, workout: Self.title(of: session, days: days.map(\.program)), next: next, after: set)
    }

    /// The set waiting after this rest, for the banner: "Goblet Squat · 40 lb × 8".
    private var upNext: String? {
        guard let id = currentID, let ex = ExerciseLibrary.exercise(id),
              let set = session.sets(for: id).first(where: { !$0.done }) else { return nil }
        let detail: String
        switch ex.measure {
        case .weightReps: detail = set.weight > 0 ? "\(TargetFormat.weight(set.weight)) × \(set.reps)" : "\(set.reps) reps"
        case .reps: detail = "\(set.reps) reps"
        case .seconds: detail = "\(set.reps) sec"
        case .minutes: detail = "\(set.reps) min"
        }
        return "\(ex.name) · \(detail)"
    }

    private func finish() {
        guard !saving else { return }
        saving = true
        // Sets never ticked off are dropped so they do not count as history.
        for set in session.sets where !set.done {
            context.delete(set)
        }
        if let past {
            // Move it to the real date and spread the ticked sets over the visit.
            session.startedAt = past.start
            let done = session.exerciseIDs.flatMap { session.sets(for: $0) }.filter(\.done)
            let cardio = done.map { set -> Double? in
                ExerciseLibrary.exercise(set.exerciseID).flatMap(CardioMachine.of) == nil ? nil : Double(set.reps)
            }
            for (set, offset) in zip(done, WorkoutSplit.spread(cardioMinutes: cardio, over: past.duration)) {
                set.loggedAt = past.start.addingTimeInterval(offset)
            }
            session.finishedAt = past.start.addingTimeInterval(past.duration)
        } else {
            let ticked = session.sets.filter(\.done).map { $0.loggedAt ?? session.startedAt }
            session.startedAt = StaleWorkout.begin(startedAt: session.startedAt, doneAt: ticked)
            session.finishedAt = StaleWorkout.end(startedAt: session.startedAt, doneAt: ticked, now: .now)
        }
        try? context.save()
        StaleWorkout.settled(id: session.id)
        if let item = healthItem { HealthWorkouts.save(item) }
        restTimer.clear(for: session.id)
        dismiss()
    }

    private func close() {
        switch WorkoutLeavePolicy.onLeave(isUntouched: StaleWorkout.isUntouched(session)) {
        case .discardUntouched:
            StaleWorkout.putAway(session, context: context)
            restTimer.clear(for: session.id)
            try? context.save()
            dismiss()
        case .keepInBackground:
            try? context.save()
            dismiss()
        }
    }

    private func leaveForLink() {
        DeepLink.shared.confirmLeaveDuringWorkout()
        if !isAfterTheFact {
            close()
        } else if isPast, doneCount == 0 {
            discard()
        } else {
            try? context.save()
            dismiss()
        }
    }

    /// Puts the workout back to how it began: the plan day's exercises with fresh targets
    /// (or, without a plan day, the same exercises unticked) and the timer from now.
    private func reset() {
        let ids = exerciseIDs
        for set in session.sets { context.delete(set) }
        session.sets = []
        session.order = []
        if let day = planDay {
            for slot in day.slots {
                Self.addSets(to: session, exerciseID: slot.exerciseID, prescription: slot.prescription, history: history)
            }
        } else {
            for id in ids {
                Self.addSets(to: session, exerciseID: id, prescription: slot(for: id).prescription, history: history)
            }
        }
        session.startedAt = .now
        putOffIDs = []
        restTimer.clear(for: session.id)
        StaleWorkout.recordInitial(session)
        try? context.save()
    }

    /// Leaves a finished workout: unticked sets go, newly ticked ones are dated inside it.
    private func doneEditing() {
        guard doneCount > 0 else { confirmDeleteEmpty = true; return }
        guard !saving else { return }
        saving = true
        for set in session.sets where !set.done { context.delete(set) }
        if let end = session.finishedAt {
            for set in session.sets where set.done && (set.loggedAt == nil || set.loggedAt! > end || set.loggedAt! < session.startedAt) {
                set.loggedAt = end
            }
        }
        try? context.save()
        // Added a distance, or changed what was done: Health gets the new version.
        if let item = healthItem, item != healthBefore { HealthWorkouts.replace(item) }
        dismiss()
    }

    private func discard() {
        // A finished workout may have been saved to Apple Health; take it out there too.
        if session.isFinished { HealthWorkouts.remove(id: session.id) }
        StaleWorkout.settled(id: session.id)
        restTimer.clear(for: session.id)
        context.delete(session)
        try? context.save()
        dismiss()
    }
}

private struct ExerciseCard: View {
    let exercise: Exercise
    let isCurrent: Bool
    let target: Target
    /// The last distance and incline logged on this machine, as hints.
    var lastCardio: SetResult?
    /// The "next time" hint; hidden when editing or logging a workout after the fact.
    var showsTarget = true
    var allowsQuickActions = true
    let sets: [LoggedSet]
    let onGuide: () -> Void
    let onToggle: (LoggedSet) -> Void
    let onAddSet: () -> Void
    let onRemoveSet: () -> Void
    let onSwap: () -> Void
    /// Put off until the end of the workout; nil when nothing comes after it.
    var onLater: (() -> Void)?
    let onRemove: () -> Void

    @State private var rowWidth: CGFloat = 0
    @State private var confirmRemove = false
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    /// An iPad: what it is on the left, the sets on the right, so the next exercise is on the screen too.
    private var wide: Bool { width == .regular && !typeSize.isAccessibilitySize }

    /// Weights and reps have a target; a cardio machine has last time to go by.
    private var note: String {
        guard CardioMachine.of(exercise) != nil else { return target.note(for: exercise.measure) }
        guard let last = lastCardio else { return "Set a pace you can keep up." }
        return "Last time " + CardioFormat.line(minutes: last.reps, km: last.km, incline: last.incline)
    }

    var body: some View {
        // One layout that changes, not two: the rows keep what is open in them.
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            head.frame(width: wide ? 290 : nil, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                rows
                actions
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isCurrent {
                // The exercise you are doing gets the full-width photo, flipping between
                // start and end so the movement is clear at a glance. Tap for the full guide.
                Button(action: onGuide) {
                    ExerciseMotion(exercise: exercise)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Form guide")
                .accessibilityIdentifier("guide.\(exercise.id)")
            }
            HStack(alignment: .top, spacing: 12) {
                if !isCurrent {
                    Button(action: onGuide) {
                        ExerciseThumb(exercise: exercise, size: 56)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Form guide")
                    .accessibilityIdentifier("guide.\(exercise.id)")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).font(.title3.bold())
                    if showsTarget {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    Button(action: onGuide) { Label("How to do it", systemImage: "info.circle") }
                    Button(action: onAddSet) { Label("Add a set", systemImage: "plus") }
                    if sets.contains(where: { !$0.done }) {
                        Button(action: onRemoveSet) { Label("Remove last set", systemImage: "minus") }
                    }
                    Button(action: onSwap) { Label("Swap exercise", systemImage: "arrow.triangle.2.circlepath") }
                    if let onLater {
                        Button(action: onLater) { Label("Do it later", systemImage: "arrow.uturn.down") }
                    }
                    Button(role: .destructive) {
                        // Only what you did can't be had back.
                        if sets.contains(where: \.done) { confirmRemove = true } else { onRemove() }
                    } label: { Label("Remove from workout", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                }
                .accessibilityLabel("Exercise options")
                .accessibilityIdentifier("menu.\(exercise.id)")
                .confirmationDialog("Remove \(exercise.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
                    Button("Remove", role: .destructive, action: onRemove)
                    Button("Keep it", role: .cancel) {}
                } message: {
                    let done = sets.filter(\.done).count
                    Text("The \(done == 1 ? "set" : "\(done) sets") you ticked go\(done == 1 ? "es" : "") too.")
                }
                .countsAsModal(when: confirmRemove)
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(sets) { set in
                SetRow(set: set, exercise: exercise, lastCardio: lastCardio, rowWidth: rowWidth, fills: wide, onToggle: onToggle) { old, weight in
                    // Carry the change to the later sets that still had the old value.
                    let rows = sets.map { SetCarry.Row(index: $0.index, done: $0.done, value: weight ? $0.weight : Double($0.reps)) }
                    let follow = Set(SetCarry.followers(after: set.index, old: old, in: rows))
                    for other in sets where follow.contains(other.index) {
                        if weight { other.weight = set.weight } else { other.reps = set.reps }
                    }
                }
            }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { rowWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in rowWidth = w }
        })
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: onAddSet) {
                Label("Add set", systemImage: "plus").font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .accessibilityIdentifier("addSet.\(exercise.id)")
            Spacer(minLength: 8)
            if allowsQuickActions {
                Button(action: onSwap) {
                    Label("Swap", systemImage: "arrow.triangle.2.circlepath").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .accessibilityIdentifier("swap.\(exercise.id)")
                if isCurrent, let onLater {
                    Button(action: onLater) {
                        Label("Later", systemImage: "arrow.uturn.down").font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Do \(exercise.name) later")
                    .accessibilityIdentifier("later.\(exercise.id)")
                }
            }
        }
    }
}

private struct SetRow: View {
    @Bindable var set: LoggedSet
    let exercise: Exercise
    var lastCardio: SetResult?
    var rowWidth: CGFloat = 0
    /// The controls take the whole row, so the tick is beside them.
    var fills = false
    let onToggle: (LoggedSet) -> Void
    /// Called after a stepper changes this set: the old value, and whether it was the weight.
    var onEdit: (Double, Bool) -> Void = { _, _ in }

    private var tint: Color { Module.gym.tint }
    @State private var entering: Field?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Field: Hashable, Identifiable {
        case weight, reps, distance, cardio(incline: Bool)
        var id: String {
            switch self {
            case .weight: "weight"
            case .reps: "reps"
            case .distance: "distance"
            case .cardio(let incline): "cardio.\(incline)"
            }
        }
    }

    private func setWeight(_ new: Double) {
        let old = set.weight
        guard new != old else { return }
        set.weight = new
        onEdit(old, true)
    }

    private func setReps(_ new: Double) {
        let old = Double(set.reps)
        guard Int(safe: new) != set.reps else { return }
        set.reps = max(0, Int(safe: new.rounded()))
        onEdit(old, false)
    }

    var body: some View {
        let machine = CardioMachine.of(exercise)
        VStack(alignment: .leading, spacing: 8) {
            mainRow
            if let machine { cardioRow(machine) }
        }
    }

    /// What the machine's display says, for whoever wants it: optional, one tap each.
    private func cardioRow(_ machine: CardioMachine) -> some View {
        let big = dynamicTypeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            pill(set.distanceKm.map(CardioFormat.distance), empty: "Distance",
                 field: machine.hasIncline ? .cardio(incline: false) : .distance, id: "distance")
            if machine.hasIncline {
                pill(set.incline.map(CardioFormat.incline), empty: "Incline", field: .cardio(incline: true), id: "incline")
            }
            if let speed = CardioFormat.speedLine(km: set.distanceKm, minutes: set.reps) {
                Text(speed)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("speed.\(exercise.id).\(set.index)")
            }
        }
        .padding(.leading, big ? 0 : 34)
        .opacity(set.done ? 0.75 : 1)
    }

    private func pill(_ value: String?, empty: String, field: Field, id: String) -> some View {
        Button { entering = field } label: {
            HStack(spacing: 4) {
                if value == nil { Image(systemName: "plus").font(.caption.weight(.bold)) }
                Text(value ?? empty).font(.footnote.weight(.semibold).monospacedDigit()).lineLimit(1)
            }
            .foregroundStyle(value == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value ?? "Add \(empty.lowercased())")
        .accessibilityIdentifier("\(id).\(exercise.id).\(set.index)")
    }

    private var mainRow: some View {
        let big = dynamicTypeSize.isAccessibilitySize
        let twoLines = SetRowLayout.usesTwoLines(
            availableWidth: Double(rowWidth),
            hasWeight: exercise.measure == .weightReps,
            isAccessibilitySize: big
        )
        return Group {
            if big {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        setBadge
                        Spacer(minLength: 0)
                        doneButton
                    }
                    if let weight = weightStepper { weight }
                    repsStepper
                }
            } else if twoLines {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            setBadge
                            if let weight = weightStepper { weight }
                        }
                        repsStepper.padding(.leading, 34)
                    }
                    Spacer(minLength: 0)
                    doneButton
                }
            } else {
                HStack(spacing: 6) {
                    setBadge
                    if let weight = weightStepper { weight }
                    repsStepper
                    if !fills { Spacer(minLength: 0) }
                    doneButton
                }
            }
        }
        .opacity(set.done ? 0.75 : 1)
        .sheet(item: $entering) { field in
            switch field {
            case .weight:
                let unit = WeightUnit.current
                let inc = unit.value(ExerciseLibrary.increment(for: exercise.id))
                let nudges: [Double] = unit == .lb
                    ? [-10, -5, 5, 10]
                    : (inc == 2.5 || inc == 5 ? [-5, -2.5, -1, 1, 2.5, 5] : [-5, -inc, -1, 1, inc, 5].uniqued())
                ValueEntrySheet(title: "Set \(set.index + 1) weight", unit: unit.label, current: unit.shown(set.weight), decimals: true,
                                nudges: nudges) { setWeight(unit.kg($0)) }
            case .reps:
                let big: Double = exercise.measure == .seconds ? 15 : 5
                let small = exercise.measure.step
                ValueEntrySheet(title: "Set \(set.index + 1) \(exercise.measure == .weightReps || exercise.measure == .reps ? "reps" : "time")",
                                unit: exercise.measure.unit, current: Double(set.reps), decimals: false,
                                nudges: [-big, -small, small, big]) { setReps($0) }
            case .distance:
                ValueEntrySheet(title: "Distance", unit: "km", current: set.distanceKm, last: lastCardio?.km, decimals: true,
                                nudges: [-0.5, -0.1, 0.1, 0.5]) { set.distanceKm = CardioFormat.stored($0, max: CardioFormat.maxKm) }
            case .cardio(let focusIncline):
                CardioEntrySheet(currentDistance: set.distanceKm, currentIncline: set.incline,
                                 lastDistance: lastCardio?.km, lastIncline: lastCardio?.incline,
                                 focusIncline: focusIncline) { km, incline in
                    if let km { set.distanceKm = CardioFormat.stored(km, max: CardioFormat.maxKm) }
                    if let incline { set.incline = CardioFormat.stored(incline, max: CardioFormat.maxIncline) }
                }
            }
        }
    }

    private var setBadge: some View {
        Text("\(set.index + 1)")
            .font(.footnote.bold())
            .frame(width: 26, height: 26)
            .background(Color(.tertiarySystemFill), in: Circle())
    }

    private var weightStepper: Stepper? {
        guard exercise.measure == .weightReps else { return nil }
        let unit = WeightUnit.current
        // Shown and stepped in your unit, stored in kg; steps land on whole plates.
        return Stepper(
            value: Binding(get: { unit.shown(set.weight) }, set: { setWeight(unit.kg($0)) }),
            step: unit.value(ExerciseLibrary.increment(for: exercise.id)),
            unit: unit.label,
            id: "w.\(exercise.id).\(set.index)",
            snaps: true,
            fills: fills
        ) { entering = .weight }
    }

    private var repsStepper: Stepper {
        Stepper(
            value: Binding(get: { Double(set.reps) }, set: setReps),
            step: exercise.measure.step,
            unit: exercise.measure.unit,
            id: "r.\(exercise.id).\(set.index)",
            fills: fills
        ) { entering = .reps }
    }

    private var doneButton: some View {
        Button {
            set.done.toggle()
            set.loggedAt = set.done ? set.session.map { StaleWorkout.tickTime($0) } ?? .now : nil
            if let session = set.session { StaleWorkout.ticked(session) }
            onToggle(set)
        } label: {
            Image(systemName: "checkmark")
                .font(.title3.weight(.semibold))
                .frame(width: 50, height: 50)
                .background(set.done ? tint : Color(.tertiarySystemFill), in: Circle())
                .foregroundStyle(set.done ? .white : .secondary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: set.done)
        .accessibilityLabel(set.done ? "Set done" : "Mark set done")
        .accessibilityIdentifier("done.\(exercise.id).\(set.index)")
    }

    /// Pill-shaped − value + control. Tap the value to type any number; hold − or + to keep going.
    private struct Stepper: View {
        @Binding var value: Double
        let step: Double
        let unit: String
        let id: String
        /// Steps land on whole steps (31 lb + 10 is 40), for weights carried over from kg.
        var snaps = false
        var fills = false
        var onTapValue: () -> Void = {}

        var body: some View {
            HStack(spacing: 0) {
                RepeatButton(symbol: "minus", label: "Less \(unit)") {
                    value = snaps ? WeightUnit.stepped(value, by: step, up: false) : max(0, value - step)
                }
                Button(action: onTapValue) {
                    VStack(spacing: -2) {
                        Text(WeightFormat.short(value)).font(.callout.weight(.semibold).monospacedDigit()).accessibilityIdentifier(id)
                        Text(unit).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 38, maxWidth: fills ? .infinity : nil, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(WeightFormat.short(value)) \(unit)")
                .accessibilityHint("Type a value")
                .accessibilityIdentifier("edit.\(id)")
                RepeatButton(symbol: "plus", label: "More \(unit)") {
                    value = snaps ? WeightUnit.stepped(value, by: step, up: true) : value + step
                }
            }
            .font(.footnote.weight(.bold))
            .background(Color(.tertiarySystemFill), in: Capsule())
            .sensoryFeedback(.selection, trigger: value)
        }
    }

    /// Real 44 pt button that steps once on tap and repeats while held, cancelling cleanly on scroll.
    private struct RepeatButton: View {
        let symbol: String
        let label: String
        let action: @MainActor () -> Void
        @State private var didRepeat = false
        @State private var repeatTask: Task<Void, Never>?

        var body: some View {
            Button {
                if SetRowLayout.shouldStepOnRelease(didRepeat: didRepeat) {
                    action()
                }
                didRepeat = false
            } label: {
                Image(systemName: symbol)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressTrackingStyle { pressing in
                if pressing {
                    didRepeat = false
                    repeatTask?.cancel()
                    repeatTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(SetRowLayout.repeatDelayMilliseconds))
                        while !Task.isCancelled {
                            didRepeat = true
                            action()
                            try? await Task.sleep(for: .milliseconds(SetRowLayout.repeatIntervalMilliseconds))
                        }
                    }
                } else {
                    repeatTask?.cancel()
                    repeatTask = nil
                    // Let go beside the button: there is no tap to end the hold, and the next one counts.
                    guard didRepeat else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(100))
                        if repeatTask == nil { didRepeat = false }
                    }
                }
            })
            .onDisappear {
                repeatTask?.cancel()
                repeatTask = nil
                didRepeat = false
            }
            .accessibilityLabel(label)
        }
    }

    private struct PressTrackingStyle: ButtonStyle {
        let onPressingChanged: @MainActor (Bool) -> Void

        func makeBody(configuration: Configuration) -> some View {
            Pressed(configuration: configuration, onPressingChanged: onPressingChanged)
        }

        private struct Pressed: View {
            let configuration: Configuration
            let onPressingChanged: @MainActor (Bool) -> Void

            var body: some View {
                configuration.label
                    .background(configuration.isPressed ? Color(.quaternarySystemFill) : .clear, in: Capsule())
                    .opacity(configuration.isPressed ? 0.65 : 1)
                    .onChange(of: configuration.isPressed) { _, pressing in
                        onPressingChanged(pressing)
                    }
            }
        }
    }
}

/// Type a weight, reps or time directly, or nudge it with the chips. Empty means keep.
private struct ValueEntrySheet: View {
    let title: String
    let unit: String
    /// Nil when nothing is entered yet.
    let current: Double?
    /// Last time's value, one tap to use again.
    var last: Double?
    let decimals: Bool
    let nudges: [Double]
    let onDone: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var committed = false
    @State private var confirmDiscard = false
    @FocusState private var focused: Bool

    private var entryResult: NumberText.ValueEntryResult { NumberText.valueEntry(text) }
    private var typed: Double? { if case .apply(let v) = entryResult { return v }; return nil }
    private var result: Double { max(0, typed ?? current ?? last ?? 0) }
    private var hasChanges: Bool { entryResult != .keepExisting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        TextField(WeightFormat.short(current ?? last ?? 0), text: $text)
                            .font(.system(size: 54, weight: .bold, design: .rounded).monospacedDigit())
                            .multilineTextAlignment(.center)
                            .keyboardType(decimals ? .decimalPad : .numberPad)
                            .focused($focused)
                            .frame(maxWidth: 200)
                            .onSubmit(commit)
                            .accessibilityIdentifier("entry.field")
                        Text(unit).font(.title2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    if entryResult == .invalid {
                        Text("Enter a number").font(.footnote).foregroundStyle(.orange)
                    }
                    HStack(spacing: 8) {
                        ForEach(nudges, id: \.self) { n in
                            Button {
                                text = WeightFormat.short(max(0, result + n))
                            } label: {
                                Text((n > 0 ? "+" : "−") + WeightFormat.short(abs(n)))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if current == nil, typed == nil, let last {
                        Button("Same as last time, \(WeightFormat.short(last)) \(unit)") { text = WeightFormat.short(last) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("entry.last")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button(action: commit) {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(entryResult == .invalid ? Color(.tertiarySystemFill) : Module.gym.tint, in: Capsule())
                        .foregroundStyle(entryResult == .invalid ? Color.secondary : Color.white)
                }
                .buttonStyle(.plain)
                .disabled(entryResult == .invalid)
                .shortcut(.save, when: !confirmDiscard)
                .accessibilityIdentifier("entry.done")
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            .moduleBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.gym.tint)
        .presentationDetents([.medium])
        .countsAsModal()
    }

    private func commit() {
        guard !committed else { return }
        switch entryResult {
        case .keepExisting:
            committed = true
            dismiss()
        case .apply(let value):
            committed = true
            onDone(value)
            dismiss()
        case .invalid:
            break
        }
    }
}

/// Distance and incline together for a treadmill set. Empty means keep.
private struct CardioEntrySheet: View {
    let currentDistance: Double?
    let currentIncline: Double?
    var lastDistance: Double?
    var lastIncline: Double?
    let focusIncline: Bool
    let onDone: (Double?, Double?) -> Void

    private enum ActiveField: Hashable { case distance, incline }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var distanceText = ""
    @State private var inclineText = ""
    @State private var activeField: ActiveField
    @State private var committed = false
    @State private var confirmDiscard = false
    @FocusState private var focused: ActiveField?

    init(currentDistance: Double?, currentIncline: Double?, lastDistance: Double?, lastIncline: Double?,
         focusIncline: Bool, onDone: @escaping (Double?, Double?) -> Void) {
        self.currentDistance = currentDistance
        self.currentIncline = currentIncline
        self.lastDistance = lastDistance
        self.lastIncline = lastIncline
        self.focusIncline = focusIncline
        self.onDone = onDone
        _activeField = State(initialValue: focusIncline ? .incline : .distance)
    }

    private var distanceResult: NumberText.ValueEntryResult { NumberText.valueEntry(distanceText) }
    private var inclineResult: NumberText.ValueEntryResult { NumberText.valueEntry(inclineText) }
    private var typedDistance: Double? { if case .apply(let v) = distanceResult { return v }; return nil }
    private var typedIncline: Double? { if case .apply(let v) = inclineResult { return v }; return nil }
    private var isInvalid: Bool { distanceResult == .invalid || inclineResult == .invalid }
    private var hasChanges: Bool { distanceResult != .keepExisting || inclineResult != .keepExisting }
    private var activeNudges: [Double] { activeField == .incline ? [-1, -0.5, 0.5, 1] : [-0.5, -0.1, 0.1, 0.5] }
    private var lastHint: String? {
        CardioFormat.lastHint(
            needDistance: currentDistance == nil && typedDistance == nil,
            needIncline: currentIncline == nil && typedIncline == nil,
            lastDistance: lastDistance,
            lastIncline: lastIncline
        )
    }

    var body: some View {
        let big = dynamicTypeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 14))
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    layout {
                        fieldBox(title: "Distance", unit: "km", placeholder: WeightFormat.short(currentDistance ?? lastDistance ?? 0),
                                 text: $distanceText, field: .distance, id: "entry.field")
                        fieldBox(title: "Incline", unit: "%", placeholder: WeightFormat.short(currentIncline ?? lastIncline ?? 0),
                                 text: $inclineText, field: .incline, id: "entry.inclineField")
                    }
                    if isInvalid {
                        Text("Enter a number").font(.footnote).foregroundStyle(.orange)
                    }
                    HStack(spacing: 8) {
                        ForEach(activeNudges, id: \.self) { n in
                            Button { nudge(by: n) } label: {
                                Text((n > 0 ? "+" : "−") + WeightFormat.short(abs(n)))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if let lastHint {
                        Button(lastHint) { applyLast() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("entry.last")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button(action: commit) {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(isInvalid ? Color(.tertiarySystemFill) : Module.gym.tint, in: Capsule())
                        .foregroundStyle(isInvalid ? Color.secondary : Color.white)
                }
                .buttonStyle(.plain)
                .disabled(isInvalid)
                .shortcut(.save, when: !confirmDiscard)
                .accessibilityIdentifier("entry.done")
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            .moduleBackground()
            .navigationTitle("Treadmill")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
            }
            .onAppear { focused = focusIncline ? .incline : .distance }
            .onChange(of: focused) { _, now in
                if let now { activeField = now }
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.gym.tint)
        .presentationDetents([.medium, .large])
        .countsAsModal()
    }

    private func fieldBox(title: String, unit: String, placeholder: String, text: Binding<String>, field: ActiveField, id: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TextField(placeholder, text: text)
                    .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .focused($focused, equals: field)
                    .onSubmit(commit)
                    .accessibilityIdentifier(id)
                Text(unit).font(.headline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(activeField == field ? Module.gym.tint : .clear, lineWidth: 1.5))
        }
        .frame(maxWidth: .infinity)
    }

    private func nudge(by delta: Double) {
        switch activeField {
        case .distance:
            let base = max(0, typedDistance ?? currentDistance ?? lastDistance ?? 0)
            distanceText = WeightFormat.short(max(0, base + delta))
        case .incline:
            let base = max(0, typedIncline ?? currentIncline ?? lastIncline ?? 0)
            inclineText = WeightFormat.short(max(0, base + delta))
        }
    }

    private func applyLast() {
        if currentDistance == nil, typedDistance == nil, let lastDistance {
            distanceText = WeightFormat.short(lastDistance)
        }
        if currentIncline == nil, typedIncline == nil, let lastIncline {
            inclineText = WeightFormat.short(lastIncline)
        }
    }

    private func commit() {
        guard !committed, !isInvalid else { return }
        committed = true
        let km: Double? = if case .apply(let v) = distanceResult { v } else { nil }
        let inc: Double? = if case .apply(let v) = inclineResult { v } else { nil }
        onDone(km, inc)
        dismiss()
    }
}

private struct RestBanner: View {
    private static let uiTesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
    let ends: Date
    let next: String?
    let tint: Color
    let onAdjust: (Int) -> Void
    let onDone: () -> Void
    @State private var endedCount = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(ends.timeIntervalSince(ctx.date).rounded(.up)))
            VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: left > 0 ? "timer" : "bell.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(left > 0 ? "Rest" : "Rest over")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(left > 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Next set")
                        .font(.title2.bold().monospacedDigit())
                        // Under UI tests a per-second animation keeps the app from ever going idle,
                        // and XCTest then waits 60 s on every query while the rest runs.
                        .contentTransition(Self.uiTesting ? .identity : .numericText(countsDown: true))
                }
                Spacer()
                if left > 0 {
                    Button { onAdjust(-15) } label: { Text("−15").monospacedDigit() }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("15 seconds less")
                        .controlSize(.regular)
                        .accessibilityIdentifier("rest.less")
                    Button { onAdjust(15) } label: { Text("+15").monospacedDigit() }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityLabel("15 seconds more")
                        .controlSize(.regular)
                        .accessibilityIdentifier("rest.more")
                }
                Button(left > 0 ? "Skip" : "Done") {
                    onDone()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
            if let next {
                Label("Up next: \(next)", systemImage: "arrow.turn.down.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("rest.next")
            }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .readableColumn(560)
            // Keep the buttons' own ids; only the container is "rest.banner".
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("rest.banner")
            .onChange(of: left) { old, new in
                if old > 0, new == 0 { endedCount += 1 }
            }
            .sensoryFeedback(.warning, trigger: endedCount)
        }
    }
}

/// Local notification so the rest timer still alerts with the phone locked.
@MainActor
enum RestNotifier {
    static let id = "rest-timer"

    static func schedule(at date: Date, title: String = "Rest over", body: String = "Time for your next set.", opens: Module? = .gym) {
        // UI tests must not trigger the system permission alert.
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Through the shared swap: it asks once, checks after the answer if the rest is still
        // running, and skips timers that were cancelled while iOS was asking.
        PendingReminders.replace(prefix: id) { _ in
            guard let delay = RestAlertSchedule.delay(until: date, now: .now, authorized: true) else { return [] }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            if let opens { content.userInfo = ["open": opens.rawValue] }
            return [
                UNNotificationRequest(
                    identifier: id,
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
                ),
            ]
        }
    }

    static func cancel() {
        PendingReminders.clear(prefixes: [id])
        RestLive.end()
    }
}

private extension Array where Element == Double {
    /// Keeps the first of each value, in order.
    func uniqued() -> [Double] {
        var seen = Set<Double>()
        return filter { seen.insert($0).inserted }
    }
}

/// When a finished workout happened and how long it took.
private struct WorkoutDateSheet: View {
    @Bindable var session: WorkoutSession
    /// Runs after the new date is saved.
    var onSaved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var start = Date()
    @State private var minutes = 60
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let startMinute: DateComponents
        let minutes: Int
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            startMinute: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: start),
            minutes: minutes
        )
    }

    private var hasChanges: Bool {
        initial.map { currentSnapshot != $0 } ?? false
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Started", selection: $start, in: ...Date.now)
                Stepper("Took about \(minutes) min", value: $minutes, in: 5...300, step: 5)
            }
            .navigationTitle("Date and time")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .shortcut(.save, when: !confirmDiscard)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                start = session.startedAt
                let length = (session.finishedAt ?? session.startedAt).timeIntervalSince(session.startedAt)
                minutes = max(5, min(300, Int((length / 60 / 5).rounded()) * 5))
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.gym.tint)
        .presentationDetents([.medium])
    }

    /// Moves the workout, keeping each set at the same point inside it.
    private func save() {
        guard !saving else { return }
        saving = true
        let oldLength = max(1, (session.finishedAt ?? session.startedAt).timeIntervalSince(session.startedAt))
        let newLength = TimeInterval(minutes * 60)
        let oldStart = session.startedAt
        for set in session.sets {
            guard let at = set.loggedAt else { continue }
            let offset = at.timeIntervalSince(oldStart)
            set.loggedAt = start.addingTimeInterval(max(0, offset) / oldLength * newLength)
        }
        session.startedAt = start
        session.finishedAt = start.addingTimeInterval(newLength)
        try? context.save()
        onSaved()
        dismiss()
    }
}
