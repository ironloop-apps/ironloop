import Charts
import SwiftData
import SwiftUI

private enum GymProgressRoute: Hashable { case history }

struct GymProgressView: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
        let _ = DayClock.shared.now
        List {
            if history.sessions.isEmpty {
                ContentUnavailableView("No workouts yet", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Finish a workout, or log a past one from the Gym screen, and your progress shows up here."))
            } else {
                Section {
                    NavigationLink(value: GymProgressRoute.history) {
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
                    Text("Grey shows a good weekly amount. Tap a muscle to see which sets count toward it.")
                }
                ForEach(tracked) { ex in
                    let series = history.oneRepMaxSeries(of: ex.id).map { (date: $0.date, value: WeightUnit.current.value($0.value)) }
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
                            .chartYAxisLabel("est. 1RM (\(WeightUnit.current.label))")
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
        .navigationDestination(for: GymProgressRoute.self) { _ in WorkoutHistoryView() }
        .tint(Module.gym.tint)
        .accessibilityIdentifier("progress.list")
    }

    /// Sets per muscle this week against a good weekly amount: name, bar, count.
    private var weekChart: some View {
        let status = GymCoach.status(history.done, now: .now)
        let rows = FocusArea.allCases.map { (area: $0, sets: status[$0]?.weekSets ?? 0, target: GymCoach.weeklyTarget($0)) }
        let scale = rows.map { max($0.sets, $0.target) }.max() ?? 1
        let tint = Module.gym.tint
        return VStack(spacing: 12) {
            ForEach(rows, id: \.area) { row in
                BreakdownButton(make: { GymCoach.weekBreakdown(row.area, history.done, now: .now) },
                                tint: tint, id: "progress.area.\(row.area.rawValue)") {
                // At the biggest text sizes the name, bar and count stack in a column.
                let big = dynamicTypeSize.isAccessibilitySize
                let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(row.area.title)
                        .font(.subheadline)
                        .frame(width: big ? nil : 84, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemFill))
                                .frame(width: g.size.width * row.target / scale)
                            if row.sets > 0 {
                                Capsule().fill(row.sets >= row.target ? tint : tint.opacity(0.55))
                                    .frame(width: max(10, g.size.width * row.sets / scale))
                            }
                        }
                    }
                    .frame(height: 10)
                    Text("\(Int(row.sets.rounded()))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 26, alignment: .trailing)
                    if !big {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.area.title): \(Int(row.sets.rounded())) of about \(Int(row.target)) sets")
                }
            }
        }
        .padding(.vertical, 6)
        // Keep each muscle button's own id; only the container is "progress.weekSets".
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("progress.weekSets")
    }

    private var thisWeek: Int {
        let start = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        return history.sessions.filter { $0.startedAt >= start }.count
    }
}
