import Charts
import SwiftData
import SwiftUI

struct GymProgressView: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]

    private var history: GymHistory { GymHistory(sessions) }

    /// Every weighted exercise you've logged, most recently trained first.
    private var tracked: [Exercise] {
        var ids: [String] = []
        for session in history.sessions {
            for set in session.sets.sorted(by: { $0.index < $1.index }) where set.done && !ids.contains(set.exerciseID) {
                ids.append(set.exerciseID)
            }
        }
        return ids.compactMap(ExerciseLibrary.exercise).filter { $0.measure == .weightReps }
    }

    var body: some View {
        List {
            if history.sessions.isEmpty {
                ContentUnavailableView("No workouts yet", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Finish a workout, or log a past one from the Gym screen, and your progress shows up here."))
            } else {
                Section {
                    NavigationLink { WorkoutHistoryView() } label: {
                        LabeledContent("Workouts done", value: "\(history.sessions.count)")
                    }
                    .accessibilityIdentifier("progress.history")
                    LabeledContent("This week", value: "\(thisWeek)")
                }
                Section {
                    weekChart
                } header: {
                    Text("Sets in the last 7 days")
                } footer: {
                    Text("Grey shows a good weekly amount. Presses and rows also count half toward shoulders and arms.")
                }
                ForEach(tracked) { ex in
                    let series = history.oneRepMaxSeries(of: ex.id)
                    if !series.isEmpty {
                        Section(ex.name) {
                            Chart(series, id: \.date) { point in
                                AreaMark(x: .value("Date", point.date), y: .value("Est. 1RM", point.value))
                                    .foregroundStyle(LinearGradient(colors: [Module.gym.tint.opacity(0.35), Module.gym.tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                                    .interpolationMethod(.catmullRom)
                                LineMark(x: .value("Date", point.date), y: .value("Est. 1RM", point.value))
                                    .foregroundStyle(Module.gym.tint)
                                    .interpolationMethod(.catmullRom)
                                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                PointMark(x: .value("Date", point.date), y: .value("Est. 1RM", point.value))
                                    .foregroundStyle(Module.gym.tint)
                                    .symbolSize(30)
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .chartYAxisLabel("est. 1RM (kg)")
                            .frame(height: 140)
                            if let best = history.bestWeight(of: ex.id) {
                                LabeledContent("Heaviest set", value: TargetFormat.weight(best))
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Progress")
        .tint(Module.gym.tint)
        .accessibilityIdentifier("progress.list")
    }

    /// Sets per muscle this week against a good weekly amount.
    private var weekChart: some View {
        let status = GymCoach.status(history.done, now: .now)
        let rows = FocusArea.allCases.map { (area: $0, sets: status[$0]?.weekSets ?? 0, target: GymCoach.weeklyTarget($0)) }
        return Chart(rows, id: \.area) { row in
            BarMark(xStart: .value("Start", 0), xEnd: .value("Good amount", row.target), y: .value("Muscle", row.area.title))
                .foregroundStyle(Color(.tertiarySystemFill))
                .cornerRadius(6)
            BarMark(xStart: .value("Start", 0), xEnd: .value("Sets", min(row.sets, row.target * 1.5)), y: .value("Muscle", row.area.title))
                .foregroundStyle(row.sets >= row.target ? Module.gym.tint : Module.gym.tint.opacity(0.6))
                .cornerRadius(6)
                .annotation(position: .trailing) {
                    Text("\(Int(row.sets.rounded()))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
        }
        .chartXAxis(.hidden)
        // Names beside the bars, not on top of them.
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisValueLabel().font(.subheadline)
            }
        }
        .frame(height: 220)
        .accessibilityIdentifier("progress.weekSets")
    }

    private var thisWeek: Int {
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        return history.sessions.filter { $0.startedAt >= start }.count
    }
}
