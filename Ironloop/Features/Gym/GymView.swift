import SwiftData
import SwiftUI

@MainActor
@Observable
final class GymViewState {
    static let shared = GymViewState()
    /// The plan day you picked for today; nil follows the rotation.
    var chosenDayID: String?
    /// Minutes you have today, when that's less than the full day; nil does it all.
    var minutesCap: Int?
    /// Exercises swapped for today's workout before starting, keyed by the plan slot's exercise id.
    var swapped: [String: String] = [:]
    private var day = Calendar.current.startOfDay(for: .now)

    private init() {}

    func reset() {
        chosenDayID = nil
        minutesCap = nil
        swapped = [:]
    }

    /// What you chose was for that day only.
    func turned(to now: Date) {
        let today = Calendar.current.startOfDay(for: now)
        guard today != day else { return }
        day = today
        reset()
    }
}

private enum GymRoute: Hashable {
    case plan, library, progress, coach, guide(Exercise)
}

/// Gym module home: next workout from your plan, entry points to plan, exercises and progress.
struct GymView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @Query private var weeks: [GymWeekRecord]
    @State private var showWeek = false
    /// The workout on screen, with its past date when logging an earlier one. Kept in one
    /// value so the cover never opens with the session but without its mode.
    @State private var open: OpenWorkout?

    private struct OpenWorkout: Identifiable {
        let session: WorkoutSession
        var past: WorkoutView.PastLog?
        var id: UUID { session.id }
    }

    private var active: WorkoutSession? {
        get { open?.session }
        nonmutating set { open = newValue.map { OpenWorkout(session: $0) } }
    }
    @State private var loggingPast = false
    @State private var pendingPast: (WorkoutSession, WorkoutView.PastLog)?
    @Bindable private var viewState = GymViewState.shared
    private var chosenDayID: String? {
        get { viewState.chosenDayID }
        nonmutating set { viewState.chosenDayID = newValue }
    }
    /// The muscle builder, with what it opens on. Passed as the sheet's item so the sheet
    /// never sees stale values.
    @State private var focus: FocusRequest?
    @State private var pendingFocus: ProgramDay?
    private var minutesCap: Int? {
        get { viewState.minutesCap }
        nonmutating set { viewState.minutesCap = newValue }
    }
    private var swapped: [String: String] {
        get { viewState.swapped }
        nonmutating set { viewState.swapped = newValue }
    }
    @State private var swappingID: String?

    private struct SwapTarget: Identifiable { let id: String }

    private struct FocusRequest: Identifiable {
        let id = UUID()
        /// Muscles already ticked when the builder opens, and why.
        let areas: Set<FocusArea>
        let note: String?
    }

    /// What one redraw works out once, over every set of every session, and every part of the screen then reads.
    /// Worked out at the top of `body`; a class, so that doing it is no change of state.
    private final class Frame {
        var history: GymHistory?
        var plan: [ProgramDay]?
        var pick: GymCoach.DayPick??
        var nextDay: ProgramDay??
        var todayDay: ProgramDay??
        var tips: [GymCoach.Tip]?
    }
    @State private var frame = Frame()

    private func settleFrame() {
        frame.history = nil; frame.plan = nil; frame.pick = nil; frame.nextDay = nil; frame.todayDay = nil; frame.tips = nil
        frame.history = GymHistory(sessions, effect: effect)
        frame.plan = makePlan()
        frame.pick = .some(history.pickDay(plan))
        frame.nextDay = .some(plan.first { $0.id == chosenDayID } ?? suggestedDay)
        frame.todayDay = .some(makeTodayDay())
        frame.tips = makeTips()
    }

    private var effect: WeekEffect { .of(weeks) }
    private var history: GymHistory { frame.history ?? GymHistory(sessions, effect: effect) }
    private var unfinished: WorkoutSession? { sessions.first(where: \.isOpen) }
    private var plan: [ProgramDay] { frame.plan ?? makePlan() }
    private func makePlan() -> [ProgramDay] {
        let changes = effect
        return days.map { changes.program($0.program) }
    }
    /// The plan day whose muscles have gone longest without work, by what was actually logged.
    private var dayPick: GymCoach.DayPick? {
        if let pick = frame.pick { return pick }
        return history.pickDay(plan)
    }
    private var suggestedDay: ProgramDay? { dayPick?.day }
    /// Today's day: your pick if you made one, otherwise the next in the rotation.
    private var nextDay: ProgramDay? {
        if let next = frame.nextDay { return next }
        return plan.first { $0.id == chosenDayID } ?? suggestedDay
    }
    /// Today's day with any pre-start swaps applied.
    private var effectiveNextDay: ProgramDay? {
        guard let day = nextDay else { return nil }
        guard !swapped.isEmpty else { return day }
        let slots = day.slots.map { slot -> ProgramDay.Slot in
            guard let replacementID = swapped[slot.exerciseID],
                  let replacement = ExerciseLibrary.exercise(replacementID) else { return slot }
            let originalMeasure = ExerciseLibrary.exercise(slot.exerciseID)?.measure
            let prescription = replacement.measure == originalMeasure ? slot.prescription : replacement.measure.defaultPrescription
            return ProgramDay.Slot(exerciseID: replacementID, prescription: prescription, restSeconds: slot.restSeconds)
        }
        return ProgramDay(id: day.id, title: day.title, slots: slots)
    }
    /// Today's day cut to the time you have, if you said you're short on time.
    private var todayDay: ProgramDay? {
        if let today = frame.todayDay { return today }
        return makeTodayDay()
    }
    private func makeTodayDay() -> ProgramDay? {
        guard let day = effectiveNextDay, let minutesCap else { return effectiveNextDay }
        return GymCoach.trim(day, to: minutesCap, status: GymCoach.status(history.done, now: .now))
    }
    private let tint = Module.gym.tint

    var body: some View {
        let _ = DayClock.shared.now
        let _ = settleFrame()
        ScrollView {
            VStack(spacing: 18) {
                hero
                week
                SideBySide {
                    if let unfinished {
                        if !unfinished.exerciseIDs.isEmpty { progressList(unfinished) }
                    } else {
                        if let todayDay, !todayDay.slots.isEmpty { exerciseList(todayDay) }
                    }
                    VStack(spacing: 18) {
                        if unfinished == nil {
                            let shown = tips
                            if !shown.isEmpty { forYou(shown) }
                        }
                        HStack(spacing: 14) {
                            NavigationLink(value: GymRoute.plan) {
                                MiniTile(symbol: "list.bullet.rectangle.fill", title: "Plan", subtitle: planLine)
                            }
                            .accessibilityIdentifier("gym.plan")
                            NavigationLink(value: GymRoute.library) {
                                MiniTile(symbol: "book.fill", title: "Exercises", subtitle: "\(ExerciseLibrary.guided.count) guided · \(ExerciseLibrary.all.count) total")
                            }
                            .accessibilityIdentifier("gym.library")
                        }
                        .buttonStyle(.plain)
                        HStack(spacing: 14) {
                            NavigationLink(value: GymRoute.progress) {
                                MiniTile(symbol: "chart.line.uptrend.xyaxis", title: "Progress", subtitle: progressLine)
                            }
                            .accessibilityIdentifier("gym.progress")
                            NavigationLink(value: GymRoute.coach) {
                                MiniTile(symbol: "sparkles", title: "Ask the coach", subtitle: "Advice from your log")
                            }
                            .accessibilityIdentifier("gym.coach")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Gym")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .navigationDestination(for: GymRoute.self) { route in
            switch route {
            case .plan: PlanView()
            case .library: LibraryView()
            case .progress: GymProgressView()
            case .coach: CoachView()
            case .guide(let ex): ExerciseDetailView(exercise: ex)
            }
        }
        .sheet(isPresented: $showWeek) { GymWeekSheet() }
        // A different day has its own length; start over at the full workout.
        .onChange(of: chosenDayID) { _, _ in
            minutesCap = nil
            swapped = [:]
        }
        .onChange(of: DayClock.shared.now, initial: true) { _, now in viewState.turned(to: now) }
        .fullScreenCover(item: $open, onDismiss: { viewState.reset() }) { item in
            WorkoutView(session: item.session, history: history, past: item.past)
        }
        .sheet(item: Binding(get: { swappingID.map(SwapTarget.init) }, set: { swappingID = $0?.id })) { target in
            NavigationStack {
                SwapExerciseSheet(
                    exerciseID: target.id,
                    used: Set(todayDay?.slots.map(\.exerciseID) ?? []),
                    history: history,
                    canDoLater: false,
                    onPick: { newID in
                        if let original = swapped.first(where: { $0.value == target.id })?.key {
                            swapped[original] = newID
                        } else {
                            swapped[target.id] = newID
                        }
                        swappingID = nil
                    },
                    onLater: {},
                    onCancel: { swappingID = nil }
                )
            }
        }
        .sheet(isPresented: $loggingPast, onDismiss: {
            // Open the set list once the sheet is gone; two covers can't animate at once.
            guard let (session, log) = pendingPast else { return }
            pendingPast = nil
            open = OpenWorkout(session: session, past: log)
        }) {
            LogPastWorkoutSheet(plan: plan, suggested: nextDay) { day, date, duration in
                pendingPast = (start(day), WorkoutView.PastLog(start: date, duration: duration))
                loggingPast = false
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $focus, onDismiss: {
            guard let day = pendingFocus else { return }
            pendingFocus = nil
            active = start(day, fromPlan: false)
        }) { request in
            FocusWorkoutSheet(history: history, initialAreas: request.areas, note: request.note, onStart: { day in
                pendingFocus = day
                focus = nil
            }, onSave: { day in
                GymSeed.addDays([day], context: context)
            })
        }
    }

    /// The changes proposed for this week, until they are decided.
    @ViewBuilder
    private var week: some View {
        if unfinished == nil, let found = GymWeekDoer.review(weeks, sessions: sessions, days: days), !found.answered {
            let monday = WeekClock.monday(of: .now)
            GymWeekCard(review: found.review, trainedThisWeek: sessions.contains { $0.isFinished && $0.startedAt >= monday }) { showWeek = true }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(unfinished != nil ? "IN PROGRESS" : (nextDay?.id == suggestedDay?.id ? "NEXT UP" : "TODAY"))
                    .font(.caption.weight(.bold))
                    .opacity(0.8)
                Text(heroTitle).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.7)
                Text(heroSubtitle)
                    .font(.subheadline)
                    .opacity(0.85)
                if unfinished == nil, chosenDayID == nil, let reason = dayPick?.reason {
                    Label(reason, systemImage: "sparkles")
                        .font(.footnote.weight(.medium))
                        .padding(.top, 2)
                        .accessibilityIdentifier("gym.pickReason")
                }
            }
            if unfinished == nil {
                VStack(alignment: .leading, spacing: 10) {
                    if plan.count > 1 { dayChips }
                    dayTools
                }
            }
            HStack(spacing: 10) {
                Button {
                    active = unfinished ?? start(todayDay)
                } label: {
                    Label(unfinished == nil ? "Start workout" : "Resume", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(.white, in: Capsule())
                        .foregroundStyle(tint)
                }
                .accessibilityIdentifier(unfinished == nil ? "gym.start" : "gym.resume")
                if unfinished == nil {
                    Menu {
                        if plan.count == 1, let day = plan.first {
                            Button(day.title.isEmpty ? "Untitled day" : day.title) { active = start(day) }
                        }
                        Button { active = start(nil) } label: { Label("Empty workout", systemImage: "plus") }
                        Button { loggingPast = true } label: { Label("Log a past workout", systemImage: "calendar.badge.clock") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.headline)
                            .frame(width: 50, height: 50)
                            .background(.white.opacity(0.25), in: Circle())
                    }
                    .accessibilityLabel("Start a different workout")
                    .accessibilityIdentifier("gym.startMenu")
                }
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [tint, .red.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }

    /// Every plan day as a single scrollable row of chips, keeping today's exercises above the fold.
    private var dayChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(plan.enumerated()), id: \.element.id) { i, day in
                        let selected = day.id == nextDay?.id
                        Button {
                            withAnimation(.snappy) { chosenDayID = day.id == suggestedDay?.id ? nil : day.id }
                        } label: {
                            Text(day.title.isEmpty ? "Untitled day" : day.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.22)), in: Capsule())
                                .foregroundStyle(selected ? AnyShapeStyle(tint) : AnyShapeStyle(.white))
                        }
                        .buttonStyle(.plain)
                        .id(day.id)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("gym.day.\(i)")
                    }
                }
            }
            .contentMargins(.horizontal, 22, for: .scrollContent)
            .padding(.horizontal, -22)
            .onChange(of: nextDay?.id, initial: true) { _, id in
                if let id { withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    /// What changes today's day, below the days themselves: side by side, or one under the other when that is too wide.
    private var dayTools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { focusTool; timeTool }
            VStack(alignment: .leading, spacing: 4) { focusTool; timeTool }
        }
    }

    private var focusTool: some View {
        Button { openFocus() } label: { toolLabel("Pick muscles", "slider.horizontal.3") }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gym.focus")
    }

    private func toolLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            .foregroundStyle(.white)
    }

    /// "Short on time?": cuts today's day to fit, keeping what's waited longest.
    @ViewBuilder
    private var timeTool: some View {
        if let day = effectiveNextDay, !day.slots.isEmpty, !GymCoach.shorterLengths(for: day).isEmpty {
            Menu {
                Picker("Time you have", selection: $viewState.minutesCap) {
                    Text("Full workout, about \(GymPlan.estimatedMinutes(day)) min").tag(Int?.none)
                    ForEach(GymCoach.shorterLengths(for: day), id: \.self) { m in
                        Text("\(m) min").tag(Int?.some(m))
                    }
                }
            } label: {
                toolLabel(minutesCap.map { "\($0) min today" } ?? "Short on time?", minutesCap == nil ? "clock" : "clock.fill")
            }
            .accessibilityLabel(minutesCap.map { "Time you have: \($0) minutes" } ?? "Short on time?")
            .accessibilityIdentifier("gym.time")
        }
    }

    private var heroTitle: String {
        if let unfinished { return WorkoutView.title(of: unfinished, days: plan) }
        return nextDay?.title ?? "Empty workout"
    }

    private var heroSubtitle: String {
        if let unfinished {
            let n = unfinished.sets.filter(\.done).count
            return "\(n) of \(unfinished.sets.count) sets done"
        }
        guard let nextDay = effectiveNextDay, let today = todayDay, !today.slots.isEmpty else { return "Add exercises as you go, or set up a plan." }
        let line = "\(today.slots.count) exercises · about \(GymPlan.estimatedMinutes(today)) min"
        return minutesCap == nil ? line : line + " · cut from \(GymPlan.estimatedMinutes(nextDay))"
    }

    private func exerciseList(_ day: ProgramDay) -> some View {
        Card(padding: 6) {
            VStack(spacing: 0) {
                let rows = day.slots.compactMap { slot in ExerciseLibrary.exercise(slot.exerciseID).map { (slot, $0) } }
                ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, row in
                    let slot = row.0, ex = row.1
                    // Tap an exercise for its form guide before you start, or swap it for today.
                    HStack(spacing: 8) {
                        NavigationLink(value: GymRoute.guide(ex)) {
                            HStack(spacing: 14) {
                                ExerciseThumb(exercise: ex, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ex.name).font(.body.weight(.medium))
                                    Text(TargetFormat.short(history.target(for: slot), prescription: slot.prescription, measure: ex.measure))
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gym.exercise.\(i)")
                        Button { swappingID = slot.exerciseID } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Swap \(ex.name)")
                        .accessibilityIdentifier("gym.swap.\(i)")
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                    .padding(.vertical, 6)
                    .contextMenu {
                        Button("Swap for today", systemImage: "arrow.triangle.2.circlepath") { swappingID = slot.exerciseID }
                    }
                    if i < rows.count - 1 {
                        Divider().padding(.leading, 66)
                    }
                }
            }
        }
    }

    /// The workout in progress: every exercise with how many sets are done. Tap to resume.
    private func progressList(_ session: WorkoutSession) -> some View {
        let ids = session.exerciseIDs.filter { ExerciseLibrary.exercise($0) != nil && !session.sets(for: $0).isEmpty }
        let current = ids.first { id in session.sets(for: id).contains { !$0.done } }
        return Card(padding: 6) {
            VStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                    let ex = ExerciseLibrary.exercise(id)!
                    let sets = session.sets(for: id)
                    let done = sets.filter(\.done).count
                    let complete = done == sets.count
                    HStack(spacing: 14) {
                        // The photo opens the form guide; the rest of the row resumes.
                        NavigationLink(value: GymRoute.guide(ex)) { ExerciseThumb(exercise: ex, size: 40) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Form guide for \(ex.name)")
                            .accessibilityIdentifier("gym.progressGuide.\(i)")
                        Button { active = session } label: {
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ex.name).font(.body.weight(id == current ? .semibold : .medium))
                                    Text(id == current ? "Up now · \(done) of \(sets.count) sets" : "\(done) of \(sets.count) sets")
                                        .font(.footnote.monospacedDigit())
                                        .foregroundStyle(id == current ? tint : .secondary)
                                }
                                Spacer()
                                if complete {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gym.resumeRow.\(i)")
                    }
                    .opacity(complete ? 0.6 : 1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    if i < ids.count - 1 {
                        Divider().padding(.leading, 66)
                    }
                }
            }
        }
    }

    /// Opens the builder with the suggested muscles ticked, or the ones given.
    private func openFocus(_ areas: Set<FocusArea>? = nil) {
        if let areas {
            focus = FocusRequest(areas: areas, note: nil)
        } else {
            let done = history.done
            let areas = GymCoach.suggestedAreas(GymCoach.status(done, now: .now), hasHistory: !done.isEmpty)
            focus = FocusRequest(areas: areas, note: areas.isEmpty ? nil : "Suggested from your log: the muscles you've gone longest without working.")
        }
    }

    private var tips: [GymCoach.Tip] { frame.tips ?? makeTips() }

    private func makeTips() -> [GymCoach.Tip] {
        let done = history.done
        let up = (todayDay?.slots ?? []).compactMap { slot -> String? in
            guard let ex = ExerciseLibrary.exercise(slot.exerciseID),
                  ex.measure == .weightReps,
                  history.target(for: slot).reason == .addWeight else { return nil }
            return ex.name
        }
        // A stuck lift is dealt with once a week, in "Your week".
        return GymCoach.tips(done, status: GymCoach.status(done, now: .now), weightUp: up, now: .now).filter {
            if case .stalled(let id) = $0.kind { return !stuckHandled.contains(id) }
            return true
        }
    }

    private var stuckHandled: Set<String> {
        Set((GymWeekDoer.review(weeks, sessions: sessions, days: days)?.review.changes ?? []).compactMap(\.exerciseID))
    }

    /// A few short tips from your log. Tips about a muscle open the builder for it.
    private func forYou(_ tips: [GymCoach.Tip]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("For you").font(.headline).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(tips.enumerated()), id: \.element.id) { i, tip in
                        tipRow(tip).accessibilityIdentifier("gym.tip.\(i)")
                        if i < tips.count - 1 {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tipRow(_ tip: GymCoach.Tip) -> some View {
        let row = HStack(spacing: 14) {
            Image(systemName: tip.symbol)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 32)
            Text(tip.text)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        if case .neglected(let area) = tip.kind {
            Button { openFocus([area]) } label: {
                HStack(spacing: 0) {
                    row
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, 12)
                }
            }
            .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var planLine: String {
        days.isEmpty ? "Not set up" : "\(days.count) day\(days.count == 1 ? "" : "s")"
    }

    private var progressLine: String {
        let n = history.sessions.count
        return n == 0 ? "No workouts yet" : "\(n) workout\(n == 1 ? "" : "s") done"
    }

    /// Starts a workout for a plan day, or an empty one. A built-on-the-spot workout
    /// isn't a plan day, so it doesn't move the rotation.
    private func start(_ day: ProgramDay?, fromPlan: Bool = true) -> WorkoutSession {
        let session = WorkoutSession(dayID: fromPlan ? (day?.id ?? GymPlan.freeDayID) : GymPlan.freeDayID)
        session.title = day?.title ?? "Workout"
        context.insert(session)
        // The plan's own day, before anything was swapped or cut for today.
        if fromPlan, let full = plan.first(where: { $0.id == session.dayID }) { session.remember(plan: full) }
        for slot in day?.slots ?? [] {
            WorkoutView.addSets(to: session, exerciseID: slot.exerciseID, prescription: slot.prescription, history: history)
        }
        StaleWorkout.recordInitial(session)
        try? context.save()
        return session
    }
}

private struct MiniTile: View {
    let symbol: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(symbol: symbol, tint: Module.gym.tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

enum TargetFormat {
    static func weight(_ kg: Double) -> String {
        WeightUnit.current.format(kg)
    }

    static func short(_ t: Target, prescription p: Prescription, measure: Exercise.Measure) -> String {
        switch measure {
        case .seconds: return "\(p.sets) × \(t.reps) sec"
        case .minutes: return "\(p.sets) × \(t.reps) min"
        case .reps: return "\(p.sets) × \(t.reps) reps"
        case .weightReps:
            return t.reason == .firstTime ? "\(p.label) · pick a weight" : "\(p.sets) × \(t.reps) · \(weight(t.weight))"
        }
    }
}

/// Pick when an earlier workout happened, which day it was and how long it took; the set
/// list opens next so you can tick off what you did.
private struct LogPastWorkoutSheet: View {
    let plan: [ProgramDay]
    let suggested: ProgramDay?
    let onStart: (ProgramDay?, Date, TimeInterval) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
    @State private var dayID: String = GymPlan.freeDayID
    @State private var minutes = 60
    @State private var saving = false

    private var day: ProgramDay? { plan.first { $0.id == dayID } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("When", selection: $date, in: ...Date.now)
                        .accessibilityIdentifier("past.date")
                    Picker("Workout", selection: $dayID) {
                        ForEach(plan) { d in Text(d.title.isEmpty ? "Untitled day" : d.title).tag(d.id) }
                        Text("Empty workout").tag(GymPlan.freeDayID)
                    }
                    Stepper("Took about \(minutes) min", value: $minutes, in: 10...240, step: 5)
                } footer: {
                    Text("Next you tick off the sets you did and adjust weights. It goes into your history and progress on that date.")
                }
            }
            .navigationTitle("Log a past workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") {
                        guard !saving else { return }
                        saving = true
                        onStart(day, date, TimeInterval(minutes * 60))
                    }
                        .fontWeight(.semibold)
                        .keyboardShortcut(.save)
                        .accessibilityIdentifier("past.next")
                }
            }
            .onAppear {
                guard let d = suggested ?? plan.first else { return }
                dayID = d.id
                minutes = GymPlan.estimatedMinutes(d)
            }
            .onChange(of: dayID) { _, _ in
                if let day { minutes = GymPlan.estimatedMinutes(day) }
            }
        }
        .tint(Module.gym.tint)
    }
}
