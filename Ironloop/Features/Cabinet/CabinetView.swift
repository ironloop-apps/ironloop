import SwiftData
import SwiftUI

@MainActor
@Observable
final class CabinetViewState {
    static let shared = CabinetViewState()
    var search: [CabinetKind: String] = [:]

    private init() {}

    func reset() { search = [:] }
}

/// One cabinet (medical or home). Same layout, separate data and colour.
struct CabinetView: View {
    let kind: CabinetKind

    @Environment(\.modelContext) private var context
    @Query(sort: \CabinetItem.name) private var allItems: [CabinetItem]
    @Query(sort: \Medication.name) private var meds: [Medication]
    @Bindable private var viewState = CabinetViewState.shared
    private var search: String {
        get { viewState.search[kind] ?? "" }
        nonmutating set { viewState.search[kind] = newValue }
    }
    @State private var searching = false
    @State private var editing: CabinetItem?
    @State private var adding = false
    @State private var throwing: CabinetItem?
    @State private var isFront = false
    @State private var puttingAway = false

    private var tint: Color { kind.module.tint }
    private var items: [CabinetItem] { allItems.filter { $0.kindRaw == kind.rawValue } }
    private var filtered: [CabinetItem] {
        items.filter { CabinetLogic.matches(search, name: $0.name, category: $0.category, usedFor: $0.usedFor, location: $0.location, notes: $0.notes) }
    }

    private var attention: [CabinetItem] {
        items.filter { item in
            if CabinetLogic.isLow(quantity: item.quantity, lowAt: item.lowAt) { return true }
            switch ExpiryStatus.of(item.expiry) {
            case .expired, .soon: return true
            default: return false
            }
        }
    }

    /// Scheduled medicines with tracked stock, shown read-only in the medical cabinet.
    private var scheduledStock: [Medication] {
        kind == .medical ? meds.filter { $0.isActive && $0.stock != nil } : []
    }

    var body: some View {
        let _ = DayClock.shared.now
        ScrollView {
            content
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .readableColumn()
        }
        .moduleBackground()
        .searchable(text: Binding(get: { search }, set: { search = $0 }), isPresented: $searching, prompt: kind == .medical ? "Name or what it's for" : "Search")
        .searchKeyboardStaysDown()
        .navigationTitle(kind.module.title)
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar { buttons }
        .sheet(isPresented: $adding) { CabinetEditView(kind: kind, item: nil) }
        .sheet(item: $editing) { CabinetEditView(kind: kind, item: $0) }
        .groceries(isPresented: $puttingAway)
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && editing == nil && throwing == nil
                ? CommandAction(title: "New item") { adding = true }
                : nil
        )
        .focusedSceneValue(
            \.findAction,
            isFront && !adding && editing == nil && throwing == nil
                ? CommandAction(title: "Search \(kind.module.title.lowercased())") { SearchFocus.focus(isPresented: $searching) }
                : nil
        )
    }

    private var content: some View {
        VStack(spacing: 18) {
            if items.isEmpty && scheduledStock.isEmpty {
                emptyState
            } else {
                if kind == .home, search.isEmpty, let done = GroceryShelf.shared.recent() { Card { GroceriesUndoRow(receipt: done) } }
                if search.isEmpty && !attention.isEmpty { attentionCard }
                SideBySide {
                    ForEach(categories, id: \.self) { category in
                        section(category, filtered.filter { $0.category == category })
                    }
                    if search.isEmpty && !scheduledStock.isEmpty { scheduledSection }
                }
                if !search.isEmpty && filtered.isEmpty {
                    Text("Nothing matches “\(search)”.").foregroundStyle(.secondary).padding(.top, 40)
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var buttons: some ToolbarContent {
        if kind == .home {
            ToolbarItem(placement: .primaryAction) {
                Button { Keyboard.close(); puttingAway = true } label: { Image(systemName: "camera.viewfinder") }
                    .accessibilityLabel("Put shopping away from a photo")
                    .accessibilityIdentifier("cabinet.groceries")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { adding = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add item")
                .accessibilityIdentifier("cabinet.add")
        }
    }

    private var categories: [String] {
        let used = Set(filtered.map(\.category))
        return kind.categories.filter(used.contains) + used.subtracting(kind.categories).sorted()
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: kind.module.symbol, tint: tint, size: 72)
            Text(kind == .medical ? "Your medicine cabinet" : "Your home cabinet").font(.title2.bold())
            Text(kind == .medical
                 ? "Keep track of what's at home — painkillers, first aid, syrups — and get warned before things expire."
                 : "Keep track of what you have at home and get a nudge before it runs out.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add first item").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            if kind == .home {
                Button("Start with a receipt", systemImage: "camera.viewfinder") { puttingAway = true }
                    .font(.subheadline.weight(.medium))
            }
        }
        .padding(.top, 60)
    }

    private var attentionCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Needs attention", systemImage: "exclamationmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                ForEach(attention) { item in
                    HStack {
                        Button { Keyboard.close(); editing = item } label: {
                            HStack {
                                Text(item.name).foregroundStyle(.primary)
                                Spacer()
                                StatusPill(item: item)
                            }
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button("Add to shopping", systemImage: "cart.badge.plus") { Shopping.add(item.name, context: context) }
                            Button("Edit", systemImage: "pencil") { Keyboard.close(); editing = item }
                            Button("Throw it out", systemImage: "trash", role: .destructive) { throwing = item }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.title3)
                                .frame(width: 34, height: 34)
                        }
                        .accessibilityLabel("Actions for \(item.name)")
                        .confirmationDialog(
                            "Throw out \(item.name)?",
                            isPresented: Binding(
                                get: { throwing === item },
                                set: { if !$0 && throwing === item { throwing = nil } }
                            ),
                            titleVisibility: .visible
                        ) {
                            Button("Throw it out", role: .destructive) { throwOut(item) }
                        }
                    }
                }
            }
        }
    }

    private func throwOut(_ item: CabinetItem) {
        throwing = nil
        context.delete(item)
        try? context.save()
        CabinetNotifier.reschedule(context: context)
    }

    private func section(_ title: String, _ list: [CabinetItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        ItemRow(item: item, tint: tint) { Keyboard.close(); editing = item }
                        if i < list.count - 1 { Divider().padding(.leading, 14) }
                    }
                }
            }
        }
    }

    private var scheduledSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("From your schedule").font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(scheduledStock.enumerated()), id: \.element.id) { i, med in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(med.name).font(.body.weight(.medium))
                                Text("Managed in Meds").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(med.stock ?? 0) left").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        if i < scheduledStock.count - 1 { Divider().padding(.leading, 14) }
                    }
                }
            }
        }
    }
}

private struct ItemRow: View {
    @Bindable var item: CabinetItem
    let tint: Color
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                    if !(item.usedFor + item.location).isEmpty {
                        Text([item.usedFor, item.location].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    StatusPill(item: item)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 0) {
                Button { change(-1) } label: { Image(systemName: "minus").frame(width: 44, height: 44).contentShape(Rectangle()) }
                Text("\(item.quantity)")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 26)
                Button { change(1) } label: { Image(systemName: "plus").frame(width: 44, height: 44).contentShape(Rectangle()) }
            }
            .frame(height: 34)
            .font(.footnote.weight(.bold))
            .buttonStyle(.plain)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    @Environment(\.modelContext) private var context

    private func change(_ by: Int) { CabinetActions.change(item, by: by, context: context) }
}

private struct StatusPill: View {
    let item: CabinetItem

    var body: some View {
        let _ = DayClock.shared.now
        if let s = status {
            Text(s.0)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(s.1.opacity(0.15), in: Capsule())
                .foregroundStyle(s.1)
        }
    }

    private var status: (String, Color)? {
        switch ExpiryStatus.of(item.expiry) {
        case .expired: return ("Expired", .red)
        case .soon(let days): return (days == 0 ? "Expires today" : "Expires in \(days)d", .orange)
        default: break
        }
        if CabinetLogic.isLow(quantity: item.quantity, lowAt: item.lowAt) {
            return (item.quantity == 0 ? "Out" : "Running low", .orange)
        }
        return nil
    }
}
