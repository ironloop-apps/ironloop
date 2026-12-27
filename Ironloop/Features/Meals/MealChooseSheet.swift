import SwiftData
import SwiftUI

/// "Paneer wrap or dosa?", or a photo of the menu. Claude picks, knowing what you've had lately.
struct MealChooseSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var choice: ServerAPI.MealChoice?
    @State private var working = false
    @State private var task: Task<Void, Never>?
    @State private var scanning = false
    @State private var error: String?
    /// The suggestion being changed, by position.
    @State private var altering: Int?
    /// Suggestions as first given, for going back.
    @State private var originals: [Int: ServerAPI.MealPick] = [:]
    @State private var asked = ""
    @FocusState private var focused: Bool

    private let tint = Module.meals.tint
    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            TextField("Paneer wrap, dosa or pasta? Something light…", text: $text, axis: .vertical)
                                .lineLimit(2...5)
                                .focused($focused)
                                .onReturnSubmit { Task { await ask() } }
                                .accessibilityIdentifier("choose.text")
                            HStack {
                                Button("Menu or fridge", systemImage: "camera") { focused = false; scanning = true }
                                    .font(.subheadline)
                                    .disabled(working)
                                    .accessibilityIdentifier("choose.photo")
                                Spacer()
                                Button { task = Task { await ask() } } label: {
                                    if working { ProgressView() } else { Text("Choose").fontWeight(.semibold) }
                                }
                                .buttonStyle(.borderedProminent)
                                .buttonBorderShape(.capsule)
                                .disabled(typed.isEmpty || working)
                                .accessibilityIdentifier("choose.go")
                            }
                        }
                    }
                    if working {
                        CarryOnNote().padding(.horizontal, 4)
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange).padding(.horizontal, 4)
                    }
                    if let choice { result(choice) }
                    Text("Claude sees your recent meals, targets, recipes, kitchen, medicines, allergies and conditions. With an allergy, always check the label or ask the kitchen.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
                .padding(20)
                .readableColumn(700)
            }
            .moduleBackground()
            .tint(tint)
            .navigationTitle("Help me choose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { task?.cancel(); dismiss() }
                        .shortcut(.cancelAction, when: !scanning && altering == nil)
                }
            }
            .sheet(isPresented: $scanning) {
                PhotoScanSheet(title: "Menu or fridge", hint: "Photograph the menu, or what's in the fridge. Up to three photos, sharp enough to read.",
                               tint: tint, maxSide: 2000) { jpegs in
                    let q = typed
                    let r = try await ServerAPI.chooseMeal(text: q, jpegs: jpegs, context: MealContext.build(context))
                    guard !r.unreadable, !r.picks.isEmpty else { return false }
                    error = nil
                    show(r, asked: q)
                    return true
                }
            }
            .sheet(item: Binding(get: { altering.map(PickSlot.init) }, set: { altering = $0?.id })) { slot in
                if let picks = choice?.picks, picks.indices.contains(slot.id) {
                    let p = picks[slot.id]
                    AlterPickSheet(pick: p, question: asked) { new in
                        // only onto the suggestion it was asked about
                        guard let now = choice?.picks, now.indices.contains(slot.id), now[slot.id] == p else { return }
                        if originals[slot.id] == nil { originals[slot.id] = p }
                        choice?.picks[slot.id] = new
                    }
                }
            }
            .onAppear { focused = true }
        }
    }

    private struct PickSlot: Identifiable { let id: Int }

    private func show(_ r: ServerAPI.MealChoice, asked q: String) {
        originals = [:]
        asked = q.isEmpty ? "from a photo of a menu or fridge" : q
        choice = r
    }

    @ViewBuilder
    private func result(_ c: ServerAPI.MealChoice) -> some View {
        Text(c.summary).font(.title3.weight(.semibold)).padding(.horizontal, 4)
            .accessibilityIdentifier("choose.summary")
        ForEach(Array(c.picks.enumerated()), id: \.offset) { n, p in
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.title).font(.headline)
                    let time = RecipeLogic.duration(p.minutes)
                    if !time.isEmpty {
                        Label(time, systemImage: "clock").font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("choose.time.\(n)")
                    }
                    let numbers = MealLogic.line(MealNutrition(kcal: p.kcal, protein: p.protein_g))
                    if !numbers.isEmpty { Text(numbers).font(.footnote).foregroundStyle(.secondary) }
                    Text(p.why).font(.subheadline)
                    if let ahead = p.ahead, !ahead.isEmpty { Label(ahead, systemImage: "hourglass").font(.footnote).foregroundStyle(.secondary) }
                    if !p.caution.isEmpty {
                        Label(p.caution, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                    }
                    HStack(spacing: 10) {
                        Button("I'll have this") { have(p) }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("choose.have.\(n)")
                        Button("Change it", systemImage: "wand.and.stars") { focused = false; altering = n }
                            .accessibilityIdentifier("choose.alter.\(n)")
                    }
                    .font(.subheadline)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    if let first = originals[n] {
                        Button("Back to \(first.title)", systemImage: "arrow.uturn.backward") {
                            choice?.picks[n] = first
                            originals[n] = nil
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func ask() async {
        let q = typed
        guard !q.isEmpty, !working else { return }
        focused = false
        working = true
        error = nil
        defer { working = false }
        do {
            let r = try await ServerAPI.chooseMeal(text: q, context: MealContext.build(context))
            if r.picks.isEmpty { error = r.summary.isEmpty ? "Couldn't find anything to choose between." : r.summary } else { show(r, asked: q) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func have(_ p: ServerAPI.MealPick) {
        let m = Meal(title: p.title, slot: .at(.now), date: .now)
        m.nutrition = .read(kcal: p.kcal, protein: p.protein_g)
        m.recipeID = UUID(uuidString: p.recipe_id)
        m.minutes = p.minutes
        m.servings = max(1, (try? context.fetch(FetchDescriptor<MealProfile>()))?.first?.people ?? 1)
        context.insert(m)
        try? context.save()
        dismiss()
    }
}
