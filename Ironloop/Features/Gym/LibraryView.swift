import SwiftUI

struct LibraryView: View {
    @State private var search = ""

    private var filtered: [Exercise] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return ExerciseLibrary.all }
        return ExerciseLibrary.all.filter {
            $0.name.lowercased().contains(q) || ($0.primaryMuscles + $0.secondaryMuscles).contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        List {
            ForEach(Exercise.Category.allCases, id: \.self) { cat in
                let items = filtered.filter { $0.category == cat }
                if !items.isEmpty {
                    Section(cat.title) {
                        ForEach(items) { ex in
                            NavigationLink {
                                ExerciseDetailView(exercise: ex)
                            } label: {
                                HStack(spacing: 12) {
                                    IconBadge(symbol: CategoryStyle.symbol(ex.category), tint: Module.gym.tint, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                    Text(ex.name)
                                    Text(ex.primaryMuscles.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("library.\(ex.id)")
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Exercise or muscle")
        .navigationTitle("Form guides")
        .tint(Module.gym.tint)
    }
}

struct ExerciseDetailView: View {
    let exercise: Exercise

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: CategoryStyle.symbol(exercise.category), tint: Module.gym.tint, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.category.title.uppercased())
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Module.gym.tint)
                            Text(exercise.equipment).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    FlowChips(primary: exercise.primaryMuscles, secondary: exercise.secondaryMuscles)
                }
                .padding(.vertical, 6)
            }
            numbered("Setup", exercise.setup, icon: "1.circle")
            numbered("How to do it", exercise.cues, icon: "checkmark.circle")
            Section("Common mistakes") {
                ForEach(exercise.mistakes, id: \.self) { m in
                    Label {
                        Text(m)
                    } icon: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    }
                }
            }
            if let safety = exercise.safety {
                Section("Safety") {
                    Label {
                        Text(safety)
                    } icon: {
                        Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.yellow)
                    }
                }
            }
            let variants = [("Easier option", exercise.easier), ("Next step up", exercise.harder)]
                .compactMap { label, id in id.flatMap(ExerciseLibrary.exercise).map { (label, $0) } }
            if !variants.isEmpty {
                Section("Variations") {
                    ForEach(variants, id: \.1.id) { label, ex in
                        NavigationLink {
                            ExerciseDetailView(exercise: ex)
                        } label: {
                            LabeledContent(label, value: ex.name)
                        }
                    }
                }
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.large)
        .tint(Module.gym.tint)
        .accessibilityIdentifier("detail.\(exercise.id)")
    }

    private func numbered(_ title: String, _ steps: [String], icon: String) -> some View {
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
            let size = view.sizeThatFits(.unspecified)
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
            let size = view.sizeThatFits(.unspecified)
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
}
