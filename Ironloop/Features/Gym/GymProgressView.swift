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

    private var thisWeek: Int {
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        return history.sessions.filter { $0.startedAt >= start }.count
    }
}
