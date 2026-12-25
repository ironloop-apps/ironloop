import SwiftData
import SwiftUI

/// "Ask the coach": a question plus a compact summary of recent workouts goes to the
/// user's own server, which asks Claude. Nothing else leaves the phone.
struct CoachView: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @State private var question = ""
    @State private var answer: String?
    @State private var error: String?
    @State private var asking = false
    @State private var task: Task<Void, Never>?
    @FocusState private var focused: Bool

    private let tint = Module.gym.tint
    private let suggestions = [
        "Should I add weight on squats next time?",
        "My lower back felt tight after deadlifts. What should I change?",
        "I only have 30 minutes today. What should I do?",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Ask about your training…", text: $question, axis: .vertical)
                            .lineLimit(2...5)
                            .focused($focused)
                            .onReturnSubmit { task = Task { await ask() } }
                            .accessibilityIdentifier("coach.field")
                        HStack {
                            Text("Shares your last 6 workouts with your server.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                task = Task { await ask() }
                            } label: {
                                if asking { ProgressView() } else { Text("Ask").fontWeight(.semibold) }
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty || asking)
                        }
                    }
                }
                if asking {
                    CarryOnNote().padding(.horizontal, 4)
                }
                if answer == nil && error == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Try").font(.headline).padding(.leading, 4)
                        ForEach(suggestions, id: \.self) { s in
                            Button { question = s } label: {
                                Text(s).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let answer {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Coach", systemImage: "sparkles").font(.headline).foregroundStyle(tint)
                            Text(answer)
                        }
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                }
                Text("Advice is general. For pain beyond normal soreness, stop the exercise and see a doctor or physio.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Ask the coach")
        .tint(tint)
        .onDisappear {
            task?.cancel()
            task = nil
        }
    }

    private func ask() async {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking else { return }
        focused = false
        asking = true
        error = nil
        defer { asking = false }
        do {
            answer = try await ServerAPI.gymAdvice(question: q, history: GymHistory(sessions).coachSummary()).answer
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension GymHistory {
    /// Compact text summary of the last few finished sessions.
    func coachSummary(_ count: Int = 6) -> [[String: String]] {
        let unit = WeightUnit.current
        return sessions.prefix(count).map { s in
            let lines = Dictionary(grouping: s.sets.filter(\.done), by: \.exerciseID).map { id, sets -> String in
                let exercise = ExerciseLibrary.exercise(id)
                let name = exercise?.name ?? id
                // Timed and plain-rep exercises are not weights: "45 s", "12 reps", "20 min".
                let parts = sets.sorted { $0.index < $1.index }.map { set -> String in
                    switch exercise?.measure {
                    case .seconds: return "\(set.reps) s"
                    case .minutes: return CardioFormat.line(minutes: set.reps, km: set.distanceKm, incline: set.incline)
                    case .reps: return "\(set.reps) reps"
                    default: return set.weight > 0 ? "\(unit.format(set.weight))×\(set.reps)" : "\(set.reps) reps"
                    }
                }
                return "\(name): \(parts.joined(separator: ", "))"
            }
            return ["date": s.startedAt.formatted(date: .abbreviated, time: .omitted), "sets": lines.sorted().joined(separator: "; ")]
        }
    }
}
