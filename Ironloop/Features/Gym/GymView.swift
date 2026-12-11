import SwiftData
import SwiftUI

/// Gym module home: next workout from your plan, entry points to plan, exercises and progress.
struct GymView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @State private var active: WorkoutSession?

    private var history: GymHistory { GymHistory(sessions) }
    private var unfinished: WorkoutSession? { sessions.first { !$0.isFinished } }
    private var plan: [ProgramDay] { days.map(\.program) }
    private var nextDay: ProgramDay? { GymPlan.nextDay(plan, afterLast: history.lastDayID) }
    private let tint = Module.gym.tint

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                if let unfinished {
                    if !unfinished.exerciseIDs.isEmpty { progressList(unfinished) }
                } else if let nextDay, !nextDay.slots.isEmpty {
                    exerciseList(nextDay)
                }
                HStack(spacing: 14) {
                    NavigationLink { PlanView() } label: {
                        MiniTile(symbol: "list.bullet.rectangle.fill", title: "Plan", subtitle: planLine)
                    }
                    .accessibilityIdentifier("gym.plan")
                    NavigationLink { LibraryView() } label: {
                        MiniTile(symbol: "book.fill", title: "Exercises", subtitle: "\(ExerciseLibrary.guided.count) guided · \(ExerciseLibrary.all.count) total")
                    }
                    .accessibilityIdentifier("gym.library")
                }
                .buttonStyle(.plain)
                HStack(spacing: 14) {
                    NavigationLink { GymProgressView() } label: {
                        MiniTile(symbol: "chart.line.uptrend.xyaxis", title: "Progress", subtitle: progressLine)
                    }
                    .accessibilityIdentifier("gym.progress")
                    NavigationLink { CoachView() } label: {
                        MiniTile(symbol: "sparkles", title: "Ask the coach", subtitle: "Advice from your log")
                    }
                    .accessibilityIdentifier("gym.coach")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .moduleBackground()
        .navigationTitle("Gym")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .fullScreenCover(item: $active) { session in
            WorkoutView(session: session, history: history)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(unfinished == nil ? "NEXT UP" : "IN PROGRESS")
                    .font(.caption.weight(.bold))
                    .opacity(0.8)
                Text(heroTitle).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.7)
                Text(heroSubtitle)
                    .font(.subheadline)
                    .opacity(0.85)
            }
            HStack(spacing: 10) {
                Button {
                    active = unfinished ?? start(nextDay)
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
                        ForEach(plan) { day in
                            Button(day.title.isEmpty ? "Untitled day" : day.title) { active = start(day) }
                        }
                        Divider()
                        Button { active = start(nil) } label: { Label("Empty workout", systemImage: "plus") }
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

    private var heroTitle: String {
        if let unfinished { return WorkoutView.title(of: unfinished, days: plan) }
        return nextDay?.title ?? "Empty workout"
    }

    private var heroSubtitle: String {
        if let unfinished {
            let n = unfinished.sets.filter(\.done).count
            return "\(n) of \(unfinished.sets.count) sets done"
        }
        guard let nextDay, !nextDay.slots.isEmpty else { return "Add exercises as you go, or set up a plan." }
        return "\(nextDay.slots.count) exercises · about \(GymPlan.estimatedMinutes(nextDay)) min"
    }

    private func exerciseList(_ day: ProgramDay) -> some View {
        Card(padding: 6) {
            VStack(spacing: 0) {
                let rows = day.slots.compactMap { slot in ExerciseLibrary.exercise(slot.exerciseID).map { (slot, $0) } }
                ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, row in
                    let slot = row.0, ex = row.1
                    HStack(spacing: 14) {
                        ExerciseThumb(exercise: ex, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ex.name).font(.body.weight(.medium))
                            Text(TargetFormat.short(history.target(for: slot), prescription: slot.prescription, measure: ex.measure))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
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
        return Button { active = session } label: {
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                        let ex = ExerciseLibrary.exercise(id)!
                        let sets = session.sets(for: id)
                        let done = sets.filter(\.done).count
                        let complete = done == sets.count
                        HStack(spacing: 14) {
                            ExerciseThumb(exercise: ex, size: 40)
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
        .buttonStyle(.plain)
        .accessibilityIdentifier("gym.progressList")
    }

    private var planLine: String {
        days.isEmpty ? "Not set up" : "\(days.count) day\(days.count == 1 ? "" : "s")"
    }

    private var progressLine: String {
        let n = history.sessions.count
        return n == 0 ? "No workouts yet" : "\(n) workout\(n == 1 ? "" : "s") done"
    }

    /// Starts a workout for a plan day, or an empty one.
    private func start(_ day: ProgramDay?) -> WorkoutSession {
        let session = WorkoutSession(dayID: day?.id ?? GymPlan.freeDayID)
        session.title = day?.title ?? "Workout"
        context.insert(session)
        for slot in day?.slots ?? [] {
            WorkoutView.addSets(to: session, exerciseID: slot.exerciseID, prescription: slot.prescription, history: history)
        }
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
        kg.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(kg)) kg" : String(format: "%.1f kg", kg)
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
