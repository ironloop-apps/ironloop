import SwiftData
import SwiftUI
import UserNotifications

/// Logs a session set by set, with a rest timer after each completed set.
struct WorkoutView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var session: WorkoutSession
    let history: GymHistory

    @State private var restEnds: Date?
    @State private var guide: Exercise?
    @State private var confirmFinish = false

    private let tint = Module.gym.tint

    private var day: ProgramDay {
        BeginnerProgram.days.first { $0.id == session.dayID } ?? BeginnerProgram.dayA
    }

    private var doneCount: Int { session.sets.filter(\.done).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    progressHeader
                    ForEach(day.slots) { slot in
                        if let ex = ExerciseLibrary.exercise(slot.exerciseID) {
                            ExerciseCard(
                                exercise: ex,
                                target: history.target(for: slot),
                                sets: session.sets(for: ex.id),
                                onGuide: { guide = ex },
                                onToggle: { completed in
                                    if completed { startRest() }
                                    try? context.save()
                                }
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
            }
            .moduleBackground()
            .navigationTitle(day.title)
            .navigationBarTitleDisplayMode(.inline)
            .tint(tint)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { confirmFinish = true }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("workout.finish")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let restEnds {
                    RestBanner(ends: restEnds, tint: tint) { self.restEnds = nil }
                        .tint(tint)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: restEnds)
            .sheet(item: $guide) { ex in
                NavigationStack {
                    ExerciseDetailView(exercise: ex)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { guide = nil }.fontWeight(.semibold)
                            }
                        }
                }
            }
            .confirmationDialog("Finish workout?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Finish and save") { finish() }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("\(doneCount) of \(session.sets.count) sets done.")
            }
        }
    }

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(doneCount) of \(session.sets.count) sets")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(session.startedAt, style: .timer)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(doneCount), total: Double(max(session.sets.count, 1)))
                .tint(tint)
        }
        .padding(.top, 8)
    }

    private func startRest() {
        let end = Date().addingTimeInterval(TimeInterval(BeginnerProgram.restSeconds))
        restEnds = end
        RestNotifier.schedule(at: end)
    }

    private func finish() {
        // Sets never ticked off are dropped so they do not count as history.
        for set in session.sets where !set.done {
            context.delete(set)
        }
        session.finishedAt = .now
        try? context.save()
        RestNotifier.cancel()
        dismiss()
    }
}

private struct ExerciseCard: View {
    let exercise: Exercise
    let target: Target
    let sets: [LoggedSet]
    let onGuide: () -> Void
    let onToggle: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).font(.title3.bold())
                    Text(target.note).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onGuide) {
                    Image(systemName: "info.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                }
                .accessibilityLabel("Form guide")
                .accessibilityIdentifier("guide.\(exercise.id)")
            }
            VStack(spacing: 8) {
                ForEach(sets) { set in
                    SetRow(set: set, exercise: exercise, onToggle: onToggle)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct SetRow: View {
    @Bindable var set: LoggedSet
    let exercise: Exercise
    let onToggle: (Bool) -> Void

    private var tint: Color { Module.gym.tint }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(set.index + 1)")
                .font(.footnote.bold())
                .frame(width: 26, height: 26)
                .background(Color(.tertiarySystemFill), in: Circle())
            if exercise.measure == .weightReps {
                Stepper(value: $set.weight, step: max(exercise.increment, 0.5), unit: "kg", id: "w.\(exercise.id).\(set.index)")
            }
            Stepper(
                value: Binding(get: { Double(set.reps) }, set: { set.reps = max(0, Int($0)) }),
                step: exercise.measure == .seconds ? 5 : 1,
                unit: exercise.measure == .seconds ? "sec" : "reps",
                id: "r.\(exercise.id).\(set.index)"
            )
            Spacer(minLength: 0)
            Button {
                set.done.toggle()
                set.loggedAt = set.done ? .now : nil
                onToggle(set.done)
            } label: {
                Image(systemName: "checkmark")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(set.done ? tint : Color(.tertiarySystemFill), in: Circle())
                    .foregroundStyle(set.done ? .white : .secondary)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: set.done)
            .accessibilityLabel(set.done ? "Set done" : "Mark set done")
            .accessibilityIdentifier("done.\(exercise.id).\(set.index)")
        }
        .opacity(set.done ? 0.75 : 1)
    }

    /// Pill-shaped − value + control.
    private struct Stepper: View {
        @Binding var value: Double
        let step: Double
        let unit: String
        let id: String

        var body: some View {
            HStack(spacing: 0) {
                Button { value = max(0, value - step) } label: {
                    Image(systemName: "minus").frame(width: 30, height: 36)
                }
                VStack(spacing: -2) {
                    Text(display).font(.callout.weight(.semibold).monospacedDigit()).accessibilityIdentifier(id)
                    Text(unit).font(.caption2).foregroundStyle(.secondary)
                }
                .frame(minWidth: 38)
                Button { value += step } label: {
                    Image(systemName: "plus").frame(width: 30, height: 36)
                }
            }
            .font(.footnote.weight(.bold))
            .buttonStyle(.plain)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }

        private var display: String {
            value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
        }
    }
}

private struct RestBanner: View {
    let ends: Date
    let tint: Color
    let onDone: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(ends.timeIntervalSince(ctx.date).rounded(.up)))
            HStack(spacing: 14) {
                Image(systemName: left > 0 ? "timer" : "bell.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 0) {
                    Text(left > 0 ? "Rest" : "Rest over")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(left > 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Next set")
                        .font(.title2.bold().monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                }
                Spacer()
                Button(left > 0 ? "Skip" : "Done") {
                    RestNotifier.cancel()
                    onDone()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .accessibilityIdentifier("rest.banner")
        }
    }
}

/// Local notification so the rest timer still alerts with the phone locked.
enum RestNotifier {
    private static let id = "rest-timer"

    static func schedule(at date: Date) {
        // UI tests must not trigger the system permission alert.
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Rest over"
            content.body = "Time for your next set."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
