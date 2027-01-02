import Accessibility
import SwiftData
import SwiftUI

struct DuesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DueItem.name) private var items: [DueItem]
    @State private var adding: DueKind?
    @State private var editing: DueItem?
    @State private var importing: DueImport?
    @State private var inboxBill: InboxItem?
    @State private var isFront = false
    private var inbox: HomeInbox { .shared }
    /// Just marked paid: one tap puts it back.
    @State private var paid: DuePayment?
    @State private var askAmount = false
    @State private var amountText = ""
    @State private var amountInvalid = false
    @State private var taps = PaidTaps()
    /// The bill whose Undo came too late.
    @State private var changedSince: String?

    private let tint = Module.dues.tint

    private struct Row: Identifiable {
        let item: DueItem
        let due: Date
        let status: DueStatus
        var id: UUID { item.id }
    }

    private var rows: [Row] {
        items.map { item in
            let (due, status) = item.current()
            return Row(item: item, due: due, status: status)
        }
        .sorted { $0.due < $1.due }
    }

    private var needsAction: [Row] {
        rows.filter {
            switch $0.status {
            case .overdue, .dueToday, .dueSoon: $0.item.kind != .warranty
            default: false
            }
        }
    }

    var body: some View {
        page
            .safeAreaInset(edge: .bottom) {
                if let paid { paidBar(paid).tint(tint).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .sensoryFeedback(.success, trigger: paid?.at) { _, now in now != nil }
            .task(id: "\(paid?.at.timeIntervalSince1970 ?? 0) \(askAmount)") {
                guard paid != nil, !askAmount, !UIAccessibility.isVoiceOverRunning else { return }
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                withAnimation { paid = nil }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                // Typing replaces the usual amount, instead of adding digits to it.
                guard askAmount, let field = note.object as? UITextField else { return }
                DispatchQueue.main.async { field.selectAll(nil) }
            }
            .alert(paid.map { "How much was \($0.name)?" } ?? "", isPresented: $askAmount) {
                TextField("Amount in ₹", text: $amountText).keyboardType(.decimalPad)
                Button("Save") {
                    guard let p = paid else { return }
                    guard let amount = DueText.amount(amountText) else {
                        amountInvalid = true
                        // Re-ask after SwiftUI finishes closing this alert, keeping the typed text.
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(0.6))
                            guard paid == p, !askAmount else { return }
                            askAmount = true
                        }
                        return
                    }
                    amountInvalid = false
                    if let noted = DueActions.note(amount, for: p, context: context) { paid = noted } else { tooLate(p) }
                }
                Button("Cancel", role: .cancel) { amountInvalid = false }
            } message: {
                Text(amountInvalid
                     ? "That isn't an amount. Enter a number like 1,250."
                     : "Shown as its usual amount from now on.")
            }
            .background {
                // Of its own: a view shows one alert at a time.
                Color.clear.alert("\(changedSince ?? "It") was changed since", isPresented: Binding(get: { changedSince != nil }, set: { if !$0 { changedSince = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Perhaps on your other device. Undo and Amount no longer apply, so it stays as it is now.")
                }
            }
    }

    private var page: some View {
        let _ = DayClock.shared.now
        return ScrollView {
            VStack(spacing: 18) {
                if !inbox.dues.isEmpty {
                    InboxRows(items: inbox.dues, tint: tint, onTap: { inboxBill = $0 }, onRemove: { item in
                        Task { await inbox.remove(item) }
                    })
                }
                if items.isEmpty {
                    emptyState
                } else {
                    PermissionNote(kind: .calendar) { await DueCalendar.sync(context: context) }
                    if needsAction.isEmpty {
                        summary
                    } else {
                        BreakdownButton(make: { dueBreakdown }, tint: tint, id: "dues.breakdown") { summary }
                    }
                    SideBySide {
                        ForEach(DueKind.allCases) { kind in
                            let list = rows.filter { $0.item.kind == kind && !Self.isFinished($0.item, $0.status) }
                            if !list.isEmpty { section(kind, list) }
                        }
                        let finished = rows.filter { Self.isFinished($0.item, $0.status) }
                        if !finished.isEmpty { finishedList(finished) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Dues")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ForEach(DueKind.allCases) { kind in
                        Button(kind.title, systemImage: kind.symbol) { adding = kind }
                    }
                } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add")
                .accessibilityIdentifier("dues.add")
            }
        }
        .refreshable { await inbox.refresh(context: context, force: true) }
        .task { await inbox.refresh(context: context) }
        .sheet(item: $adding) { DueEditView(kind: $0, item: nil) }
        .sheet(item: $editing) { DueEditView(kind: $0.kind, item: $0) }
        .sheet(item: $importing) { DueImportView(drafts: $0.drafts) }
        .sheet(item: $inboxBill) { DueEditView(kind: .bill, item: nil, inboxItem: $0) }
        .onChange(of: DeepLink.shared.dueImport, initial: true) { _, drafts in
            guard let drafts else { return }
            DeepLink.shared.dueImport = nil
            importing = DueImport(drafts: drafts)
        }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && adding == nil && editing == nil && importing == nil && inboxBill == nil && !askAmount
                ? CommandAction(title: "New bill") { adding = .bill }
                : nil
        )
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.dues.symbol, tint: tint, size: 72)
            Text("Nothing due yet").font(.title2.bold())
            Text("Add card bills, renewals and warranties. Each one goes into your calendar with reminders, and disappears once you mark it paid.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = .bill } label: {
                Text("Add a card bill").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.top, inbox.dues.isEmpty ? 60 : 24)
    }

    private var summary: some View {
        let overdue = needsAction.filter { if case .overdue = $0.status { return true }; return false }
        let next = needsAction.first
        let total = needsAction.compactMap(\.item.amount).reduce(0, +)
        return VStack(alignment: .leading, spacing: 6) {
            Text("NEXT 7 DAYS").font(.caption.weight(.bold)).opacity(0.8)
            if needsAction.isEmpty {
                Text("All clear").font(.largeTitle.bold())
                Text("Nothing due this week.").font(.subheadline).opacity(0.85)
            } else {
                Text("\(needsAction.count) due" + (overdue.isEmpty ? "" : " · \(overdue.count) overdue"))
                    .font(.largeTitle.bold())
                if let next {
                    Text("Next: \(next.item.name), \(Self.relative(next.status))")
                        .font(.subheadline)
                        .opacity(0.9)
                }
                if total > 0 {
                    HStack(spacing: 4) {
                        Text("About ₹\(Int(safe: total).formatted())")
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold)).opacity(0.9)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: overdueTint(overdue.isEmpty), startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .accessibilityIdentifier("dues.summary")
    }

    /// What "N due · About ₹X" is made of: each bill in the next 7 days and its amount.
    private var dueBreakdown: Breakdown {
        let total = needsAction.compactMap(\.item.amount).reduce(0, +)
        let rows = needsAction.map { r in
            Breakdown.Row(title: r.item.name,
                          detail: Self.relative(r.status).prefix(1).uppercased() + Self.relative(r.status).dropFirst()
                              + " · " + r.due.formatted(.dateTime.day().month(.abbreviated)),
                          value: r.item.amount,
                          shown: r.item.amount.map { "₹\(Int(safe: $0).formatted())" } ?? "No amount")
        }
        var notes: [String] = []
        let missing = needsAction.filter { $0.item.amount == nil }.count
        if missing > 0 { notes.append("\(missing) without a usual amount \(missing == 1 ? "isn't" : "aren't") in the total.") }
        notes.append("Amounts are the usual amount you set, so the real bill may differ.")
        return Breakdown(title: "Next 7 days", total: total > 0 ? "About ₹\(Int(safe: total).formatted())" : "\(needsAction.count) due",
                         sections: [.init(title: "Overdue and due soon", rows: rows)], notes: notes)
    }

    private func overdueTint(_ fine: Bool) -> [Color] {
        fine ? [tint, .purple.opacity(0.85)] : [.red, .orange.opacity(0.85)]
    }

    private func section(_ kind: DueKind, _ list: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(kind.plural).font(.title3.bold()).padding(.leading, 4)
            ForEach(list) { row in
                DueRow(item: row.item, due: row.due, status: row.status, tint: tint,
                       onOpen: { editing = row.item },
                       tapCounts: { taps.counts(row.item.id) },
                       onPaid: { markPaid(row) },
                       onNotPaid: { takeBack(row.item) })
            }
        }
    }

    /// Nothing left to do: a one-off bill or renewal that's paid, or a warranty that ended over a month ago.
    static func isFinished(_ item: DueItem, _ status: DueStatus, now: Date = .now) -> Bool {
        DueRule.isFinished(kind: item.kind, repeats: item.repeatRule, date: item.dueDate, status: status, now: now)
    }

    /// Finished items, folded away at the bottom so the list stays about what's coming.
    private func finishedList(_ list: [Row]) -> some View {
        DisclosureGroup {
            VStack(spacing: 0) {
                ForEach(list) { row in
                    Button { editing = row.item } label: {
                        HStack {
                            Image(systemName: row.item.kind.symbol).foregroundStyle(.secondary).frame(width: 28)
                            Text(row.item.name).foregroundStyle(.primary)
                            Spacer()
                            Text(row.item.kind == .warranty ? "Ended" : "Paid" + (row.item.lastPaid.map { " \(DueText.day($0))" } ?? "")).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Finished (\(list.count))").font(.headline).foregroundStyle(Color.secondary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("dues.finished")
    }

    private func markPaid(_ row: Row) {
        withAnimation {
            if row.status == .paid {
                unpay(row.item, due: row.due)
            } else {
                paid = DueActions.markPaid(row.item, due: row.due, context: context)
                AccessibilityNotification.Announcement("\(row.item.name) marked paid").post()
            }
        }
        Task { await DueCalendar.sync(context: context) }
    }

    /// The last payment, after the row has moved on to the next date.
    private func takeBack(_ item: DueItem) {
        guard let last = item.paidFor else { return }
        withAnimation {
            unpay(item, due: last)
        }
        Task { await DueCalendar.sync(context: context) }
    }

    private func unpay(_ item: DueItem, due: Date) {
        DueActions.markUnpaid(item, due: due, context: context)
        if paid?.id == item.id {
            paid = nil
            askAmount = false
            amountInvalid = false
        }
    }

    private func tooLate(_ p: DuePayment) {
        paid = nil
        // After the question about the amount has closed.
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            changedSince = p.name
        }
    }

    /// An overdue bill moves on to its next date at once, so this says what happened.
    private func paidBar(_ p: DuePayment) -> some View {
        let label = Label("Marked paid: \(p.name)", systemImage: "checkmark.circle.fill")
        let actions = HStack(spacing: 18) {
            if p.varies {
                Button("Amount") {
                    amountInvalid = false
                    amountText = (p.amount ?? p.oldAmount).map(DueText.field) ?? ""
                    askAmount = true
                }
                .accessibilityHint("Change what it came to this time")
                .accessibilityIdentifier("dues.paidAmount")
            }
            Button("Undo") {
                withAnimation {
                    if DueActions.undo(p, context: context) { paid = nil } else { tooLate(p) }
                }
                Task { await DueCalendar.sync(context: context) }
            }
            .accessibilityIdentifier("dues.undo")
        }
        .fontWeight(.semibold)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                label.lineLimit(1)
                Spacer(minLength: 8)
                actions
            }
            VStack(alignment: .leading, spacing: 10) {
                label
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    static func relative(_ s: DueStatus) -> String {
        switch s {
        case .paid: "paid"
        case .overdue(let d): DueText.overdue(days: d)
        case .dueToday: "due today"
        case .dueSoon(let d), .later(let d): DueText.ahead(days: d)
        case .expired: "ended"
        }
    }
}

private struct DueRow: View {
    let item: DueItem
    let due: Date
    let status: DueStatus
    let tint: Color
    let onOpen: () -> Void
    let tapCounts: () -> Bool
    let onPaid: () -> Void
    /// Takes the last payment back once the row is about the next one.
    let onNotPaid: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmUnpay = false
    @State private var ignoredTaps = 0

    var body: some View {
        let _ = DayClock.shared.now
        HStack(spacing: 14) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    VStack(spacing: 0) {
                        Text(due.formatted(.dateTime.day())).font(.title2.bold().monospacedDigit())
                        Text(due.formatted(.dateTime.month(.abbreviated)).uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(color)
                        if !Calendar.current.isDate(due, equalTo: .now, toGranularity: .year) {
                            Text(due.formatted(.dateTime.year()))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 54, height: 60)
                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                        // At the biggest text sizes the status and amount stack instead of running off the row.
                        let big = dynamicTypeSize.isAccessibilitySize
                        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            Text(DuesView.relative(status).capitalizedFirst + (status == .paid ? item.lastPaid.map { " \(DueText.day($0))" } ?? "" : ""))
                                .foregroundStyle(color)
                                .lineLimit(big ? nil : 1)
                                .fixedSize(horizontal: !big, vertical: false)
                            if let amount = item.amount, item.kind != .warranty {
                                Text("\(big ? "" : "· ")₹\(Int(safe: amount).formatted())").foregroundStyle(.secondary)
                            }
                        }
                        .font(.footnote.weight(.medium))
                        if status != .paid, let last = item.lastPaid {
                            Text("Last paid \(DueText.day(last))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("due.last.\(item.name)")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if item.autoPays, item.kind != .warranty {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 6)
                    .accessibilityLabel("Paid automatically")
                    .accessibilityIdentifier("due.auto.\(item.name)")
            } else if item.kind != .warranty {
                Button {
                    guard tapCounts() else {
                        ignoredTaps += 1
                        return
                    }
                    if status == .paid { confirmUnpay = true } else { onPaid() }
                } label: {
                    Text(status == .paid ? "Paid" : "Mark paid")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(status == .paid ? Color.green.opacity(0.15) : tint, in: Capsule())
                        .foregroundStyle(status == .paid ? .green : .white)
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.impact(weight: .light), trigger: ignoredTaps) { _, now in now > 0 }
                .accessibilityIdentifier("due.paid.\(item.name)")
                // One stray tap on a paid bill must not bring its reminders back.
                .confirmationDialog("Mark \(item.name) as not paid?", isPresented: $confirmUnpay, titleVisibility: .visible) {
                    Button("Not paid") { onPaid() }
                }
            }
        }
        .countsAsModal(when: confirmUnpay)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            if DueRule.canTakeBack(status: status, lastPaid: item.lastPaid, paidCycle: item.paidCycle) {
                Button("Last One Isn't Paid", systemImage: "arrow.uturn.backward", action: onNotPaid)
            }
        }
    }

    private var color: Color {
        switch status {
        case .paid: .green
        case .overdue, .expired: .red
        case .dueToday: .orange
        case .dueSoon: item.kind == .warranty ? .orange : .orange
        case .later: .secondary
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
