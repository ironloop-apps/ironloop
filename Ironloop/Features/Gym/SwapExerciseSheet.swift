import SwiftUI

/// Swapping mid-workout, usually because the machine is taken: other ways to do the same
/// movement, then other exercises for the same muscle. Ones you've done before come first,
/// with what you did last time; their weights carry on. Or put it off until later.
struct SwapExerciseSheet: View {
    let exerciseID: String
    /// Exercises already in today's workout; not offered again.
    let used: Set<String>
    let history: GymHistory
    /// Shown while there are other exercises still to do after this one.
    let canDoLater: Bool
    let onPick: (String) -> Void
    let onLater: () -> Void
    let onCancel: () -> Void

    @State private var isFront = false
    @State private var search = ""

    private var familiar: [String: Int] {
        FocusWorkout.familiarity(history.sessions.map { $0.sets.filter(\.done).map(\.exerciseID) })
    }

    private var alternatives: FocusWorkout.Alternatives {
        FocusWorkout.alternatives(for: exerciseID, excluding: used, familiar: familiar)
    }

    private var searchResults: [Exercise] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let familiar = self.familiar
        return ExerciseLibrary.all
            .filter { $0.id != exerciseID && !used.contains($0.id) && $0.matches(q) }
            .sorted { (familiar[$0.id] ?? 0) > (familiar[$1.id] ?? 0) }
    }

    var body: some View {
        let alt = alternatives
        let results = searchResults
        List {
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                if results.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    Section("\(results.count) found") {
                        ForEach(results) { row($0.id) }
                    }
                }
            } else {
                if canDoLater {
                    Section {
                        Button(action: onLater) {
                            Label("Do it later", systemImage: "arrow.uturn.down")
                        }
                        .accessibilityIdentifier("swap.later")
                    } footer: {
                        Text("Moves it to the end of today's workout, for when the machine is free.")
                    }
                }
                if !alt.sameMove.isEmpty {
                    Section("Same movement") {
                        ForEach(alt.sameMove, id: \.self) { row($0) }
                    }
                }
                if !alt.sameMuscle.isEmpty {
                    Section("Same muscle") {
                        ForEach(alt.sameMuscle, id: \.self) { row($0) }
                    }
                }
                Section {
                    NavigationLink {
                        LibraryView { ex in onPick(ex.id) }
                    } label: {
                        Label("All exercises", systemImage: "book")
                    }
                    .accessibilityIdentifier("swap.all")
                }
            }
        }
        .searchable(text: $search, prompt: "Search exercises")
        .navigationTitle(ExerciseLibrary.exercise(exerciseID).map { "Instead of \($0.name)" } ?? "Swap exercise")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Module.gym.tint)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
                    .shortcut(.cancelAction, when: isFront)
            }
        }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
    }

    @ViewBuilder
    private func row(_ id: String) -> some View {
        if let ex = ExerciseLibrary.exercise(id) {
            Button { onPick(id) } label: {
                HStack(spacing: 14) {
                    ExerciseThumb(exercise: ex, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ex.name).foregroundStyle(.primary)
                        Text(lastLine(ex) ?? "Not done yet")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("swap.\(id)")
        }
    }

    /// "Last time 3 × 10 · 14 kg", from your most recent session with it.
    private func lastLine(_ ex: Exercise) -> String? {
        guard let last = history.history(of: ex.id).first,
              let top = last.sets.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) else { return nil }
        let n = last.sets.count
        switch ex.measure {
        case .weightReps: return "Last time \(n) × \(top.reps) · \(TargetFormat.weight(top.weight))"
        case .reps: return "Last time \(n) × \(top.reps) reps"
        case .seconds: return "Last time \(n) × \(top.reps) sec"
        case .minutes: return "Last time " + CardioFormat.line(minutes: top.reps, km: top.km, incline: top.incline)
        }
    }
}
