import SwiftData
import SwiftUI

/// A screen of its own, on the home screen, in the iPad sidebar and on the navigation stack.
enum Pane: Hashable {
    case home, module(Module), ask, capture, settings
}

/// Everything but Home itself, which each device builds its own way. The only destination for a
/// `Pane`, declared once at the root of the stack.
struct PaneScreen: View {
    let pane: Pane

    var body: some View {
        switch pane {
        case .home: EmptyView()
        case .module(let m): ModuleScreen(module: m)
        case .ask: AskView()
        case .capture: CaptureView()
        case .settings: SettingsView()
        }
    }
}

private struct PushPaneKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (Pane) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Opens a screen on top of this one, for what isn't a plain link.
    var pushPane: @MainActor @Sendable (Pane) -> Void {
        get { self[PushPaneKey.self] }
        set { self[PushPaneKey.self] = newValue }
    }
}

/// A page the iPad kept open while you were elsewhere can be about something deleted since.
struct StillThere<Model: PersistentModel, Content: View>: View {
    let model: Model
    @ViewBuilder let content: (Model) -> Content

    var body: some View {
        if model.isDeleted || model.modelContext == nil {
            ContentUnavailableView("No longer here", systemImage: "trash", description: Text("It was deleted."))
        } else {
            content(model)
        }
    }
}

/// iPhone: the tile launcher, each module pushed as its own space.
struct HomeView: View {
    @Environment(\.scenePhase) private var phase
    @State private var path = NavigationPath()
    /// The first screen on the stack.
    @State private var root: Pane?

    var body: some View {
        NavigationStack(path: $path) {
            HomeDashboard { open(.module($0)) }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { open(.ask) } label: { Image(systemName: "sparkles") }
                            .accessibilityLabel("Ask")
                            .accessibilityIdentifier("home.ask")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button { open(.settings) } label: { Image(systemName: "gearshape") }
                            .accessibilityLabel("Settings")
                            .accessibilityIdentifier("home.settings")
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Button { open(.capture) } label: { CaptureButton() }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Quick capture")
                        .accessibilityIdentifier("home.capture")
                        .padding(.trailing, 22)
                        .padding(.bottom, 16)
                }
                .navigationDestination(for: Pane.self) { PaneScreen(pane: $0) }
        }
        .environment(\.pushPane, { path.append($0) })
        .onChange(of: path.count) { _, count in
            if count == 0 { root = nil }
        }
        .onChange(of: DeepLink.shared.target, initial: true) { _, target in
            guard let target else { return }
            DeepLink.shared.target = nil
            let wouldLeave = switch target {
            case .module(let m): root != .module(m) || (m == .dues && DeepLink.shared.dueImport != nil)
            case .ask, .capture: root != target.pane || path.count > 1
            }
            DeepLink.route(target, wouldLeave: wouldLeave) { dest in
                switch dest {
                case .module: if root != dest.pane { open(dest.pane) }
                case .ask, .capture: if root != dest.pane || path.count > 1 { open(dest.pane) }
                }
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active { DeepLink.takeFromWidgets() }
        }
    }

    /// Opened from Home or a link, a screen begins at its beginning.
    private func open(_ pane: Pane) {
        MealsViewState.shared.reset()
        RecipesViewState.shared.reset()
        CabinetViewState.shared.reset()
        CaptureViewState.shared.reset()
        root = pane
        path = NavigationPath([pane])
    }
}

extension DeepLink.Target {
    var pane: Pane {
        switch self {
        case .module(let m): .module(m)
        case .ask: .ask
        case .capture: .capture
        }
    }
}

/// The stack beside the sidebar for one pane, with the pages that were open there.
///
/// A split view drops the pages a new stack begins with. So it begins with its first page, and the
/// others are opened again once that is on screen, one at a time: each page says itself what can follow it.
private struct PaneStack: View {
    let pane: Pane
    @Binding var memory: PaneMemory<Pane, NavigationPath>
    let openModule: (Module) -> Void

    @State private var path = NavigationPath()
    @State private var isRestoring = false
    @State private var isReady = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if pane == .home {
                    HomeDashboard(open: openModule)
                } else {
                    PaneScreen(pane: pane)
                }
            }
            .navigationDestination(for: Pane.self) { PaneScreen(pane: $0) }
            .onAppear {
                guard !isRestoring, !isReady else { return }
                isRestoring = true
                // Not the page's own task: that one stops as soon as the next page covers it.
                Task { await restore() }
            }
        }
        .environment(\.pushPane, { path.append($0) })
        .onChange(of: path) { _, now in
            if isReady { remember(now) }
        }
    }

    private func remember(_ now: NavigationPath) { memory.changed(pane, to: now.isEmpty ? nil : now) }

    private func restore() async {
        if let pages = memory.pages(of: pane) {
            // A few turns more than pages, for a split view still busy that empties the stack again.
            for _ in 0..<(pages.count + 4) {
                let wasWhole = path.count >= pages.count
                try? await Task.sleep(for: .milliseconds(wasWhole ? 200 : 60))
                guard memory.shown == pane else { return }
                if path.count >= pages.count {
                    if wasWhole { break }
                    continue
                }
                var next = pages
                next.removeLast(pages.count - path.count - 1)
                var quietly = Transaction()
                quietly.disablesAnimations = true
                withTransaction(quietly) { path = next }
            }
        }
        isReady = true
        remember(path)
    }
}

/// iPad: a sidebar of every module, like Apple's own iPad apps, with the tile grid as Home.
struct SplitHomeView: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage(Module.hiddenKey) private var hiddenRaw = ""
    @State private var pane: Pane? = .home
    @State private var memory = PaneMemory<Pane, NavigationPath>(shown: .home)
    @State private var columns = NavigationSplitViewVisibility.all
    /// Which of the two a narrow window shows: what is open, until you go back to the list.
    @State private var compact = NavigationSplitViewColumn.detail
    @Environment(\.horizontalSizeClass) private var size

    private var activePane: Pane { pane ?? .home }
    /// Every change of pane goes through here, so its pages are put away before the stack is.
    private func show(_ new: Pane?) {
        memory.show(new ?? .home)
        pane = new
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compact) {
            List(selection: Binding(get: { pane }, set: { show($0) })) {
                Label("Home", systemImage: "square.grid.2x2.fill")
                    .tag(Pane.home)
                    .accessibilityIdentifier("sidebar.home")
                Label("Ask", systemImage: "sparkles")
                    .tag(Pane.ask)
                    .accessibilityIdentifier("sidebar.ask")
                let hidden = Module.hidden(hiddenRaw)
                ForEach(HomeSection.allCases) { section in
                    let modules = Module.live.filter { $0.section == section && !hidden.contains($0) }
                    if !modules.isEmpty {
                        Section(section.title) {
                            ForEach(modules) { module in
                                Label { Text(module.title) } icon: {
                                    Image(systemName: module.symbol).foregroundStyle(module.tint)
                                }
                                .tag(Pane.module(module))
                                .accessibilityIdentifier("sidebar.\(module.rawValue)")
                            }
                        }
                    }
                }
                Section {
                    Label("Quick capture", systemImage: "plus.circle.fill")
                        .tag(Pane.capture)
                        .accessibilityIdentifier("sidebar.capture")
                    Label("Settings", systemImage: "gearshape")
                        .tag(Pane.settings)
                        .accessibilityIdentifier("sidebar.settings")
                }
            }
            .navigationTitle("Ironloop")
        } detail: {
            let shown = activePane
            PaneStack(pane: shown, memory: $memory) { show(.module($0)) }
            // A stack of its own for each: pages opened in one never stay on top of the next.
            .id(shown)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: DeepLink.shared.target, initial: true) { _, target in
            guard let target else { return }
            DeepLink.shared.target = nil
            let wouldLeave = pane != target.pane || (target == .module(.dues) && DeepLink.shared.dueImport != nil)
            DeepLink.route(target, wouldLeave: wouldLeave) { dest in
                if pane != dest.pane {
                    // The link is about the screen itself, not a page you left open there.
                    memory.forget(dest.pane)
                    show(dest.pane)
                }
                compact = .detail
            }
        }
        .onChange(of: size) { _, now in
            if now == .regular { compact = .detail }
        }
        .onChange(of: phase) { _, new in
            if new == .active { DeepLink.takeFromWidgets() }
        }
    }
}

private struct CaptureButton: View {
    /// Things you said that wait for an answer: they aren't logged yet.
    private var questions: Int { SayShelf.questions(SayEngine.shared.sayings) }

    var body: some View {
        button.overlay(alignment: .topTrailing) {
            if questions > 0 {
                Text("\(questions)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(.red, in: Capsule())
                    .accessibilityLabel("\(questions) not logged yet")
            }
        }
    }

    private var button: some View {
        Image(systemName: "plus")
            .font(.title2.weight(.semibold))
            .frame(width: 60, height: 60)
            .background(Color.pink.gradient, in: Circle())
            .foregroundStyle(.white)
            .shadow(color: .pink.opacity(0.35), radius: 12, y: 6)
    }
}

/// A module's own screen.
struct ModuleScreen: View {
    let module: Module

    var body: some View {
        switch module {
        case .gym: GymView()
        case .meds: MedsView()
        case .medCabinet: CabinetView(kind: .medical)
        case .homeCabinet: CabinetView(kind: .home)
        case .dues: DuesView()
        case .habits: HabitsView()
        case .countdowns: CountdownsView()
        case .emergency: EmergencyView()
        case .goals: GoalsView()
        case .air: AirView()
        case .vault: VaultView()
        case .health: HealthRecordsView()
        case .body: BodyView()
        case .recipes: RecipesView()
        case .meals: MealsView()
        case .week: WeekView()
        }
    }
}

/// The tiles: one per live module with its status, grouped by section. Two across on iPhone,
/// more as the space widens on iPad.
struct HomeDashboard: View {
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var gymDays: [WorkoutDay]
    @Query private var gymWeeks: [GymWeekRecord]
    @Query private var meds: [Medication]
    @Query private var doseLogs: [DoseLog]
    @Query private var doseUndos: [DoseUndo]
    @Query private var cabinet: [CabinetItem]
    @Query private var dues: [DueItem]
    @Query private var habits: [Habit]
    @Query private var habitChecks: [HabitCheck]
    @Query private var habitUndos: [HabitUndo]
    @Query(sort: \Countdown.date) private var countdowns: [Countdown]
    @Query private var emergency: [EmergencyInfo]
    @Query private var goals: [Goal]
    @Query(sort: \LabResult.date, order: .reverse) private var labResults: [LabResult]
    @Query(sort: \BodyReading.date, order: .reverse) private var bodyReadings: [BodyReading]
    @Query private var recipes: [Recipe]
    @Query(sort: \Meal.date, order: .reverse) private var meals: [Meal]

    @AppStorage(Module.hiddenKey) private var hiddenRaw = ""
    @State private var width: CGFloat = 0
    let open: (Module) -> Void

    /// Tiles per row: two on a phone, up to four on a wide iPad.
    private var perRow: Int { min(4, max(2, Int((width + 14) / 230))) }

    var body: some View {
        let _ = DayClock.shared.now
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.leading, 4)

                let hidden = Module.hidden(hiddenRaw)
                let n = perRow
                ForEach(HomeSection.allCases) { section in
                    let modules = Module.live.filter { $0.section == section && !hidden.contains($0) }
                    if !modules.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title)
                                .font(.title3.bold())
                                .padding(.leading, 4)
                            // Plain rows (not lazy) so every tile always exists. On a phone a lone
                            // tile spans the row; on iPad the row keeps its columns.
                            VStack(spacing: 14) {
                                ForEach(Array(stride(from: 0, to: modules.count, by: n)), id: \.self) { i in
                                    let row = Array(modules[i..<min(i + n, modules.count)])
                                    HStack(spacing: 14) {
                                        ForEach(row) { module in
                                            Button { open(module) } label: {
                                                ModuleTile(module: module, status: status(for: module),
                                                           wide: n == 2 && i + 1 >= modules.count)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityIdentifier("home.\(module.rawValue)")
                                        }
                                        if n > 2 {
                                            ForEach(row.count..<n, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 100)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width - 40 }
                    .onChange(of: g.size.width) { _, w in width = w - 40 }
            })
        }
        .moduleBackground()
        .navigationTitle(greeting)
        .navigationBarTitleDisplayMode(.large)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    private func status(for module: Module) -> TileStatus {
        switch module {
        case .gym:
            let history = GymHistory(sessions, effect: .of(gymWeeks))
            if sessions.contains(where: { !$0.isFinished }) { return .urgent("Workout in progress") }
            guard let next = history.pickDay(gymDays.map(\.program))?.day else { return "Set up your plan" }
            return "Next: \(next.title)"
        case .meds:
            let now = Date.now
            let active = meds.filter(\.isActive)
            if active.isEmpty { return "Add your medicines" }
            let listed = active.flatMap { m in
                MedLogic.listed(m.schedule, addedAt: m.createdAt, now: now).map { (m.id, $0) }
            }
            let doses = listed.filter { Calendar.current.isDate($0.1, inSameDayAs: now) }
            let times = Set(listed.map { $0.1 })
            let logs = DoseLog.standing(doseLogs.filter { times.contains($0.scheduledFor) }, doseUndos)
            let taken = doses.filter { id, t in logs.contains { $0.medicationID == id && $0.scheduledFor == t && $0.takenAt != nil } }.count
            // The same words and times as on the Meds screen: due now from half an hour before until
            // two hours after, then missed.
            let open = listed.filter { id, t in
                !logs.contains { $0.medicationID == id && $0.scheduledFor == t && ($0.takenAt != nil || $0.skipped) }
            }
            let missed = open.filter { DoseWindow.isMissed($0.1, at: now) }.count
            let due = open.filter { DoseWindow.isDue($0.1, at: now) }.count
            if due > 0 { return .urgent(missed > 0 ? "\(due) due now · \(missed) missed" : "\(due) dose\(due == 1 ? "" : "s") due now") }
            if missed > 0 { return .urgent("\(missed) dose\(missed == 1 ? "" : "s") missed") }
            if doses.isEmpty { return "Nothing due today" }
            return "\(taken) of \(doses.count) taken today"
        case .medCabinet, .homeCabinet:
            let kind: CabinetKind = module == .medCabinet ? .medical : .home
            let items = cabinet.filter { $0.kindRaw == kind.rawValue }
            if items.isEmpty { return "Nothing added yet" }
            let expired = items.filter { ExpiryStatus.of($0.expiry) == .expired }.count
            let low = items.filter { CabinetLogic.isLow(quantity: $0.quantity, lowAt: $0.lowAt) }.count
            if expired > 0 { return .urgent("\(expired) expired") }
            if low > 0 { return .urgent("\(low) running low") }
            return "\(items.count) item\(items.count == 1 ? "" : "s")"
        case .dues:
            if dues.isEmpty { return "Add card bills & renewals" }
            // What pays itself needs nothing from you, so it doesn't call for attention here.
            let statuses = dues.filter { $0.kind != .warranty && !$0.autoPays }.map { $0.current().status }
            let overdue = statuses.filter { if case .overdue = $0 { return true }; return false }.count
            let soon = statuses.filter { if case .dueSoon = $0 { return true }; return $0 == .dueToday }.count
            if overdue > 0 { return .urgent("\(overdue) overdue") }
            if soon > 0 { return .urgent("\(soon) due this week") }
            let renewing = dues.filter { $0.autoPays && $0.kind != .warranty }.filter {
                switch $0.current().status { case .dueToday, .dueSoon: true; default: false }
            }.count
            if renewing > 0 { return "\(renewing) renew\(renewing == 1 ? "s" : "") this week" }
            return "All clear this week"
        case .habits:
            let today = Calendar.current.startOfDay(for: .now)
            let due = habits.filter { !$0.archived && HabitLogic.isScheduled($0.weekdays, on: today) }
            if habits.isEmpty { return "Start a habit" }
            if due.isEmpty { return "Nothing due today" }
            let ticks = HabitCheck.standing(habitChecks.filter { $0.day == today }, habitUndos)
            let done = due.filter { h in ticks.contains { $0.habitID == h.id && $0.day == today } }.count
            return done == due.count ? "All done today" : "\(done) of \(due.count) done today"
        case .countdowns:
            if let next = countdowns.first(where: { !$0.since && CountdownLogic.days(to: $0.date) >= 0 }) {
                let d = CountdownLogic.days(to: next.date)
                return d == 0 ? "\(next.title) is today" : "\(next.title) in \(d) day\(d == 1 ? "" : "s")"
            }
            return countdowns.isEmpty ? "Add something to look forward to" : "\(countdowns.count) tracked"
        case .emergency:
            guard let e = EmergencyInfo.merged(emergency), !e.isEmpty else { return "Set up your card" }
            return e.bloodGroup.isEmpty ? "Ready to show" : "Blood group \(e.bloodGroup)"
        case .goals:
            if goals.isEmpty { return "Set your first goal" }
            let p = GoalProgress(sessions: sessions, habits: habits, checks: HabitCheck.standing(habitChecks, habitUndos), body: bodyReadings)
            let done = goals.filter { $0.completedAt != nil || p.fraction($0) >= 1 }.count
            return TileStatus(stringLiteral: "\(goals.count - done) in progress" + (done > 0 ? " · \(done) done" : ""))
        case .air:
            guard let r = AirService.cached() else { return "Air quality & weather" }
            let aqi = r.aqi.map { "AQI \($0)" } ?? "AQI —"
            // Old numbers say so instead of passing for the air outside now.
            if Date.now.timeIntervalSince(r.fetchedAt) > 6 * 3600 {
                return "\(aqi), \(r.fetchedAt.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))"
            }
            return "\(aqi) · \(Int(safe: r.temperature.rounded()))°"
        case .vault:
            return "Encrypted · Face ID"
        case .health:
            guard let last = labResults.first else { return "Scan a lab report" }
            let latestByKey = Dictionary(labResults.map { ($0.key.lowercased(), $0) }, uniquingKeysWith: { a, b in a.date >= b.date ? a : b })
            let out = latestByKey.values.filter { $0.flag == .high || $0.flag == .low }.count
            let when = last.date.formatted(.dateTime.month(.abbreviated).year())
            return out > 0 ? "\(out) outside range · \(when)" : "All in range · \(when)"
        case .body:
            guard let last = bodyReadings.first else { return "Weight, BP, sugar" }
            return "\(last.kind.title) \(BodyLogic.display(last.kind, value: last.value, value2: last.value2)) \(last.kind.unit)"
        case .meals:
            let today = meals.filter { Calendar.current.isDateInToday($0.date) }
            return TileStatus(stringLiteral: MealLogic.tile((today.isEmpty ? Array(meals.prefix(1)) : today).map(\.facts)))
        case .week:
            if sessions.isEmpty, meals.isEmpty, bodyReadings.isEmpty, meds.isEmpty, habits.isEmpty { return "Once a week, on Sunday" }
            let last = WeekLogic.reported(.now)
            return WeekNotifier.seen == WeekClock.key(last) ? "Seen: \(WeekLogic.span(last))" : "Your week is ready"
        case .recipes:
            return recipes.isEmpty ? "Save from a link or photo" : "\(recipes.count) recipe\(recipes.count == 1 ? "" : "s")"
        default:
            return ""
        }
    }
}

/// A tile's one-line status. Urgent ones (late, overdue, expired, running low) are tinted so they stand out at a glance.
struct TileStatus: ExpressibleByStringInterpolation {
    var text: String
    var urgent = false

    init(stringLiteral value: String) { text = value }
    init(stringInterpolation: DefaultStringInterpolation) { text = String(stringInterpolation: stringInterpolation) }
    private init(text: String, urgent: Bool) { self.text = text; self.urgent = urgent }
    static func urgent(_ text: String) -> TileStatus { TileStatus(text: text, urgent: true) }
}

private struct ModuleTile: View {
    let module: Module
    let status: TileStatus
    var wide = false

    var body: some View {
        if wide { wideBody } else { squareBody }
    }

    /// Full-width tile: icon beside the text, used when a section has one module left over.
    private var wideBody: some View {
        HStack(spacing: 16) {
            IconBadge(symbol: module.symbol, tint: module.tint, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(module.title).font(.title3.bold())
                if !status.text.isEmpty {
                    Text(status.text).font(.footnote.weight(status.urgent ? .semibold : .regular))
                        .foregroundStyle(status.urgent ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var squareBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            IconBadge(symbol: module.symbol, tint: module.tint, size: 44)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 3) {
                Text(module.title).font(.title3.bold())
                if !status.text.isEmpty {
                    Text(status.text)
                        .font(.footnote.weight(status.urgent ? .semibold : .regular))
                        .foregroundStyle(status.urgent ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
