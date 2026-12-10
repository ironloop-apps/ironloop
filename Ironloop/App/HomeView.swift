import SwiftData
import SwiftUI

/// Launcher: one tile per live module, each opening its own space.
struct HomeView: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var meds: [Medication]
    @Query private var doseLogs: [DoseLog]
    @Query private var cabinet: [CabinetItem]
    @Query private var dues: [DueItem]
    @Query private var habits: [Habit]
    @Query private var habitChecks: [HabitCheck]

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                        Text(greeting).font(.largeTitle.bold())
                    }
                    .padding(.top, 8)

                    ForEach(HomeSection.allCases) { section in
                        let modules = Module.live.filter { $0.section == section }
                        if !modules.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(section.title)
                                    .font(.title3.bold())
                                    .padding(.leading, 4)
                                LazyVGrid(columns: columns, spacing: 14) {
                                    ForEach(modules) { module in
                                        NavigationLink(value: module) {
                                            ModuleTile(module: module, status: status(for: module))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("home.\(module.rawValue)")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .moduleBackground()
            .navigationDestination(for: Module.self) { module in
                switch module {
                case .gym: GymView()
                case .meds: MedsView()
                case .medCabinet: CabinetView(kind: .medical)
                case .homeCabinet: CabinetView(kind: .home)
                case .dues: DuesView()
                case .habits: HabitsView()
                default: EmptyView()
                }
            }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    private func status(for module: Module) -> String {
        switch module {
        case .gym:
            let history = GymHistory(sessions)
            if sessions.contains(where: { !$0.isFinished }) { return "Workout in progress" }
            return "Next: \(BeginnerProgram.nextDay(afterLast: history.lastDayID).title)"
        case .meds:
            let day = Calendar.current.startOfDay(for: .now)
            let active = meds.filter(\.isActive)
            if active.isEmpty { return "Add your medicines" }
            let doses = active.flatMap { m in m.schedule.doses(on: day).map { (m.id, $0) } }
            let taken = doses.filter { id, t in doseLogs.contains { $0.medicationID == id && $0.scheduledFor == t && $0.takenAt != nil } }.count
            return doses.isEmpty ? "Nothing due today" : "\(taken) of \(doses.count) taken today"
        case .medCabinet, .homeCabinet:
            let kind: CabinetKind = module == .medCabinet ? .medical : .home
            let items = cabinet.filter { $0.kindRaw == kind.rawValue }
            if items.isEmpty { return "Nothing added yet" }
            let expired = items.filter { ExpiryStatus.of($0.expiry) == .expired }.count
            let low = items.filter { CabinetLogic.isLow(quantity: $0.quantity, lowAt: $0.lowAt) }.count
            if expired > 0 { return "\(expired) expired" }
            if low > 0 { return "\(low) running low" }
            return "\(items.count) item\(items.count == 1 ? "" : "s")"
        case .dues:
            if dues.isEmpty { return "Add card bills & renewals" }
            let statuses = dues.filter { $0.kind != .warranty }.map { d -> DueStatus in
                let due = d.rule.currentDue(now: .now, paidFor: d.paidCycle)
                return DueStatus.of(kind: d.kind, due: due, paidFor: d.paidCycle)
            }
            let overdue = statuses.filter { if case .overdue = $0 { return true }; return false }.count
            let soon = statuses.filter { if case .dueSoon = $0 { return true }; return $0 == .dueToday }.count
            if overdue > 0 { return "\(overdue) overdue" }
            if soon > 0 { return "\(soon) due this week" }
            return "All clear this week"
        case .habits:
            let today = Calendar.current.startOfDay(for: .now)
            let due = habits.filter { !$0.archived && HabitLogic.isScheduled($0.weekdays, on: today) }
            if habits.isEmpty { return "Start a habit" }
            let done = due.filter { h in habitChecks.contains { $0.habitID == h.id && $0.day == today } }.count
            return done == due.count ? "All done today" : "\(done) of \(due.count) done today"
        default:
            return ""
        }
    }
}

private struct ModuleTile: View {
    let module: Module
    let status: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            IconBadge(symbol: module.symbol, tint: module.tint, size: 44)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                Text(module.title).font(.title3.bold())
                if !status.isEmpty {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
