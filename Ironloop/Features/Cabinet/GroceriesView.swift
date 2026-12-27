import SwiftData
import SwiftUI

/// After the shop: photos of the receipt, the bags or the order, one list to confirm, one button.
extension View {
    func groceries(isPresented: Binding<Bool>) -> some View { modifier(GroceriesFlow(open: isPresented)) }
}

private struct GroceriesFlow: ViewModifier {
    @Binding var open: Bool
    /// Read, and waiting for the scanner to slide away.
    @State private var read: GroceryRead?
    @State private var review: Review?

    private struct Review: Identifiable {
        let id = UUID()
        let read: GroceryRead
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $open, onDismiss: next) { GroceryScanSheet { read = $0 } }
            .sheet(item: $review) { GroceriesView(read: $0.read) }
    }

    private func next() {
        guard let read else { return }
        self.read = nil
        review = Review(read: read)
    }
}

private struct GroceryScanSheet: View {
    @Environment(\.modelContext) private var context
    let onRead: (GroceryRead) -> Void

    var body: some View {
        PhotoScanSheet(
            title: "After the shop",
            hint: "Photograph the receipt, what's in the bags, or pick screenshots of an online order. Take a long receipt in two or three parts.",
            tint: Module.homeCabinet.tint, maxPhotos: GroceryLogic.mostPhotos, maxSide: 2200, initial: GrocerySamplePhoto.forTests
        ) { jpegs in
            let names = GroceryDoer.names(context)
            let r = try await ServerAPI.scanGroceries(jpegs: jpegs, stock: names.stock, shopping: names.shopping, categories: names.categories)
            guard !r.items.isEmpty else { return false }
            onRead(r)
            return true
        }
        .countsAsModal()
    }
}

/// UI tests have no camera: a receipt drawn here stands in for the photo.
private enum GrocerySamplePhoto {
    @MainActor static var forTests: [UIImage] {
        guard ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return [] }
        let size = CGSize(width: 420, height: 480)
        let picture = UIGraphicsImageRenderer(size: size).image { c in
            UIColor(white: 0.97, alpha: 1).setFill()
            c.fill(CGRect(origin: .zero, size: size))
            let style: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 24, weight: .regular), .foregroundColor: UIColor.darkGray]
            for (i, line) in GrocerySamples.lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 18, y: 20 + CGFloat(i) * 36), withAttributes: style)
            }
        }
        return [picture]
    }
}

/// The way in from the Shopping list. For a while afterwards it says what was put away, with Undo.
struct GroceriesRow: View {
    let action: () -> Void

    var body: some View {
        let _ = DayClock.shared.now
        if let done = GroceryShelf.shared.recent() { GroceriesUndoRow(receipt: done) }
        Button(action: action) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Back from the shop?").foregroundStyle(Color.primary)
                    Text("A photo of the receipt puts it all away").font(.footnote).foregroundStyle(Color.secondary)
                }
            } icon: {
                Image(systemName: "camera.viewfinder")
            }
        }
        .accessibilityIdentifier("groceries.open")
    }
}

struct GroceriesUndoRow: View {
    @Environment(\.modelContext) private var context
    let receipt: GroceryReceipt

    var body: some View {
        HStack {
            Label("Put away: \(receipt.summary)", systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("Undo") { withAnimation { GroceryDoer.undo(receipt, context: context) } }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityLabel("Undo putting the shopping away")
                .accessibilityIdentifier("groceries.undoLast")
        }
    }
}

/// Everything that was bought, sensible things ticked. Nothing changes before "Put Away".
struct GroceriesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let read: GroceryRead

    @State private var rows: [GroceryRow] = []
    @State private var loaded = false
    @State private var done: GroceryReceipt?
    @State private var showRest = false
    /// When the same shopping was put away already.
    @State private var before: Date?

    private let tint = Module.homeCabinet.tint

    var body: some View {
        NavigationStack {
            Group {
                if let done {
                    PutAwayView(receipt: done, bought: read.items.map { "\($0.name) \($0.what)" }) { undo(done) }
                } else {
                    confirm
                }
            }
            .navigationTitle(done == nil ? "Put away" : "Shopping")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buttons }
        }
        .tint(tint)
        // A swipe mustn't lose what was read.
        .interactiveDismissDisabled(done == nil)
        .unsavedFormGuard(done == nil) { dismiss() }
        .countsAsModal()
        .sensoryFeedback(.success, trigger: done?.at) { _, new in new != nil }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            rows = GroceryDoer.plan(read, context: context)
            let shop = GroceryShelf.shared.shop
            if GroceryLogic.untick(&rows, after: shop) { before = shop?.at }
        }
    }

    @ToolbarContentBuilder
    private var buttons: some ToolbarContent {
        if done == nil {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        if done != nil {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
                    .keyboardShortcut(.save)
                    .accessibilityIdentifier("groceries.done")
            }
        }
    }

    private var confirm: some View {
        List {
            if let before {
                Section {
                    Label("This looks like the shopping you put away at \(before.formatted(date: .omitted, time: .shortened)). What was put away then isn't ticked.", systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .accessibilityIdentifier("groceries.before")
                }
            }
            if has(.known) {
                Section { list(.known) } footer: {
                    if before == nil, rows.contains(where: { $0.place == .known && !$0.on && $0.stock != nil }) { Text("Not ticked: check that it is the same thing.") }
                }
            }
            if has(.offer) { offers }
            if has(.rest) {
                Section {
                    DisclosureGroup("Also bought (\(rows.filter { $0.place == .rest }.count))", isExpanded: $showRest) { list(.rest) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) { bar }
    }

    private var offers: some View {
        Section { list(.offer) } header: {
            HStack {
                Text("Keep track of these too?")
                Spacer()
                let all = rows.allSatisfy { $0.place != .offer || $0.on }
                Button(all ? "None" : "All") {
                    for i in rows.indices where rows[i].place == .offer { rows[i].on = !all }
                }
                .font(.subheadline)
                .accessibilityLabel(all ? "Add none of these" : "Add all of these")
                .accessibilityIdentifier("groceries.all")
            }
            .textCase(nil)
        } footer: {
            Text("New in your cabinet: you're told when they run out.")
        }
    }

    private func has(_ place: GroceryRow.Place) -> Bool { rows.contains { $0.place == place } }

    private func list(_ place: GroceryRow.Place) -> some View {
        ForEach($rows) { $row in
            if row.place == place { GroceryRowView(row: $row, tint: tint) }
        }
    }

    private var bar: some View {
        let summary = GroceryLogic.summary(rows)
        return VStack(spacing: 8) {
            Text(summary.isEmpty ? "Tick what to put away" : summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(action: putAway) {
                Text("Put Away").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(summary.isEmpty)
            .accessibilityIdentifier("groceries.putAway")
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func putAway() {
        guard done == nil else { return }
        let receipt = GroceryDoer.putAway(rows, context: context)
        withAnimation { done = receipt }
    }

    /// Back to the list, as it was ticked: usually one thing was wrong, not all of it.
    private func undo(_ receipt: GroceryReceipt) {
        GroceryDoer.undo(receipt, context: context)
        withAnimation { done = nil }
    }
}

private struct GroceryRowView: View {
    @Binding var row: GroceryRow
    let tint: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    private var counts: Bool { row.on && !row.isTickOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                tick
                if counts && !typeSize.isAccessibilitySize { stepper }
            }
            if counts && typeSize.isAccessibilitySize { stepper.padding(.leading, 36) }
        }
        .padding(.vertical, 2)
    }

    private var tick: some View {
        Button { withAnimation(.snappy) { row.on.toggle() } } label: {
            HStack(spacing: 12) {
                Image(systemName: row.on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(row.on ? tint : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(row.on ? .isSelected : [])
        .accessibilityIdentifier("groceries.row.\(row.title)")
    }

    private var detail: String {
        var parts: [String] = []
        if let stock = row.stock { parts.append("\(stock.quantity) → \(stock.quantity + row.amount) \(stock.unit)".trimmingCharacters(in: .whitespaces)) }
        if row.isTickOnly { parts.append("Off your list") }
        parts.append(GroceryLogic.detail(row))
        if let date = row.expiry { parts.append("expires \(date.formatted(.dateTime.day().month(.abbreviated).year()))") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            Button { row.amount = max(1, row.amount - 1) } label: { sign("minus") }
                .disabled(row.amount <= 1)
                .accessibilityLabel("One less \(row.title)")
            Text(row.stock == nil ? "\(row.amount)" : "+\(row.amount)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .frame(minWidth: 34)
            Button { row.amount = min(9999, row.amount + 1) } label: { sign("plus") }
                .accessibilityLabel("One more \(row.title)")
        }
        .font(.footnote.weight(.bold))
        .buttonStyle(.plain)
        .frame(height: 34)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .fixedSize()
    }

    private func sign(_ name: String) -> some View {
        Image(systemName: name).frame(width: 40, height: 44).contentShape(Rectangle())
    }
}

/// Done: what changed, one Undo, and below it what could be for dinner.
private struct PutAwayView: View {
    let receipt: GroceryReceipt
    let bought: [String]
    let undo: () -> Void

    @Environment(\.modelContext) private var context
    @Query private var recipes: [Recipe]
    @State private var own: [GroceryLogic.Dinner] = []
    @State private var ideas: [ServerAPI.MealPick] = []
    @State private var thinking = false
    @State private var asked = false
    /// What was put on tonight's plan here, by title.
    @State private var planned: [String: UUID] = [:]
    @State private var opened: Recipe?

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Put away").font(.title3.bold())
                        Text(receipt.isEmpty ? "Nothing needed changing" : receipt.summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("Undo", action: undo)
                        .fontWeight(.semibold)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("groceries.undo")
                }
                .padding(.vertical, 4)
            }
            if thinking || !own.isEmpty || !ideas.isEmpty { dinner }
        }
        .listStyle(.insetGrouped)
        .navigationDestination(item: $opened) { RecipeView(recipe: $0) }
        .task { await look() }
    }

    private var dinner: some View {
        Section("You could cook tonight") {
            if thinking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking at what's there").foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
            ForEach(own) { d in
                DinnerRow(title: d.title, line: line(minutes(of: d.id), ownLine(d)), ahead: recipes.first { $0.id == d.id }?.ahead ?? "", isPlanned: planned[d.title] != nil, open: opener(d.id)) {
                    toggle(d.title, recipe: d.id, minutes: minutes(of: d.id))
                }
            }
            ForEach(Array(ideas.enumerated()), id: \.offset) { _, p in
                let id = UUID(uuidString: p.recipe_id)
                DinnerRow(title: p.title, line: line(p.minutes, p.why), ahead: p.ahead ?? "", caution: p.caution, isPlanned: planned[p.title] != nil, open: opener(id)) {
                    toggle(p.title, recipe: id, kcal: p.kcal, protein: p.protein_g, minutes: p.minutes, notes: p.ahead ?? "")
                }
            }
        }
    }

    /// Opens the saved recipe; an idea without one opens nothing.
    private func opener(_ id: UUID?) -> (() -> Void)? {
        guard let recipe = recipes.first(where: { $0.id == id }) else { return nil }
        return { opened = recipe }
    }

    private func minutes(of id: UUID) -> Int? { recipes.first { $0.id == id }?.minutes }

    private func line(_ minutes: Int?, _ rest: String) -> String {
        [RecipeLogic.duration(minutes), rest].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func ownLine(_ d: GroceryLogic.Dinner) -> String {
        d.missing.isEmpty ? "Everything is there" : "Check you have \(d.missing.formatted(.list(type: .and)))"
    }

    private func toggle(_ title: String, recipe: UUID?, kcal: Double? = nil, protein: Double? = nil, minutes: Int? = nil, notes: String = "") {
        if let id = planned.removeValue(forKey: title) {
            GroceryDoer.unplan(id, context: context)
        } else {
            planned[title] = GroceryDoer.planTonight(title, recipe: recipe, kcal: kcal, protein: protein, minutes: minutes, notes: notes, context: context)
        }
    }

    /// Your own recipes need no assistant; without one that fits, it is asked once.
    private func look() async {
        guard !asked else { return }
        asked = true
        own = GroceryDoer.dinners(bought: bought, context: context)
        guard own.isEmpty, ServerConfig.isConfigured || SayEngine.isTesting else { return }
        thinking = true
        defer { thinking = false }
        ideas = (try? await GroceryDoer.ideas(bought: bought, context: context)) ?? []
    }
}

private struct DinnerRow: View {
    let title: String
    let line: String
    var ahead = ""
    var caution = ""
    let isPlanned: Bool
    let open: (() -> Void)?
    let plan: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let open {
                Button(action: open) {
                    HStack(spacing: 8) {
                        words
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the recipe")
                .accessibilityIdentifier("groceries.dinner.\(title)")
            } else {
                words
            }
            Button(action: plan) {
                Image(systemName: isPlanned ? "checkmark" : "calendar.badge.plus").frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(isPlanned ? Color.green : Module.meals.tint)
            .accessibilityLabel(isPlanned ? "Take \(title) off tonight's plan" : "Plan \(title) for tonight")
            .accessibilityIdentifier("groceries.plan.\(title)")
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            Text(isPlanned ? "Planned for tonight, in Meals" : line).font(.footnote).foregroundStyle(Color.secondary)
            if !ahead.isEmpty { Label(ahead, systemImage: "hourglass").font(.footnote).foregroundStyle(Color.secondary) }
            if !caution.isEmpty { Text(caution).font(.footnote).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
