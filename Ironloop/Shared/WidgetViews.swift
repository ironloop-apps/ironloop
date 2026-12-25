import AppIntents
import SwiftUI
import WidgetKit

/// The colours of each section, as in the app.
enum WidgetTint {
    static let gym = Color.orange
    static let meds = Color.teal
    static let dues = Color.indigo
    static let habits = Color.green
    static let countdowns = Color.purple
    static let capture = Color.pink
    static let air = Color.cyan
    static let meals = Color(red: 0.36, green: 0.62, blue: 0.2)

    static func aqi(_ level: Int?) -> Color {
        switch level ?? 0 {
        case 0: .green
        case 1: Color(red: 0.55, green: 0.75, blue: 0.2)
        case 2: .yellow
        case 3: .orange
        case 4: .red
        default: Color(red: 0.5, green: 0.05, blue: 0.1)
        }
    }
}

enum WidgetLink {
    static func open(_ module: String) -> URL { URL(string: "ironloop://open/\(module)")! }
    static let capture = URL(string: "ironloop://capture")!
    /// Quick capture open on one list, e.g. Shopping.
    static func capture(list key: String?) -> URL {
        guard let key, let safe = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return capture }
        return URL(string: "ironloop://capture/\(safe)") ?? capture
    }
}

/// True when the app draws the widgets in its own gallery (screenshots), not on the Home Screen.
private struct GalleryKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var widgetGallery: Bool {
        get { self[GalleryKey.self] }
        set { self[GalleryKey.self] = newValue }
    }
}

private struct WidgetBackground<B: View>: ViewModifier {
    @Environment(\.widgetGallery) private var gallery
    let inset: CGFloat
    let background: B

    func body(content: Content) -> some View {
        if gallery {
            // The system's content margins, which only real widgets get.
            content.padding(inset).frame(maxWidth: .infinity, maxHeight: .infinity).background(background)
        } else {
            content.containerBackground(for: .widget) { background }
        }
    }
}

extension View {
    func widgetBackground<B: View>(inset: CGFloat = 16, @ViewBuilder _ background: () -> B) -> some View {
        modifier(WidgetBackground(inset: inset, background: background()))
    }

    func widgetBackground() -> some View {
        modifier(WidgetBackground(inset: 16, background: Color(.systemBackground)))
    }
}

private struct Header: View {
    let symbol: String
    let title: String
    let tint: Color
    var trailing: String?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption.weight(.bold))
            Text(title).font(.caption.weight(.bold)).lineLimit(1)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(tint)
    }
}

/// Shown until the app has written its first snapshot.
struct WidgetSetUpView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.triangle.2.circlepath").font(.title3)
            Text("Open Ironloop once to fill this in.").font(.caption).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .widgetBackground()
    }
}

private func dayText(_ days: Int) -> String {
    switch days {
    case ..<(-1): "\(-days) days late"
    case -1: "1 day late"
    case 0: "Today"
    case 1: "Tomorrow"
    default: "in \(days) days"
    }
}

private func money(_ amount: Double?) -> String? {
    guard let amount, amount > 0 else { return nil }
    return "₹\(Int(safe: amount).formatted())"  // as on the Dues screen
}

// MARK: - Meds

struct MedsWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let s = snapshot.meds(at: date)
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(s.taken), in: 0...Double(max(s.total, 1))) {
                Image(systemName: "pills.fill")
            } currentValueLabel: {
                Text("\(s.taken)/\(s.total)").font(.caption.weight(.semibold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(WidgetLink.open("meds"))
            .widgetBackground(inset: 0) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Meds", systemImage: "pills.fill").font(.headline).widgetAccentable()
                if let next = s.next {
                    Text("\(next.name) \(next.time, style: .time)").lineLimit(1)
                } else {
                    Text(s.total == 0 ? "Nothing due today" : "All done today")
                }
                if s.total > 0 { Text("\(s.taken) of \(s.total) taken").foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("meds"))
            .widgetBackground(inset: 0) { Color.clear }
        case .accessoryInline:
            Group {
                if let next = s.next {
                    Label("\(next.name) at \(next.time.formatted(date: .omitted, time: .shortened))", systemImage: "pills.fill")
                } else {
                    Label("Meds done", systemImage: "pills.fill")
                }
            }
            .widgetURL(WidgetLink.open("meds"))
            .widgetBackground(inset: 0) { Color.clear }
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                summary(s).frame(maxWidth: .infinity, alignment: .leading)
                doseList(snapshot.doses.filter { Calendar.current.isDate($0.time, inSameDayAs: date) })
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .widgetURL(WidgetLink.open("meds"))
            .widgetBackground()
        default:
            summary(s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .widgetURL(WidgetLink.open("meds"))
                .widgetBackground()
        }
    }

    @ViewBuilder
    private func summary(_ s: WidgetSnapshot.MedsSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Header(symbol: "pills.fill", title: "Meds", tint: WidgetTint.meds)
            Spacer(minLength: 0)
            if !snapshot.hasMeds {
                Text("Add your medicines").font(.subheadline.weight(.medium))
            } else if let next = s.next {
                Text(next.time, style: .time)
                    .font(.title2.bold())
                    .foregroundStyle(s.overdue ? .red : .primary)
                Text(s.nextIsTomorrow ? "Tomorrow · \(next.name)" : s.pendingNow.count > 1 ? s.pendingNow.map(\.name).joined(separator: ", ") : next.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(s.missed > 0 ? "\(s.missed) missed · \(s.taken) of \(s.total) taken" : "\(s.taken) of \(s.total) taken today")
                    .font(.caption)
                    .foregroundStyle(s.missed > 0 ? .red : .secondary)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(WidgetTint.meds)
                Text(s.total == 0 ? "Nothing due today" : s.missed > 0 ? "\(s.missed) missed today" : "All done today").font(.subheadline.weight(.medium))
            }
            if !s.pendingNow.isEmpty {
                Button(intent: TakeDueMedsIntent()) {
                    Label(s.pendingNow.count > 1 ? "Took all \(s.pendingNow.count)" : "Took it", systemImage: "checkmark")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(WidgetTint.meds)
                .padding(.top, 2)
            }
        }
    }

    private func doseList(_ doses: [WidgetSnapshot.Dose]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if doses.isEmpty {
                Text("No doses today").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(doses.prefix(4)) { d in
                HStack(spacing: 8) {
                    if d.taken || d.skipped {
                        Image(systemName: d.taken ? "checkmark.circle.fill" : "minus.circle")
                            .foregroundStyle(d.taken ? WidgetTint.meds : .secondary)
                    } else {
                        Button(intent: TakeDoseIntent(d)) {
                            Image(systemName: "circle").foregroundStyle(WidgetTint.meds)
                                .frame(width: 44)
                                .contentShape(Rectangle())
                                // Wider only: taller would reach into the next dose's row.
                                .padding(.horizontal, -10)
                        }
                        .buttonStyle(.plain)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.name).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(d.time, style: .time).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .font(.title3)
                .opacity(d.taken || d.skipped ? 0.55 : 1)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Habits

struct HabitsWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let today = snapshot.habitsToday(at: date)
        let done = today.filter(\.done).count
        let limit = family == .systemLarge ? 10 : (family == .systemMedium ? 6 : 3)
        VStack(alignment: .leading, spacing: 8) {
            Header(symbol: "checkmark.seal.fill", title: "Habits", tint: WidgetTint.habits,
                   trailing: today.isEmpty ? nil : "\(done)/\(today.count)")
            if snapshot.habits.isEmpty {
                Spacer(minLength: 0)
                Text("Start a habit").font(.subheadline.weight(.medium))
            } else if today.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing due today").font(.subheadline.weight(.medium))
            } else {
                let columns = family == .systemMedium ? [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
                                                      : [GridItem(.flexible(), alignment: .leading)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
                    ForEach(Array(today.prefix(limit).enumerated()), id: \.offset) { _, item in
                        Button(intent: HabitToggleIntent(id: item.habit.id, done: !item.done)) {
                            HStack(spacing: 8) {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(WidgetTint.habits)
                                Text(item.habit.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                    .strikethrough(item.done, color: .secondary)
                                    .foregroundStyle(item.done ? .secondary : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(WidgetLink.open("habits"))
        .widgetBackground()
    }
}

// MARK: - Lists (To-do, Shopping, ...)

struct ListWidgetView: View {
    let snapshot: WidgetSnapshot
    let listKey: String?
    let family: WidgetFamily

    var body: some View {
        let list = snapshot.list(listKey)
        let limit = family == .systemLarge ? 10 : (family == .systemMedium ? 4 : 3)
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
            HStack {
                Header(symbol: list?.symbol ?? "checklist", title: list?.name ?? "Lists", tint: WidgetTint.capture,
                       trailing: list.map { "\($0.items.count)" })
                Link(destination: WidgetLink.capture(list: list?.key)) {
                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(WidgetTint.capture)
                }
            }
            if let list, !list.items.isEmpty {
                ForEach(list.items.prefix(limit)) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Button(intent: ListItemDoneIntent(id: item.id)) {
                            Image(systemName: "circle").foregroundStyle(WidgetTint.capture)
                        }
                        .buttonStyle(.plain)
                        Text(item.text)
                            .font(.subheadline)
                            .lineLimit(family == .systemSmall ? 1 : 2)
                    }
                }
                if list.items.count > limit {
                    Text("\(list.items.count - limit) more").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Spacer(minLength: 0)
                Text(list == nil ? "No lists yet" : "All done").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(WidgetLink.capture(list: list?.key))
        .widgetBackground()
    }
}

// MARK: - Gym

struct GymWidgetView: View {
    let snapshot: WidgetSnapshot
    let family: WidgetFamily

    private var g: WidgetSnapshot.Gym { snapshot.gym }

    /// Why this day, under the title; not while a workout is going.
    private var reason: String? { g.inProgress ? nil : g.reason }

    private var line: String {
        if g.inProgress { return "\(g.setsDone) of \(g.setsTotal) sets done" }
        guard g.title != nil else { return g.hasPlan ? "Plan day has no exercises" : "Set up your plan" }
        return "\(g.exercises.count) exercises" + (g.minutes.map { " · about \($0) min" } ?? "")
    }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(g.inProgress ? "In progress" : "Next workout", systemImage: "dumbbell.fill").font(.headline).widgetAccentable()
                Text(g.title ?? "Empty workout").lineLimit(1)
                Text(reason ?? line).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("gym"))
            .widgetBackground(inset: 0) { Color.clear }
        default:
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(g.inProgress ? "IN PROGRESS" : "NEXT UP").font(.caption2.weight(.bold)).opacity(0.85)
                    Text(g.title ?? "Workout").font(.title3.bold()).lineLimit(reason == nil ? 2 : 1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if let reason {
                        Label(reason, systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(2)
                    }
                    // Small has room for one line: the reason says more than the count.
                    if reason == nil || family != .systemSmall {
                        Text(line).font(.caption).opacity(0.9).lineLimit(reason == nil ? 2 : 1)
                    }
                    Label(g.inProgress ? "Resume" : "Start", systemImage: "play.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.white, in: Capsule())
                        .foregroundStyle(WidgetTint.gym)
                }
                if family != .systemSmall, !g.exercises.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(g.exercises.prefix(5).enumerated()), id: \.offset) { _, name in
                            Text(name).font(.caption.weight(.medium)).lineLimit(1)
                        }
                        if g.exercises.count > 5 { Text("+\(g.exercises.count - 5) more").font(.caption2).opacity(0.8) }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(.white)
            .widgetURL(WidgetLink.open("gym"))
            .widgetBackground {
                LinearGradient(colors: [WidgetTint.gym, .red.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

// MARK: - Meals

/// What's next to eat and how the day adds up. A planned meal can be ticked here.
struct MealsWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let s = snapshot.mealsToday(at: date)
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(s.next.map { s.nextIsTomorrow ? "Tomorrow, \($0.slot.lowercased())" : $0.slot } ?? "Meals", systemImage: "fork.knife").font(.headline).widgetAccentable()
                Text(s.next?.title ?? (s.today.isEmpty ? "Nothing logged today" : "\(s.today.count) logged today")).lineLimit(1)
                if let line = numbers(s) { Text(line).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("meals"))
            .widgetBackground(inset: 0) { Color.clear }
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                summary(s).frame(maxWidth: .infinity, alignment: .leading)
                dayList(s.today).frame(maxWidth: .infinity, alignment: .leading)
            }
            .widgetURL(WidgetLink.open("meals"))
            .widgetBackground()
        default:
            summary(s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .widgetURL(WidgetLink.open("meals"))
                .widgetBackground()
        }
    }

    private func numbers(_ s: WidgetSnapshot.MealsSummary) -> String? {
        var parts: [String] = []
        if let k = s.kcal { parts.append("\(Int(safe: k.rounded())) kcal") }
        if let p = s.protein { parts.append("\(Int(safe: p.rounded())) g") }
        // "Today" so it isn't read as the planned meal's own numbers.
        return parts.isEmpty ? nil : "Today " + parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func summary(_ s: WidgetSnapshot.MealsSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Header(symbol: "fork.knife", title: "Meals", tint: WidgetTint.meals)
            Spacer(minLength: 0)
            if let next = s.next {
                Text(s.nextIsTomorrow ? "Tomorrow, \(next.slot.lowercased())" : next.slot).font(.caption).foregroundStyle(.secondary)
                Text(next.title).font(.headline).lineLimit(2).minimumScaleFactor(0.85)
            } else if let k = s.kcal {
                Text(Int(safe: k.rounded()).formatted()).font(.title.bold().monospacedDigit())
                Text(snapshot.meals?.kcalTarget.map { "of \($0.formatted()) kcal" } ?? "kcal today").font(.caption).foregroundStyle(.secondary)
                if let p = s.protein { Text("\(Int(safe: p.rounded())) g protein").font(.caption2).foregroundStyle(.secondary) }
            } else {
                Text(s.today.isEmpty ? "Nothing logged today" : "\(s.today.count) logged today").font(.subheadline.weight(.medium))
            }
            if s.next != nil, let line = numbers(s) { Text(line).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            if let next = s.next, !s.nextIsTomorrow, next.date <= date.addingTimeInterval(2 * 3600) {
                Button(intent: MealEatenIntent(id: next.id)) {
                    Label("Had it", systemImage: "checkmark").font(.caption.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(WidgetTint.meals)
                .padding(.top, 2)
            }
        }
    }

    private func dayList(_ items: [WidgetSnapshot.Meals.Item]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if items.isEmpty { Text("Tap to log a meal").font(.caption).foregroundStyle(.secondary) }
            ForEach(items.prefix(4)) { m in
                HStack(spacing: 7) {
                    Image(systemName: m.eaten ? "checkmark.circle.fill" : "circle")
                        .font(.footnote)
                        .foregroundStyle(m.eaten ? WidgetTint.meals : .secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(m.title).font(.caption.weight(.medium)).lineLimit(1)
                        Text(m.slot).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if items.count > 4 { Text("+\(items.count - 4) more").font(.caption2).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Dues

struct DuesWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let open = snapshot.openDues(at: date)
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Dues", systemImage: "creditcard.fill").font(.headline).widgetAccentable()
                if let first = open.first {
                    Text(first.due.name).lineLimit(1)
                    Text(dayText(first.days)).foregroundStyle(.secondary)
                } else {
                    Text("All clear")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("dues"))
            .widgetBackground(inset: 0) { Color.clear }
        default:
            let limit = family == .systemLarge ? 8 : 3
            VStack(alignment: .leading, spacing: 8) {
                Header(symbol: "creditcard.fill", title: "Dues", tint: WidgetTint.dues)
                if snapshot.dues.isEmpty {
                    Spacer(minLength: 0)
                    Text("Add card bills & renewals").font(.subheadline.weight(.medium))
                } else if open.isEmpty {
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(WidgetTint.dues)
                    Text("All paid").font(.subheadline.weight(.medium))
                } else {
                    ForEach(Array(open.prefix(limit).enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(item.due.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(dayText(item.days))
                                    .font(.caption)
                                    .foregroundStyle(item.days < 0 ? .red : (item.days <= 3 ? .orange : .secondary))
                            }
                            Spacer(minLength: 0)
                            if family != .systemSmall, let m = money(item.due.amount) {
                                Text(m).font(.subheadline.weight(.medium).monospacedDigit())
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .widgetURL(WidgetLink.open("dues"))
            .widgetBackground()
        }
    }
}

// MARK: - Countdowns

struct CountdownWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let next = snapshot.upcomingCountdowns(at: date).first
        switch family {
        case .accessoryCircular:
            VStack(spacing: 0) {
                Text(next.map { "\($0.days)" } ?? "–").font(.title2.bold())
                Text("days").font(.caption2)
            }
            .widgetURL(WidgetLink.open("countdowns"))
            .widgetBackground(inset: 0) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(next?.item.title ?? "Countdowns", systemImage: next?.item.symbol ?? "hourglass").font(.headline).lineLimit(1).widgetAccentable()
                Text(next.map { $0.days == 0 ? "Today" : "\($0.days) day\($0.days == 1 ? "" : "s") to go" } ?? "Nothing coming up")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("countdowns"))
            .widgetBackground(inset: 0) { Color.clear }
        case .accessoryInline:
            Label(next.map { "\($0.item.title) \(dayText($0.days).lowercased())" } ?? "No countdowns", systemImage: "hourglass")
                .widgetURL(WidgetLink.open("countdowns"))
                .widgetBackground(inset: 0) { Color.clear }
        default:
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: next?.item.symbol ?? "hourglass").font(.title3)
                Spacer(minLength: 0)
                if let next {
                    Text(next.days == 0 ? "Today" : "\(next.days)")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    if next.days > 0 { Text(next.days == 1 ? "day to" : "days to").font(.caption.weight(.semibold)).opacity(0.85) }
                    Text(next.item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                } else {
                    Text("Add something to look forward to").font(.subheadline.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(.white)
            .widgetURL(WidgetLink.open("countdowns"))
            .widgetBackground {
                LinearGradient(colors: [WidgetTint.countdowns, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

// MARK: - Air

struct AirWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    var body: some View {
        let air = snapshot.air
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(min(air.flatMap { date.timeIntervalSince($0.fetchedAt) > 24 * 3600 ? nil : $0.aqi } ?? 0, 500)), in: 0...500) {
                Text("AQI")
            } currentValueLabel: {
                // A day-old number is no longer the air outside.
                Text(air.flatMap { date.timeIntervalSince($0.fetchedAt) > 24 * 3600 ? nil : $0.aqi }.map { "\($0)" } ?? "–")
            }
            .gaugeStyle(.accessoryCircular)
            .widgetURL(WidgetLink.open("air"))
            .widgetBackground(inset: 0) { AccessoryWidgetBackground() }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Air", systemImage: "aqi.medium").font(.headline).widgetAccentable()
                if let air {
                    Text("AQI \(air.aqi.map { "\($0)" } ?? "–") · \(air.category ?? "")").lineLimit(1)
                    if date.timeIntervalSince(air.fetchedAt) > 3 * 3600 {
                        Text("Updated \(air.fetchedAt, style: .relative) ago").foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text("\(Int(safe: air.temperature.rounded()))° · \(air.summary)").foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text("Open Air once")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(WidgetLink.open("air"))
            .widgetBackground(inset: 0) { Color.clear }
        default:
            VStack(alignment: .leading, spacing: 2) {
                Header(symbol: "aqi.medium", title: air?.place ?? "Air", tint: WidgetTint.air)
                Spacer(minLength: 0)
                if let air {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(air.aqi.map { "\($0)" } ?? "–").font(.system(size: 38, weight: .bold, design: .rounded))
                        Text("AQI").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    Text(air.category ?? "")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(WidgetTint.aqi(air.level), in: Capsule())
                        .foregroundStyle((air.level ?? 0) >= 3 || (air.level ?? 0) == 0 ? .white : .black.opacity(0.85))
                    HStack(spacing: 4) {
                        Image(systemName: air.symbol).symbolRenderingMode(.multicolor)
                        Text("\(Int(safe: air.temperature.rounded()))°").font(.subheadline.weight(.semibold))
                        Text("\(Int(safe: air.high.rounded()))° / \(Int(safe: air.low.rounded()))°").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                    if date.timeIntervalSince(air.fetchedAt) > 3 * 3600 {
                        Text("Updated \(air.fetchedAt, style: .relative) ago").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text("Open Air in Ironloop to start").font(.subheadline.weight(.medium))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetURL(WidgetLink.open("air"))
            .widgetBackground()
        }
    }
}

// MARK: - Today (everything at a glance)

struct TodayWidgetView: View {
    let snapshot: WidgetSnapshot
    let date: Date
    let family: WidgetFamily

    private struct Row: Identifiable {
        let id: String
        let symbol: String
        let tint: Color
        let title: String
        let detail: String
        var urgent = false
    }

    private var rows: [Row] {
        var out: [Row] = []
        let m = snapshot.meds(at: date)
        if snapshot.hasMeds {
            let now: [String] = [m.pendingNow.isEmpty ? nil : "\(m.pendingNow.count) due now", m.missed > 0 ? "\(m.missed) missed" : nil].compactMap { $0 }
            let detail = !now.isEmpty ? now.joined(separator: " · ") : (m.next.map { "Next \($0.time.formatted(date: .omitted, time: .shortened)) · \(m.taken) of \(m.total) taken" } ?? "All done")
            out.append(Row(id: "meds", symbol: "pills.fill", tint: WidgetTint.meds, title: "Meds", detail: detail, urgent: m.missed > 0 || m.overdue))
        }
        let g = snapshot.gym
        if let title = g.title {
            out.append(Row(id: "gym", symbol: "dumbbell.fill", tint: WidgetTint.gym, title: "Gym",
                           detail: g.inProgress ? "\(title) · \(g.setsDone) of \(g.setsTotal) sets" : "Next: \(title)", urgent: g.inProgress))
        }
        let habits = snapshot.habitsToday(at: date)
        if !habits.isEmpty {
            let done = habits.filter(\.done).count
            out.append(Row(id: "habits", symbol: "checkmark.seal.fill", tint: WidgetTint.habits, title: "Habits",
                           detail: done == habits.count ? "All done today" : "\(done) of \(habits.count) done"))
        }
        let dues = snapshot.openDues(at: date).filter { $0.days <= 7 }
        if let first = dues.first {
            out.append(Row(id: "dues", symbol: "creditcard.fill", tint: WidgetTint.dues, title: "Dues",
                           detail: "\(first.due.name) \(dayText(first.days).lowercased())" + (dues.count > 1 ? " · +\(dues.count - 1)" : ""),
                           urgent: first.days <= 0))
        }
        if let todo = snapshot.list("todo"), !todo.items.isEmpty {
            out.append(Row(id: "capture", symbol: "checklist", tint: WidgetTint.capture, title: todo.name,
                           detail: todo.items.prefix(2).map(\.text).joined(separator: " · ")))
        }
        if let shop = snapshot.lists.first(where: { $0.key == "shopping" }), !shop.items.isEmpty {
            out.append(Row(id: "capture", symbol: "cart.fill", tint: WidgetTint.capture, title: shop.name,
                           detail: "\(shop.items.count) to buy"))
        }
        if let c = snapshot.upcomingCountdowns(at: date).first {
            out.append(Row(id: "countdowns", symbol: c.item.symbol, tint: WidgetTint.countdowns, title: c.item.title,
                           detail: dayText(c.days)))
        }
        return out
    }

    var body: some View {
        let all = rows
        let shown = Array(all.prefix(family == .systemLarge ? 8 : 4))
        VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : 7) {
            Text(date, format: .dateTime.weekday(.wide).day().month())
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            if shown.isEmpty {
                Text("Nothing on today").font(.subheadline.weight(.medium))
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                Link(destination: row.id == "capture" ? WidgetLink.capture : WidgetLink.open(row.id)) {
                    HStack(spacing: 10) {
                        Image(systemName: row.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(row.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 4)
                        Text(row.detail)
                            .font(.caption)
                            .foregroundStyle(row.urgent ? Color.red : Color.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            let due = snapshot.meds(at: date).pendingNow
            if family == .systemLarge, !due.isEmpty {
                Button(intent: TakeDueMedsIntent()) {
                    Label(due.count == 1 ? "Took \(due[0].name)" : "Took \(due.count) medicines", systemImage: "pills.fill").lineLimit(1).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(WidgetTint.meds)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetBackground()
    }
}
