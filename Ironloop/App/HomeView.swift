import SwiftData
import SwiftUI

/// Launcher: one tile per live module, each opening its own space.
struct HomeView: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]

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

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(Module.live) { module in
                            NavigationLink(value: module) {
                                ModuleTile(module: module, status: status(for: module))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.\(module.rawValue)")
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
