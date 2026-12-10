import SwiftData
import SwiftUI

/// Gym module home: next workout, entry points to library and progress.
struct GymView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @State private var active: WorkoutSession?

    private var history: GymHistory { GymHistory(sessions) }
    private var unfinished: WorkoutSession? { sessions.first { !$0.isFinished } }
    private var nextDay: ProgramDay { BeginnerProgram.nextDay(afterLast: history.lastDayID) }
    private let tint = Module.gym.tint

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                exerciseList
                HStack(spacing: 14) {
                    NavigationLink { LibraryView() } label: {
                        MiniTile(symbol: "book.fill", title: "Form guides", subtitle: "\(ExerciseLibrary.all.count) exercises")
                    }
                    .accessibilityIdentifier("gym.library")
                    NavigationLink { GymProgressView() } label: {
                        MiniTile(symbol: "chart.line.uptrend.xyaxis", title: "Progress", subtitle: progressLine)
                    }
                    .accessibilityIdentifier("gym.progress")
                }
                .buttonStyle(.plain)
                NavigationLink { CoachView() } label: {
                    HStack(spacing: 14) {
                        IconBadge(symbol: "sparkles", tint: tint, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ask the coach").font(.headline)
                            Text("Advice based on your workouts").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gym.coach")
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
                Text(nextDayTitle).font(.largeTitle.bold())
                Text("\(nextDay.slots.count) exercises · about 50 min")
                    .font(.subheadline)
                    .opacity(0.85)
            }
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
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [tint, .red.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }

    private var nextDayTitle: String {
        if let unfinished { return BeginnerProgram.days.first { $0.id == unfinished.dayID }?.title ?? "Workout" }
        return nextDay.title
    }

    private var exerciseList: some View {
        Card(padding: 6) {
            VStack(spacing: 0) {
                ForEach(Array(nextDay.slots.enumerated()), id: \.element.id) { i, slot in
                    if let ex = ExerciseLibrary.exercise(slot.exerciseID) {
                        HStack(spacing: 14) {
                            IconBadge(symbol: CategoryStyle.symbol(ex.category), tint: tint, size: 36)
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
                        if i < nextDay.slots.count - 1 {
                            Divider().padding(.leading, 62)
                        }
                    }
                }
            }
        }
    }

    private var progressLine: String {
        let n = history.sessions.count
        return n == 0 ? "No workouts yet" : "\(n) workout\(n == 1 ? "" : "s") done"
    }

    private func start(_ day: ProgramDay) -> WorkoutSession {
        let session = WorkoutSession(dayID: day.id)
        context.insert(session)
        for slot in day.slots {
            let target = history.target(for: slot)
            for i in 0..<slot.prescription.sets {
                session.sets.append(LoggedSet(exerciseID: slot.exerciseID, index: i, weight: target.weight, reps: target.reps))
            }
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

enum CategoryStyle {
    static func symbol(_ c: Exercise.Category) -> String {
        switch c {
        case .legs: "figure.strengthtraining.functional"
        case .push: "figure.strengthtraining.traditional"
        case .pull: "figure.rower"
        case .core: "figure.core.training"
        }
    }
}

enum TargetFormat {
    static func weight(_ kg: Double) -> String {
        kg.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(kg)) kg" : String(format: "%.1f kg", kg)
    }

    static func short(_ t: Target, prescription p: Prescription, measure: Exercise.Measure) -> String {
        switch measure {
        case .seconds: return "\(p.sets) × \(t.reps) sec"
        case .reps: return "\(p.sets) × \(t.reps) reps"
        case .weightReps:
            return t.reason == .firstTime ? "\(p.label) · pick a weight" : "\(p.sets) × \(t.reps) · \(weight(t.weight))"
        }
    }
}
