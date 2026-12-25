import SwiftData
import SwiftUI

/// On the Gym screen while there is something to decide: one row, or one line when all is well.
struct GymWeekCard: View {
    let review: WeekReview
    /// A workout this week makes the "nothing to change" line old news.
    let trainedThisWeek: Bool
    let open: () -> Void

    private let tint = Module.gym.tint

    var body: some View {
        if !review.changes.isEmpty {
            Button(action: open) {
                Card {
                    HStack(spacing: 14) {
                        IconBadge(symbol: "calendar", tint: tint, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your week").font(.headline).foregroundStyle(Color.primary)
                            Text(line).font(.subheadline).foregroundStyle(Color.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the changes proposed for this week")
            .accessibilityIdentifier("gym.week")
        } else if !trainedThisWeek {
            Label(review.note ?? review.quiet, systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .accessibilityIdentifier("gym.week.quiet")
        }
    }

    private var line: String {
        let n = review.changes.count
        return n == 1 ? review.changes[0].title : "\(n) changes to look at"
    }
}

/// The proposals, each with its reason. Every one is used or not with a tap; nothing else changes.
struct GymWeekSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var records: [GymWeekRecord]
    @Query private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @State private var words: String?
    @State private var asking = false
    @State private var asked = false
    @State private var misfit = false

    private let tint = Module.gym.tint

    private var review: WeekReview? { GymWeekDoer.review(records, sessions: sessions, days: days)?.review }

    var body: some View {
        let _ = DayClock.shared.now
        let shown = review
        NavigationStack {
            List {
                if let shown { content(shown) }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .bottom) {
                if let shown { bar(shown) }
            }
            .navigationTitle("Your week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { close(shown) }
                        .fontWeight(.semibold)
                        .keyboardShortcut(.save)
                        .accessibilityIdentifier("week.done")
                }
            }
        }
        .tint(tint)
        .countsAsModal()
        .sensoryFeedback(.success, trigger: shown?.changes.filter { $0.state == .used }.count) { old, new in (new ?? 0) > (old ?? 0) }
        .task { await ask() }
    }

    @ViewBuilder
    private func content(_ r: WeekReview) -> some View {
        if r.changes.isEmpty {
            Section { Text(r.quiet) }
        } else {
            Section {
                ForEach(Array(r.changes.enumerated()), id: \.element.id) { i, c in
                    GymWeekRow(change: c, index: i, tint: tint) { set([c.id], used: c.state != .used, r) }
                }
            } header: {
                Text("From what you logged").textCase(nil)
            } footer: {
                Text(misfit ? "One no longer fits: the plan was changed meanwhile." : "Only what you use changes. Tap again to take it back.")
            }
        }
        if asking || words != nil { coach }
        if let note = r.note {
            Section { Text(note).font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    private var coach: some View {
        Section {
            if let words {
                Text(words).font(.subheadline).accessibilityIdentifier("week.words")
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("The coach is having a look").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } header: {
            Label("Coach", systemImage: "sparkles").textCase(nil)
        } footer: {
            if words != nil { Text("Written by the assistant. It changes nothing.") }
        }
    }

    @ViewBuilder
    private func bar(_ r: WeekReview) -> some View {
        let open = r.changes.filter { $0.state != .used }
        if !open.isEmpty {
            Button { set(Set(open.map(\.id)), used: true, r) } label: {
                Text(open.count == 1 ? "Use It" : "Use All").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier("week.useAll")
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private func set(_ ids: Set<String>, used: Bool, _ r: WeekReview) {
        withAnimation { misfit = !GymWeekDoer.set(ids, used: used, in: r, context: context) }
    }

    private func close(_ r: WeekReview?) {
        if let r, !r.changes.isEmpty { GymWeekDoer.close(r, context: context) }
        dismiss()
    }

    private func ask() async {
        guard !asked, let r = review, GymWeek.asksCoach(r), ServerConfig.isConfigured || SayEngine.isTesting else { return }
        asked = true
        asking = true
        defer { asking = false }
        words = await GymWeekWords.about(r, history: GymHistory(sessions))
    }
}

private struct GymWeekRow: View {
    let change: WeekChange
    let index: Int
    let tint: Color
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var used: Bool { change.state == .used }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.title).font(.body.weight(.medium))
                    Text(change.reason).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if !typeSize.isAccessibilitySize { button }
            }
            if typeSize.isAccessibilitySize { button.padding(.leading, 42) }
        }
        .padding(.vertical, 4)
    }

    private var button: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                if used { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                Text(used ? "Used" : "Use")
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(used ? Color.green : tint)
        .fixedSize()
        .accessibilityLabel(used ? "Used: \(change.title). Take it back" : "Use: \(change.title)")
        .accessibilityIdentifier("week.use.\(index)")
    }

    private var symbol: String {
        switch change.kind {
        case .deload: "leaf"
        case .lighter: "arrow.down"
        case .hold: "equal"
        case .heavier: "arrow.up"
        case .swap: "arrow.triangle.2.circlepath"
        case .fewerSets: "minus"
        case .shorter: "clock"
        case .drop: "xmark"
        case .start: "calendar"
        }
    }
}
