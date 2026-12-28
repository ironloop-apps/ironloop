import Charts
import SwiftData
import SwiftUI

/// Every meal you've logged, by day, with the trend on top.
struct MealHistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Meal> { $0.eaten }, sort: \Meal.date, order: .reverse) private var meals: [Meal]
    @Query private var profiles: [MealProfile]
    @State private var search = ""
    @State private var searching = false
    @State private var days = 30
    @State private var protein = false
    @State private var opened: Meal?
    @State private var isFront = false

    private let tint = Module.meals.tint

    private var query: String { search.trimmingCharacters(in: .whitespaces) }
    private var found: [Meal] {
        guard !query.isEmpty else { return meals }
        return meals.filter { m in
            m.title.localizedCaseInsensitiveContains(query) || m.items.contains { $0.name.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        let _ = DayClock.shared.now
        let rows = found
        // Decoded once: every meal's food is read from stored text.
        let facts = query.isEmpty ? meals.map(\.facts) : []
        let byDay = Dictionary(grouping: rows) { Calendar.current.startOfDay(for: $0.date) }
        List {
            if meals.isEmpty {
                ContentUnavailableView("No meals yet", systemImage: "fork.knife", description: Text("Meals you log show up here by day."))
            } else if query.isEmpty {
                trend(facts)
                favourites(facts)
            } else if let last = rows.first {
                Section {
                    Text("\(rows.count) time\(rows.count == 1 ? "" : "s"), last \(last.date.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView.search(text: query)
            }
            ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                let list = byDay[day]!.sorted { ($0.slot.order, $0.date) < ($1.slot.order, $1.date) }
                Section {
                    ForEach(list) { m in
                        MealRow(meal: m, showsDay: true) { Keyboard.close(); opened = m }
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                            // A long swipe doesn't delete: a meal can't be put back.
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    context.delete(m)
                                    try? context.save()
                                } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                } header: {
                    HStack {
                        Text(day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                        Spacer()
                        let totals = query.isEmpty ? MealLogic.totals(list.map(\.facts)) : nil
                        if let totals, let k = totals.kcal {
                            BreakdownButton(make: {
                                MealLogic.breakdown(protein ? .protein : .kcal, meals: list.map { MealParts(facts: $0.facts, items: $0.items) },
                                                    title: day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            }, tint: tint, id: "history.day") {
                                HStack(spacing: 3) {
                                    Text(protein ? MealLogic.number(totals.protein) + " g protein" : "\(MealLogic.number(k)) kcal").monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(tint)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $search, isPresented: $searching, prompt: "Dish or food")
        .searchKeyboardStaysDown()
        .navigationTitle("Meal history")
        .navigationBarTitleDisplayMode(.inline)
        .tint(tint)
        .navigationDestination(item: $opened) { StillThere(model: $0) { MealView(meal: $0) } }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.findAction,
            isFront && opened == nil
                ? CommandAction(title: "Search meal history") { SearchFocus.focus(isPresented: $searching) }
                : nil
        )
    }

    @ViewBuilder
    private func trend(_ facts: [MealFacts]) -> some View {
        let data = MealLogic.daily(facts, days: days)
        let value: (MealNutrition) -> Double? = { protein ? $0.protein : $0.kcal }
        let target = protein ? profiles.first?.proteinTarget : profiles.first?.kcalTarget
        let unit = protein ? "g" : "kcal"
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let first = cal.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        let end = cal.date(byAdding: .day, value: 1, to: today) ?? .now
        Section {
            Picker("Show", selection: $protein) {
                Text("Calories").tag(false)
                Text("Protein").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("history.show")
            if let avg = MealLogic.average(data, value) {
                BreakdownButton(make: { MealLogic.averageBreakdown(protein ? .protein : .kcal, days: data, period: days) },
                                tint: tint, id: "history.average") {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(MealLogic.number(avg)).font(.title2.bold().monospacedDigit())
                        Text("\(unit) a day on average").font(.subheadline).foregroundStyle(Color.secondary)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.secondary)
                    }
                }
                .listRowSeparator(.hidden)
            }
            Chart {
                ForEach(data) { d in
                    if let v = value(d.nutrition) {
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value(unit, v)).foregroundStyle(tint.gradient).cornerRadius(3)
                    }
                }
                if let target {
                    RuleMark(y: .value("Target", target)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                }
            }
            .chartXScale(domain: first...end)
            .frame(height: 170)
            .padding(.vertical, 4)
            .listRowSeparator(.hidden)
            Picker("Period", selection: $days) {
                Text("14 days").tag(14)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
            }
            .pickerStyle(.segmented)
        } footer: {
            Text("Averages use days with at least two meals logged. All numbers are estimates.")
        }
    }

    @ViewBuilder
    private func favourites(_ facts: [MealFacts]) -> some View {
        let top = MealLogic.favourites(facts, since: Date.now.addingTimeInterval(-Double(days) * 86400))
        if !top.isEmpty {
            Section("Most eaten") {
                ForEach(top) { r in
                    Button { search = r.latest.title } label: {
                        HStack {
                            Text(r.latest.title).foregroundStyle(Color.primary)
                            Spacer()
                            Text("\(r.count)×").foregroundStyle(Color.secondary).monospacedDigit()
                        }
                    }
                }
            }
        }
    }
}
