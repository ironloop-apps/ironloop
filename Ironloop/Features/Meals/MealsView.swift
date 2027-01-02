import SwiftData
import SwiftUI

@MainActor
@Observable
final class MealsViewState {
    static let shared = MealsViewState()
    var day = Calendar.current.startOfDay(for: .now)
    /// The day it was last on screen.
    fileprivate var seen = Calendar.current.startOfDay(for: .now)

    private init() {}

    func reset() { day = Calendar.current.startOfDay(for: .now) }
}

private enum MealsRoute: Hashable { case history }

/// A day of meals: what you had, what's planned, and the way to everything else.
struct MealsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Meal.date) private var meals: [Meal]
    @Query private var profiles: [MealProfile]

    private enum Tool: String, Identifiable {
        case scan, choose, plan, shopping, profile
        var id: String { rawValue }
    }

    @Bindable private var viewState = MealsViewState.shared
    private var day: Date {
        get { viewState.day }
        nonmutating set { viewState.day = newValue }
    }
    @State private var adding: MealLogic.Place?
    @State private var tool: Tool?
    @State private var opened: Meal?
    @State private var isFront = false

    private let tint = Module.meals.tint
    private let cal = Calendar.current

    private var isFuture: Bool { day > cal.startOfDay(for: .now) }
    private var dayMeals: [Meal] {
        meals.filter { cal.isDate($0.date, inSameDayAs: day) }.sorted { ($0.slot.order, $0.date) < ($1.slot.order, $1.date) }
    }

    var body: some View {
        let _ = DayClock.shared.now
        let today = dayMeals
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                week
                buttons
                if !today.isEmpty { MealDaySummary(meals: today, profile: profiles.first) }
                if !today.isEmpty {
                    SideBySide {
                        ForEach(MealSlot.allCases) { slot in
                            let rows = today.filter { $0.slot == slot }
                            if !rows.isEmpty { slotCard(slot, rows) }
                        }
                    }
                }
                let emptySlots = MealSlot.allCases.filter { slot in !today.contains { $0.slot == slot } }
                if !emptySlots.isEmpty { emptySlotPills(emptySlots) }
                tools
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Meals")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { tool = .profile } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Kitchen and diet")
                    .accessibilityIdentifier("meals.profile")
            }
        }
        .onChange(of: DayClock.shared.now) { was, now in
            // Left open on today overnight: today has moved on, and so does the screen. A day
            // you picked yourself stays.
            viewState.seen = cal.startOfDay(for: now)
            guard cal.isDate(day, inSameDayAs: was), !cal.isDate(was, inSameDayAs: now) else { return }
            day = cal.startOfDay(for: now)
        }
        .onAppear {
            // Not looked at since another day: begin on today.
            guard !cal.isDateInToday(viewState.seen) else { return }
            viewState.seen = cal.startOfDay(for: .now)
            viewState.reset()
        }
        .navigationDestination(item: $opened) { StillThere(model: $0) { MealView(meal: $0) } }
        .navigationDestination(for: Meal.self) { StillThere(model: $0) { MealView(meal: $0) } }
        .navigationDestination(for: MealsRoute.self) { _ in MealHistoryView() }
        .sheet(item: $adding) { MealAddSheet(place: $0) }
        .sheet(item: $tool) { t in
            switch t {
            case .scan: scan
            case .choose: MealChooseSheet()
            case .plan: MealPlanSheet(from: day)
            case .shopping: MealShoppingSheet()
            case .profile: MealProfileSheet()
            }
        }
        .onAppear {
            isFront = true
            if tool == nil, AnswerCenter.shared.hasRestorableOrActiveMealPlan() { tool = .plan }
        }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && adding == nil && tool == nil && opened == nil
                ? CommandAction(title: isFuture ? "Plan a meal" : "Log a meal") {
                    adding = .init(day: day, slot: MealLogic.defaultSlot(day: day, meals: dayMeals.map(\.facts)))
                }
                : nil
        )
    }

    // MARK: Week

    private var week: some View {
        VStack(spacing: 10) {
            HStack {
                Text(cal.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.title3.bold())
                    .contentTransition(.opacity)
                Spacer()
                if !cal.isDateInToday(day) {
                    Button("Today") { withAnimation { day = cal.startOfDay(for: .now) } }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("meals.today")
                }
                Button { move(-7) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36).contentShape(Rectangle().inset(by: -4)) }
                    .accessibilityLabel("Previous week")
                Button { move(7) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36).contentShape(Rectangle().inset(by: -4)) }
                    .accessibilityLabel("Next week")
                    .accessibilityIdentifier("meals.nextWeek")
            }
            HStack(spacing: 4) {
                ForEach(MealLogic.week(of: day), id: \.self) { d in dayButton(d) }
            }
        }
        .padding(.top, 4)
    }

    private func dayButton(_ d: Date) -> some View {
        let selected = cal.isDate(d, inSameDayAs: day)
        let on = meals.filter { cal.isDate($0.date, inSameDayAs: d) }
        return Button { withAnimation(.snappy) { day = cal.startOfDay(for: d) } } label: {
            VStack(spacing: 5) {
                Text(d, format: .dateTime.weekday(.narrow)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(d, format: .dateTime.day())
                    .font(.body.weight(selected || cal.isDateInToday(d) ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(selected ? Color.white : cal.isDateInToday(d) ? tint : .primary)
                    .frame(width: 38, height: 38)
                    .background(selected ? tint : .clear, in: Circle())
                // Filled: something eaten. Ring: only planned.
                Circle()
                    .strokeBorder(tint, lineWidth: on.contains(where: \.eaten) ? 3 : 1.2)
                    .frame(width: 6, height: 6)
                    .opacity(on.isEmpty ? 0 : 1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(d.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(on.count) meals")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("meals.day.\(cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: d).day ?? 0)")
    }

    private func move(_ days: Int) {
        guard let d = cal.date(byAdding: .day, value: days, to: day) else { return }
        withAnimation { day = d }
    }

    // MARK: Add

    private var buttons: some View {
        HStack(spacing: 12) {
            Button {
                adding = .init(day: day, slot: MealLogic.defaultSlot(day: day, meals: dayMeals.map(\.facts)))
            } label: {
                Label(isFuture ? "Plan a meal" : "Log a meal", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(tint, in: Capsule())
                    .foregroundStyle(.white)
            }
            .accessibilityIdentifier("meals.add")
            if !isFuture {
                Button { tool = .scan } label: {
                    Image(systemName: "camera.fill")
                        .font(.headline)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 22)
                        .background(tint.opacity(0.15), in: Capsule())
                }
                .accessibilityLabel("Photograph a meal")
                .accessibilityIdentifier("meals.scan")
            }
        }
    }

    private var scan: some View {
        PhotoScanSheet(
            title: "Photograph a meal",
            hint: "One photo from above, with the whole plate in view. Add another if there's more on the table.",
            tint: tint
        ) { jpegs in
            let r = try await ServerAPI.readMeal(text: "", jpegs: jpegs)
            guard !r.unreadable, !r.items.isEmpty else { return false }
            let slot = cal.isDateInToday(day)
                ? MealLogic.defaultSlot(day: day, meals: dayMeals.map(\.facts))
                : MealSlot(rawValue: r.slot) ?? .lunch
            let m = MealActions.meal(from: r, slot: slot, date: MealLogic.time(slot: slot, day: day))
            context.insert(m)
            try? context.save()
            opened = m
            return true
        }
    }

    // MARK: Slots

    @ViewBuilder
    private func slotCard(_ slot: MealSlot, _ rows: [Meal]) -> some View {
        Card(padding: 6) {
            VStack(spacing: 0) {
                Button { adding = .init(day: day, slot: slot) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: slot.symbol).foregroundStyle(tint).frame(width: 24)
                        Text(slot.title).font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "plus.circle.fill").font(.title3).symbolRenderingMode(.hierarchical).foregroundStyle(tint)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add to \(slot.title.lowercased())")
                .accessibilityIdentifier("meals.slot.\(slot.rawValue)")
                ForEach(rows) { m in
                    Divider().padding(.leading, 46)
                    MealRow(meal: m)
                }
            }
        }
    }

    private func emptySlotPills(_ slots: [MealSlot]) -> some View {
        WrapLayout(spacing: 8) {
            ForEach(slots) { slot in
                Button { adding = .init(day: day, slot: slot) } label: {
                    Label(slot.title, systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add to \(slot.title.lowercased())")
                .accessibilityIdentifier("meals.slot.\(slot.rawValue)")
            }
        }
    }

    // MARK: Tools

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("More").font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    toolRow("Help me choose", "Between options, or from a menu", "sparkles", "meals.choose") { tool = .choose }
                    Divider().padding(.leading, 62)
                    toolRow("Plan ahead", "Claude drafts it, you approve it", "calendar", "meals.plan") { tool = .plan }
                    Divider().padding(.leading, 62)
                    toolRow("Shopping for the plan", "What planned meals still need", "cart.fill", "meals.shopping") { tool = .shopping }
                    Divider().padding(.leading, 62)
                    toolRow("Kitchen and diet", Kitchen.line(profiles.first?.kitchenRaw ?? [], notes: profiles.first?.kitchenNotes ?? ""), "frying.pan.fill", "meals.kitchen") { tool = .profile }
                    Divider().padding(.leading, 62)
                    NavigationLink(value: MealsRoute.history) { toolLabel("History", "Search, trends, most eaten", "clock.arrow.circlepath") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("meals.history")
                }
            }
        }
    }

    private func toolRow(_ title: String, _ sub: String, _ symbol: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLabel(title, sub, symbol) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }

    private func toolLabel(_ title: String, _ sub: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            IconBadge(symbol: symbol, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(sub).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// One meal in a list. A planned one has a circle to tick when you've had it.
struct MealRow: View {
    @Environment(\.modelContext) private var context
    let meal: Meal
    var showsDay = false
    var open: (() -> Void)? = nil

    var body: some View {
        let _ = DayClock.shared.now
        HStack(spacing: 10) {
            if meal.eaten {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Module.meals.tint).frame(width: 24)
                    .accessibilityHidden(true)
            } else {
                Button { withAnimation { MealActions.markEaten(meal, context: context) } } label: {
                    Image(systemName: "circle").font(.title3).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        // The row keeps its old size; only the tap area grows.
                        .padding(.horizontal, -10).padding(.vertical, -4)
                }
                .buttonStyle(.plain)
                .disabled(MealLogic.isAfterToday(meal.date))
                .accessibilityLabel("Had \(meal.title)")
                .accessibilityIdentifier("meal.tick.\(meal.title)")
            }
            if let open {
                Button(action: open) { rowContent }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("meal.item.\(meal.title)")
            } else {
                NavigationLink(value: meal) { rowContent }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("meal.item.\(meal.title)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private var rowContent: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(meal.title).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                if MealEstimator.shared.failed[meal.id] != nil {
                    Label("Couldn't estimate", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 8)
            if MealEstimator.shared.working.contains(meal.id) {
                ProgressView().accessibilityLabel("Estimating")
            } else {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private var detail: String {
        var parts: [String] = []
        if showsDay { parts.append(meal.slot.title) }
        if !meal.eaten { parts.append("Planned") }
        let n = MealLogic.line(minutes: meal.eaten ? nil : meal.minutes, meal.nutrition)
        if !n.isEmpty { parts.append(n) }
        return parts.joined(separator: " · ")
    }
}

/// Eaten so far against your targets, if you set any.
struct MealDaySummary: View {
    let meals: [Meal]
    let profile: MealProfile?

    var body: some View {
        let t = MealLogic.totals(meals.map(\.facts))
        let unknown = meals.filter { $0.eaten && $0.kcal == nil }.count
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 24) {
                    tappable(.kcal) { figure("Calories", t.kcal, "kcal", profile?.kcalTarget) }
                    tappable(.protein) { figure("Protein", t.protein, "g", profile?.proteinTarget) }
                }
                if unknown > 0 {
                    Text(unknown == 1 ? "1 meal isn't counted yet: it has no estimate." : "\(unknown) meals aren't counted yet: they have no estimate.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if t.kcal == nil, t.protein == nil {
                    Text("Planned meals aren't counted until marked eaten.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var dayName: String {
        guard let date = meals.first?.date, !Calendar.current.isDateInToday(date) else { return "today" }
        return "on " + date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Tap a figure to see which meals and foods it came from.
    private func tappable(_ n: Nutrient, @ViewBuilder _ label: () -> some View) -> some View {
        BreakdownButton(make: {
            MealLogic.breakdown(n, meals: meals.map { MealParts(facts: $0.facts, items: $0.items) }, title: "\(n.title) \(dayName)")
        }, tint: Module.meals.tint, id: "meals.breakdown.\(n.rawValue)", label: label)
    }

    private func figure(_ title: String, _ value: Double?, _ unit: String, _ target: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(Color.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(MealLogic.number(value)).font(.title2.bold().monospacedDigit())
                Text(target.map { "of \($0) \(unit)" } ?? unit).font(.footnote).foregroundStyle(.secondary)
            }
            if let target, target > 0 {
                ProgressView(value: min(1, (value ?? 0) / Double(target))).tint(Module.meals.tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
