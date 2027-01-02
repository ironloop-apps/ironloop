import PhotosUI
import SwiftData
import SwiftUI

/// Browse every exercise, or pick one (when `onPick` is set).
struct LibraryView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case all, guided, mine
        var id: String { rawValue }
        var title: String {
            switch self {
            case .guided: "Guided"
            case .mine: "Mine"
            case .all: "All"
            }
        }
    }

    var onPick: ((Exercise) -> Void)?
    var onCancel: (() -> Void)? = nil

    @Query(sort: \CustomExercise.createdAt) private var customs: [CustomExercise]
    @State private var search = ""
    @State private var searching = false
    @State private var scope: Scope = .all
    @State private var category: Exercise.Category?
    @State private var gear: Exercise.Gear?
    @State private var creating = false
    @State private var guide: Exercise?
    @State private var isFront = false

    private var pool: [Exercise] {
        let mine = customs.map(\.exercise)
        switch scope {
        case .guided: return ExerciseLibrary.guided
        case .mine: return mine
        case .all: return ExerciseLibrary.guided + mine + ExerciseLibrary.database
        }
    }

    private var filtered: [Exercise] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        // Searching looks through everything, whatever scope is selected.
        let base = q.isEmpty ? pool : ExerciseLibrary.guided + customs.map(\.exercise) + ExerciseLibrary.database
        return base.filter { ex in
            (category == nil || ex.category == category)
                && (gear == nil || ex.gear == gear)
                && ex.matches(q)
        }
    }

    var body: some View {
        let items = filtered
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Show", selection: $scope) {
                        ForEach(Scope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .accessibilityIdentifier("library.scope")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChip(title: "Any muscle", selected: category == nil) { category = nil }
                            ForEach(Exercise.Category.allCases) { c in
                                FilterChip(title: c.title, selected: category == c) { category = category == c ? nil : c }
                            }
                        }
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            FilterChip(title: "Any equipment", selected: gear == nil) { gear = nil }
                            ForEach(Exercise.Gear.filters) { g in
                                FilterChip(title: g.title, selected: gear == g) { gear = gear == g ? nil : g }
                                    .accessibilityIdentifier("library.gear.\(g.rawValue)")
                            }
                        }
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
            if items.isEmpty {
                ContentUnavailableView {
                    Label(scope == .mine && search.isEmpty ? "No exercises of your own yet" : "Nothing found", systemImage: "magnifyingglass")
                } description: {
                    Text("Add any exercise with the + button.")
                }
            } else {
                Section(search.isEmpty ? "\(items.count) exercises" : "\(items.count) found") {
                    ForEach(items) { ex in row(ex) }
                }
            }
        }
        .searchable(text: $search, isPresented: $searching, prompt: "Exercise, muscle or equipment")
        .searchKeyboardStaysDown()
        .navigationTitle(onPick == nil ? "Exercises" : "Add exercise")
        .toolbar {
            if let onCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                        .shortcut(.cancelAction, when: isFront && !creating && guide == nil && !searching)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { creating = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New exercise")
                    .accessibilityIdentifier("library.new")
            }
        }
        .navigationDestination(item: $guide) { ExerciseDetailView(exercise: $0) }
        .sheet(isPresented: $creating) {
            CustomExerciseEditView(existing: nil) { created in
                if let onPick { onPick(created) } else { scope = .mine }
            }
        }
        .tint(Module.gym.tint)
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !creating && guide == nil
                ? CommandAction(title: "New exercise") { creating = true }
                : nil
        )
        .focusedSceneValue(
            \.findAction,
            isFront && !creating && guide == nil
                ? CommandAction(title: "Search exercises") { SearchFocus.focus(isPresented: $searching) }
                : nil
        )
    }

    @ViewBuilder
    private func row(_ ex: Exercise) -> some View {
        let text = HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ex.name).lineLimit(2)
                Text(subtitle(ex)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            // In the Guided tab every row has a guide, so only mark them elsewhere.
            if ex.hasGuide && (scope != .guided || !search.isEmpty) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(Module.gym.tint)
                    .accessibilityLabel("Full form guide")
            }
        }
        if let onPick {
            // Picking: the photo opens the form guide, the rest of the row picks the exercise.
            HStack(spacing: 12) {
                Button { guide = ex } label: { ExerciseThumb(exercise: ex) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Form guide for \(ex.name)")
                    .accessibilityIdentifier("pickguide.\(ex.id)")
                Button { onPick(ex) } label: { text.contentShape(Rectangle()) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("pick.\(ex.id)")
            }
        } else {
            // A button, not a link, so the keyboard is closed before the guide opens.
            Button {
                Keyboard.close()
                guide = ex
            } label: {
                HStack(spacing: 12) {
                    ExerciseThumb(exercise: ex)
                    text
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("library.\(ex.id)")
        }
    }

    private func subtitle(_ ex: Exercise) -> String {
        let muscles = ex.primaryMuscles.prefix(2).joined(separator: ", ")
        return [muscles, ex.equipment].filter { !$0.isEmpty && $0 != "None" }.joined(separator: " · ")
    }
}

private struct FilterChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selected ? Module.gym.tint : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct ExerciseDetailView: View {
    let exercise: Exercise

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var prefs: [ExercisePreference]
    @Query private var customs: [CustomExercise]
    /// Held here, so the form stays open when another device deletes the exercise.
    @State private var editing: CustomExercise?
    @State private var confirmDelete = false

    private var own: CustomExercise? { customs.first { $0.id == exercise.id } }
    /// Your own exercise as it is now (after edits), otherwise the one passed in.
    private var current: Exercise { own?.exercise ?? exercise }

    var body: some View {
        let ex = current
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    if PhotoStore.count(for: ex) > 0 {
                        ExercisePhotoPager(exercise: ex)
                    }
                    HStack(spacing: 8) {
                        Text(ex.category.title.uppercased())
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Module.gym.tint)
                        if let level = ex.level {
                            Text("· \(level.capitalized)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    if !ex.equipment.isEmpty, ex.equipment != "None" {
                        Label(ex.equipment, systemImage: "dumbbell").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !(ex.primaryMuscles + ex.secondaryMuscles).isEmpty {
                        FlowChips(primary: ex.primaryMuscles, secondary: ex.secondaryMuscles)
                    }
                }
                .padding(.vertical, 6)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }
            if ex.hasGuide {
                numbered("Setup", ex.setup)
                numbered("How to do it", ex.cues)
                Section("Common mistakes") {
                    ForEach(ex.mistakes, id: \.self) { m in
                        Label { Text(m) } icon: { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                    }
                }
                if let safety = ex.safety {
                    Section("Safety") {
                        Label { Text(safety) } icon: { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.yellow) }
                    }
                }
            } else if !ex.instructions.isEmpty {
                numbered(ex.source == .custom ? "Notes" : "How to do it", ex.instructions)
            }
            let variants = [("Easier option", ex.easier), ("Next step up", ex.harder)]
                .compactMap { label, id in id.flatMap(ExerciseLibrary.exercise).map { (label, $0) } }
            if !variants.isEmpty {
                Section("Variations") {
                    ForEach(variants, id: \.1.id) { label, v in
                        NavigationLink { ExerciseDetailView(exercise: v) } label: { LabeledContent(label, value: v.name) }
                    }
                }
            }
            if ex.measure == .weightReps {
                Section {
                    StepEditor(value: Binding(get: { ExerciseLibrary.increment(for: ex.id) }, set: setIncrement))
                } header: {
                    Text("Your settings")
                } footer: {
                    Text("How much the weight goes up when you hit the top of your rep range. Match it to the smallest jump your gym has.")
                }
            }
            if ex.source == .custom {
                Section {
                    Button("Edit exercise") { editing = own }
                    Button("Delete exercise", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Delete \(ex.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { deleteOwn() }
                        } message: {
                            Text("It's also removed from your plan. Past workouts keep their sets.")
                        }
                }
            }
            if ex.source != .custom {
                Section {
                } footer: {
                    Text(ex.source == .guided
                         ? "Form guide written for Ironloop. Photos from free-exercise-db (public domain)."
                         : "Steps and photos from free-exercise-db (public domain). Photos download the first time you open them.")
                }
            }
        }
        .navigationTitle(ex.name)
        .navigationBarTitleDisplayMode(.large)
        .tint(Module.gym.tint)
        .accessibilityIdentifier("detail.\(ex.id)")
        .sheet(item: $editing) { CustomExerciseEditView(existing: $0) { _ in } }
    }

    private func setIncrement(_ value: Double) {
        if let p = prefs.first(where: { $0.exerciseID == exercise.id }) {
            p.increment = value
        } else {
            context.insert(ExercisePreference(exerciseID: exercise.id, increment: value))
        }
        ExerciseLibrary.incrementOverrides[exercise.id] = value
        try? context.save()
    }

    private func deleteOwn() {
        guard let own else { return }
        let id = own.id
        if let slots = try? context.fetch(FetchDescriptor<DaySlot>(predicate: #Predicate { $0.exerciseID == id })) {
            slots.forEach(context.delete)
        }
        // A workout still going would keep its sets to do, under a card it no longer shows.
        if let open = try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt == nil })) {
            for session in open { session.sets(for: id).filter { !$0.done }.forEach(context.delete) }
        }
        context.delete(own)
        try? context.save()
        dismiss()
    }

    private func numbered(_ title: String, _ steps: [String]) -> some View {
        Section(title) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.subheadline.bold()).foregroundStyle(.tint).frame(width: 18)
                    Text(step)
                }
            }
        }
    }
}

/// Weight step, stored in kg: 0.5 to 10 kg, or 2.5 to 20 lb (5 lb for an add-on plate).
private struct StepEditor: View {
    @Binding var value: Double

    var body: some View {
        let unit = WeightUnit.current
        let shown = Binding(get: { unit.shown(value) }, set: { value = unit.kg($0) })
        Stepper(value: shown, in: unit == .lb ? 2.5...20 : 0.5...10, step: unit == .lb ? 2.5 : 0.5) {
            LabeledContent("Weight step", value: TargetFormat.weight(value))
        }
        .accessibilityIdentifier("detail.step")
    }
}

/// Add or edit one of your own exercises.
struct CustomExerciseEditView: View {
    let existing: CustomExercise?
    let onSave: (Exercise) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var category: Exercise.Category = .other
    @State private var measure: Exercise.Measure = .weightReps
    @State private var equipment = ""
    @State private var notes = ""
    @State private var photo: Data?
    @State private var pickerItem: PhotosPickerItem?
    /// A chosen photo still loading: saving waits for it, or it would be left out.
    @State private var loadingPhoto = 0
    @State private var photoFailed = false
    @State private var openedID: String?
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let name: String
        let category: Exercise.Category
        let measure: Exercise.Measure
        let equipment: String
        let notes: String
        let photo: Data?
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name,
            category: category,
            measure: measure,
            equipment: equipment,
            notes: notes,
            photo: photo
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("custom.name")
                    Picker("Muscle group", selection: $category) {
                        ForEach(Exercise.Category.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Log as", selection: $measure) {
                        ForEach(Exercise.Measure.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Equipment (optional)", text: $equipment)
                }
                Section {
                    TextField("One step or cue per line", text: $notes, axis: .vertical)
                        .lineLimit(3...10)
                } header: {
                    Text("Notes")
                }
                Section("Photo") {
                    if let photo, let img = UIImage(data: photo) {
                        Image(uiImage: img).resizable().scaledToFit()
                            .frame(maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Button("Remove photo", role: .destructive) { self.photo = nil }
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(photo == nil ? "Choose a photo" : "Change photo", systemImage: "photo")
                    }
                    if loadingPhoto > 0 {
                        HStack(spacing: 8) { ProgressView(); Text("Loading photo…").foregroundStyle(.secondary) }
                    }
                    if photoFailed {
                        Text("The photo couldn't be loaded. Choose it again.").font(.footnote).foregroundStyle(.orange)
                        Button("Dismiss") { photoFailed = false }
                    }
                }
            }
            .navigationTitle(existing == nil ? "New exercise" : "Edit exercise")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || loadingPhoto > 0)
                        .shortcut(.save, when: !confirmDiscard && loadingPhoto == 0)
                        .accessibilityIdentifier("custom.save")
                }
            }
            .onChange(of: pickerItem) {
                guard let item = pickerItem else { return }
                loadingPhoto += 1
                photoFailed = false
                Task {
                    defer { loadingPhoto -= 1 }
                    if let data = try? await item.loadTransferable(type: Data.self), let small = Self.shrink(data) {
                        photo = small
                    } else {
                        photoFailed = true
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let e = existing {
                    openedID = e.id
                    name = e.name
                    category = e.category
                    measure = e.measure
                    equipment = e.equipment
                    notes = e.notes
                    photo = e.photo
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.gym.tint)
    }

    private func save() {
        guard !saving, loadingPhoto == 0 else { return }
        saving = true
        let live = context.still(existing)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if existing != nil, live == nil, !hasChanges { return dismiss() }
        let item = live ?? CustomExercise(name: "")
        // Made again: past workouts know it by its old id.
        if live == nil, let openedID { item.id = openedID }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        if edits.changed(\.name) { item.name = name.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.category) { item.category = category }
        if edits.changed(\.measure) { item.measure = measure }
        if edits.changed(\.equipment) { item.equipment = equipment.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.notes) { item.notes = notes }
        if edits.changed(\.photo) { item.photo = photo }
        if live == nil { context.insert(item) }
        try? context.save()
        ExerciseLibrary.custom[item.id] = item.exercise
        if let photo = item.photo { ExerciseLibrary.customPhotos[item.id] = photo } else { ExerciseLibrary.customPhotos[item.id] = nil }
        onSave(item.exercise)
        dismiss()
    }

    /// Keeps stored photos small: longest side 1200 px, JPEG.
    static func shrink(_ data: Data) -> Data? {
        guard let img = UIImage(data: data) else { return nil }
        let scale = min(1, 1200 / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let out = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        return out.jpegData(compressionQuality: 0.8)
    }
}

/// Muscle chips that wrap onto new lines.
private struct FlowChips: View {
    let primary: [String]
    let secondary: [String]

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(primary, id: \.self) { Chip(text: $0, tint: Module.gym.tint) }
            ForEach(secondary, id: \.self) { Chip(text: $0) }
        }
    }
}

/// Minimal wrapping layout for chips.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = fitted(view, width: width)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = fitted(view, width: bounds.width)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    /// A chip's natural size, but never wider than the row, so a long name truncates instead of running off.
    private func fitted(_ view: LayoutSubview, width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        guard size.width > width, width.isFinite else { return size }
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
