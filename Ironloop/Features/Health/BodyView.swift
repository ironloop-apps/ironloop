import Charts
import SwiftData
import SwiftUI

/// Weight, blood pressure, sugar and the like. Photograph the device's display, or tap a number in.
struct BodyView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BodyReading.date, order: .reverse) private var readings: [BodyReading]

    @State private var scanning = false
    @State private var adding: BodyKind?
    @State private var saved: String?
    @State private var isFront = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let tint = Module.body.tint

    private var kindsWithData: [BodyKind] { BodyKind.allCases.filter { k in readings.contains { $0.kind == k } } }

    private func actions(stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button { adding = .weight } label: {
                Label("Weigh In", systemImage: "scalemass.fill")
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(tint, in: Capsule())
                    .foregroundStyle(.white)
            }
            .accessibilityIdentifier("body.weighIn")
            HStack(spacing: 10) {
                Button { scanning = true } label: {
                    Label("Scan", systemImage: "camera.viewfinder")
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 18)
                        .frame(maxWidth: stacked ? .infinity : nil)
                        .background(tint.opacity(0.15), in: Capsule())
                }
                .accessibilityLabel("Scan a reading")
                .accessibilityIdentifier("body.scan")
                Menu {
                    ForEach(BodyKind.allCases) { k in
                        Button(k.title, systemImage: k.symbol) { adding = k }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 18)
                        .frame(maxWidth: stacked ? .infinity : nil)
                        .background(tint.opacity(0.15), in: Capsule())
                }
                .accessibilityIdentifier("body.add")
            }
            // Its full width first; "Weigh In" takes what is left.
            .layoutPriority(1)
        }
    }

    var body: some View {
        let _ = DayClock.shared.now
        let big = dynamicTypeSize.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Group {
                    if big {
                        actions(stacked: true)
                    } else {
                        // Beside each other only while every word is whole.
                        ViewThatFits(in: .horizontal) {
                            actions(stacked: false)
                            actions(stacked: true)
                        }
                    }
                }
                .padding(.top, 4)
                if let saved {
                    Label(saved, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green)
                }
                if kindsWithData.isEmpty {
                    Card {
                        Text("Point the camera at your scale, BP monitor or glucose meter and the numbers are read for you. Or tap Add to type one in.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                SideBySide {
                    ForEach(kindsWithData) { kind in
                        NavigationLink(value: kind) {
                            BodyCard(kind: kind, readings: readings.filter { $0.kind == kind })
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("body.kind.\(kind.rawValue)")
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Body")
        .navigationDestination(for: BodyKind.self) { BodyKindView(kind: $0) }
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .sheet(isPresented: $scanning) {
            PhotoScanSheet(
                title: "Scan a reading",
                hint: "Photograph the device's display straight on, with the numbers sharp and no glare.",
                tint: tint,
                maxPhotos: 1
            ) { jpegs in
                let r = try await ServerAPI.scanBody(jpegs: jpegs)
                let found = BodyLogic.readings(weight: r.weight_kg, systolic: r.systolic, diastolic: r.diastolic, pulse: r.pulse,
                                               glucose: r.glucose_mgdl, spo2: r.spo2, temperature: r.temperature_c)
                guard !r.unreadable, !found.isEmpty else { return false }
                for (k, v, v2) in found { context.insert(BodyReading(kind: k, value: v, value2: v2)) }
                try? context.save()
                saved = "Saved " + found.map { "\($0.0.title.lowercased()) \(BodyLogic.display($0.0, value: $0.1, value2: $0.2))" }
                    .joined(separator: ", ")
                return true
            }
        }
        .sheet(item: $adding) { kind in
            BodyEntrySheet(kind: kind, last: readings.first { $0.kind == kind })
                .presentationDetents([.medium])
        }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !scanning && adding == nil
                ? CommandAction(title: "Add reading") { adding = .weight }
                : nil
        )
    }
}

private struct BodyCard: View {
    let kind: BodyKind
    let readings: [BodyReading]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let _ = DayClock.shared.now
        let last = readings.first, big = typeSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        Card {
            layout {
                IconBadge(symbol: kind.symbol, tint: Module.body.tint, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline).foregroundStyle(.primary).lineLimit(big ? 2 : 1).minimumScaleFactor(0.8)
                    if let last {
                        Text(last.date, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !big { Spacer(minLength: 8) }
                let pts = Array(readings.prefix(20))
                if pts.count >= 2, !big {
                    Chart(pts) { r in
                        LineMark(x: .value("Date", r.date), y: .value("Value", r.value)).interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .foregroundStyle(Module.body.tint)
                    .frame(width: 60, height: 28)
                }
                if let last {
                    VStack(alignment: big ? .leading : .trailing, spacing: 0) {
                        Text(BodyLogic.display(kind, value: last.value, value2: last.value2))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(LabColors.color(BodyLogic.status(kind, value: last.value, value2: last.value2)))
                        Text(kind.unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Quick entry: starts on your last reading, so a small change is a tap or two.
struct BodyEntrySheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let kind: BodyKind
    let last: BodyReading?
    /// The reading being corrected. It is replaced by a new one, so Apple Health swaps it too.
    var editing: BodyReading?
    var onReplace: (BodyReading) -> Void = { _ in }

    @State private var value: Double
    @State private var value2: Double
    @State private var date: Date
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var initial: Snapshot
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(kind: BodyKind, last: BodyReading?, editing: BodyReading? = nil, onReplace: @escaping (BodyReading) -> Void = { _ in }) {
        self.kind = kind
        self.last = last
        self.editing = editing
        self.onReplace = onReplace
        let initialValue = (editing ?? last)?.value ?? kind.start
        let initialValue2 = (editing ?? last)?.value2 ?? 80
        let initialDate = editing?.date ?? Date()
        _value = State(initialValue: initialValue)
        _value2 = State(initialValue: initialValue2)
        _date = State(initialValue: initialDate)
        _initial = State(initialValue: Self.snapshot(value: initialValue, value2: initialValue2, date: initialDate))
    }

    private struct Snapshot: Equatable {
        let value: Double
        let value2: Double
        let minute: DateComponents
    }

    private static func snapshot(value: Double, value2: Double, date: Date) -> Snapshot {
        Snapshot(
            value: (value * 1000).rounded() / 1000,
            value2: (value2 * 1000).rounded() / 1000,
            minute: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        )
    }

    private var currentSnapshot: Snapshot { Self.snapshot(value: value, value2: value2, date: date) }

    private var hasChanges: Bool { currentSnapshot != initial }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    numberRow(kind == .bloodPressure ? "Systolic" : kind.title, value: $value, step: kind.step, autoFocus: true, id: "body.value")
                    if kind == .bloodPressure {
                        numberRow("Diastolic", value: $value2, step: 1, autoFocus: false, id: "body.value2")
                    } else {
                        HStack(spacing: 8) {
                            ForEach(BodyLogic.nudges(for: kind), id: \.self) { delta in
                                Button {
                                    value = BodyLogic.nudged(value, by: delta, kind: kind)
                                } label: {
                                    Text((delta > 0 ? "+" : "−") + WeightFormat.short(abs(delta)))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(delta > 0 ? "Add" : "Subtract") \(WeightFormat.short(abs(delta))) \(kind.unit)")
                                .accessibilityIdentifier("body.nudge.\(delta)")
                            }
                        }
                    }
                    DatePicker("When", selection: $date, in: ...Date())
                } footer: {
                    if let last {
                        Text("Last: \(BodyLogic.display(kind, value: last.value, value2: last.value2)) \(kind.unit), \(last.date.formatted(.relative(presentation: .named)))")
                    }
                }
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                    .fontWeight(.semibold)
                    .disabled(value <= 0 || (kind == .bloodPressure && value2 <= 0))
                    .shortcut(.save, when: !confirmDiscard)
                    .accessibilityIdentifier("body.save")
                }
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        if editing != nil, !hasChanges { return dismiss() }
        let new = BodyReading(kind: kind, value: value, value2: kind == .bloodPressure ? value2 : nil, date: date)
        let old = context.still(editing)
        if let old { context.delete(old) }
        context.insert(new)
        try? context.save()
        if editing != nil { onReplace(new) }
        dismiss()
    }

    private func numberRow(_ title: String, value: Binding<Double>, step: Double, autoFocus: Bool, id: String) -> some View {
        let field = NumberField("0", value: value, decimals: kind.step < 1 ? 1 : 0, autoFocus: autoFocus, selectAllOnFocus: true)
            .multilineTextAlignment(.trailing)
            .font(.title3.monospacedDigit().weight(.semibold))
            .frame(width: 90)
            .accessibilityIdentifier(id)
        // Never below zero.
        let stepper = Stepper("", value: value, in: 0...100_000, step: step).labelsHidden()
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // At the biggest text sizes the name gets its own line.
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                    HStack {
                        field
                        Text(kind.unit).foregroundStyle(.secondary)
                        Spacer()
                        stepper
                    }
                }
            } else {
                HStack {
                    Text(title)
                    Spacer()
                    field
                    Text(kind.unit).foregroundStyle(.secondary)
                    stepper
                }
            }
        }
    }
}

/// One measure over time, with its history (swipe to delete a mistake).
struct BodyKindView: View {
    @Environment(\.modelContext) private var context
    let kind: BodyKind
    @Query(sort: \BodyReading.date, order: .reverse) private var all: [BodyReading]
    @State private var adding = false
    @State private var isFront = false

    private var rows: [BodyReading] { all.filter { $0.kind == kind } }

    var body: some View {
        List {
            if rows.count >= 2 {
                Section {
                    Chart(rows) { r in
                        LineMark(x: .value("Date", r.date), y: .value(kind.title, r.value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(by: .value("Series", kind == .bloodPressure ? "Systolic" : kind.title))
                        if let d = r.value2 {
                            LineMark(x: .value("Date", r.date), y: .value(kind.title, d))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(by: .value("Series", "Diastolic"))
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartLegend(kind == .bloodPressure ? .visible : .hidden)
                    .frame(height: 200)
                    .padding(.vertical, 6)
                }
            }
            Section("History") {
                ForEach(rows) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.date, format: .dateTime.day().month(.abbreviated).hour().minute())
                            if r.note == BodyLogic.healthNote {
                                Text(r.note).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(BodyLogic.display(kind, value: r.value, value2: r.value2)) \(kind.unit)")
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(LabColors.color(BodyLogic.status(kind, value: r.value, value2: r.value2)))
                    }
                    // A long swipe doesn't delete: a reading can't be put back.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            context.delete(r)
                            try? context.save()
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $adding) {
            BodyEntrySheet(kind: kind, last: rows.first).presentationDetents([.medium])
        }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding
                ? CommandAction(title: "Add \(kind.title.lowercased())") { adding = true }
                : nil
        )
    }
}
