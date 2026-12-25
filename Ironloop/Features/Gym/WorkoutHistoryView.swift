import SwiftData
import SwiftUI

/// Every finished workout, newest first, by month. Tap one to change its sets or date;
/// swipe to delete.
struct WorkoutHistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @State private var open: WorkoutSession?
    @State private var deleting: WorkoutSession?

    private var finished: [WorkoutSession] { sessions.filter(\.isFinished) }

    private var months: [(title: String, items: [WorkoutSession])] {
        var out: [(String, [WorkoutSession])] = []
        for s in finished {
            let title = s.startedAt.formatted(.dateTime.month(.wide).year())
            if out.last?.0 == title { out[out.count - 1].1.append(s) } else { out.append((title, [s])) }
        }
        return out
    }

    var body: some View {
        List {
            if finished.isEmpty {
                ContentUnavailableView("No workouts yet", systemImage: "dumbbell",
                                       description: Text("Finished workouts show up here."))
            }
            ForEach(months, id: \.title) { month in
                Section(month.title) {
                    ForEach(month.items) { s in
                        Button { open = s } label: { row(s) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("history.\(s.startedAt.formatted(.iso8601.year().month().day()))")
                            // Not onDelete, which takes the row away before the question is answered.
                            .swipeActions {
                                Button("Delete", systemImage: "trash") { deleting = s }.tint(.red)
                            }
                            .confirmationDialog(
                                "Delete this workout?",
                                isPresented: Binding(
                                    get: { deleting?.id == s.id },
                                    set: { if !$0 && deleting?.id == s.id { deleting = nil } }
                                ),
                                titleVisibility: .visible
                            ) {
                                Button("Delete workout", role: .destructive) {
                                    deleting = nil
                                    HealthWorkouts.remove(id: s.id)
                                    context.delete(s)
                                    try? context.save()
                                }
                                Button("Keep it", role: .cancel) {}
                            } message: {
                                Text("It leaves your history and progress charts.")
                            }
                    }
                }
            }
        }
        .navigationTitle("Workouts")
        .tint(Module.gym.tint)
        .fullScreenCover(item: $open) { s in
            WorkoutView(session: s, history: GymHistory(sessions))
        }
    }

    private func row(_ s: WorkoutSession) -> some View {
        let done = s.sets.filter(\.done)
        let minutes = Int(((s.finishedAt ?? s.startedAt).timeIntervalSince(s.startedAt) / 60).rounded())
        let km = s.distanceKm
        let names = s.exerciseIDs.filter { id in done.contains { $0.exerciseID == id } }
            .compactMap { ExerciseLibrary.exercise($0)?.name }
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(WorkoutView.title(of: s, days: days.map(\.program))).font(.headline)
                Spacer()
                Text(s.startedAt.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("\(done.count) set\(done.count == 1 ? "" : "s") · \(minutes) min" + (km > 0 ? " · \(CardioFormat.distance(km))" : ""))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            if !names.isEmpty {
                Text(names.joined(separator: ", "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
