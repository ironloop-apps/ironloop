import SwiftData
import SwiftUI

/// One sentence and what it became, as a section on top of the Capture list. Each thing has its own
/// line in its module's colour, already logged; Undo is beside it and a tap opens it in its own form.
struct SayCard: View {
    let saying: Saying
    let close: () -> Void
    let open: (SayRow) -> Void

    private var engine: SayEngine { .shared }

    var body: some View {
        let _ = DayClock.shared.now
        Section {
            switch saying.phase {
            case .reading: reading
            case .waiting: waiting
            case .done:
                if saying.rows.filter(\.isHeldBack).count > 1 { logAll }
                ForEach(saying.rows) { row in
                    // Its days are put into words now, not when it was worked out.
                    SayRowView(row: row.shown(now: DayClock.shared.now), kept: row, card: saying.id) { open(row) }
                }
                if saying.noteID != nil {
                    Button("Read it again", systemImage: "arrow.clockwise") { engine.tryAgain(saying.id) }
                        .font(.subheadline)
                        .accessibilityIdentifier("say.again")
                }
            }
        } header: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("“\(saying.text)”").lineLimit(3)
                    if let said = SayText.said(saying, now: DayClock.shared.now) {
                        Text(said).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation { close() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        // The header keeps its height; only the tap area grows.
                        .padding(-10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(saying.phase == .done ? "Put the card away" : "Cancel")
                .accessibilityIdentifier("say.close")
            }
            .font(.footnote)
            .textCase(nil)
        }
    }

    private var reading: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text("Working out what to log")
                CarryOnNote()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("say.reading")
        // Where the list scrolls to when it is sent.
        .id(saying.id)
    }

    /// Kept, and plainly not logged yet.
    private var waiting: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not logged yet").fontWeight(.medium)
                    Text(saying.busy == true ? "The assistant is busy. It's tried again by itself." : "No connection to your server. It's sent by itself when there is one.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: saying.busy == true ? "hourglass" : "wifi.slash").foregroundStyle(.orange)
            }
            HStack(spacing: 10) {
                Button("Try now") { Task { await engine.sendWaiting() } }
                    .accessibilityIdentifier("say.now")
                Button("Keep as a note") { withAnimation { engine.keepAsNote(saying.id) } }
                    .accessibilityIdentifier("say.note")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 2)
    }

    private var logAll: some View {
        Button("Log all of it", systemImage: "checkmark") { withAnimation { engine.logAll(saying.id) } }
            .fontWeight(.semibold)
            .accessibilityIdentifier("say.logAll")
    }
}

private struct SayRowView: View {
    let row: SayRow
    /// The same as it is on file.
    let kept: SayRow
    let card: UUID
    let open: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    private var engine: SayEngine { .shared }

    private var module: Module? { Module(rawValue: row.area) }
    private var tint: Color { module?.tint ?? .pink }
    private var symbol: String {
        if let module { return module.symbol }
        switch row.action {
        case .shopping?, .gotIt?: return "cart.fill"
        case .note(_, _, .some)?: return "bell.fill"
        default: return row.detail.contains("shopping") ? "cart.fill" : "tray.fill"
        }
    }

    /// Undone or turned down: still readable, plainly not in the log.
    private var faded: Bool { [.undone, .left, .nothing, .failed].contains(row.state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: symbol, tint: faded ? .secondary : tint, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(faded ? Color.secondary : Color.primary)
                                .strikethrough(row.state == .undone)
                                .lineLimit(2)
                            detail.font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(row.state == .logged ? "Opens it to correct" : "")
                .accessibilityIdentifier("say.row.\(row.area)")
                if !typeSize.isAccessibilitySize { trailing }
            }
            // At the biggest text sizes the button gets its own line.
            if typeSize.isAccessibilitySize { trailing.padding(.leading, 46) }
            if row.state == .asking { question }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var detail: some View {
        switch row.state {
        case .asking: Text("Not logged yet").foregroundStyle(.orange)
        case .undone: Text("Undone")
        case .failed: Text(row.detail).foregroundStyle(.red)
        default:
            if case .meal(let id)? = row.ref { MealNumbers(id: id, detail: row.detail) } else { Text(row.detail) }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch row.state {
        case .logged:
            small("Undo", "say.undo.\(row.area)") { engine.undo(row.id, in: card) }
        case .undone where row.action != nil:
            small("Put back", "say.redo.\(row.area)") { engine.putBack(row.id, in: card) }
        default:
            EmptyView()
        }
    }

    private func small(_ title: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(title) { withAnimation { act() } }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(tint)
            .accessibilityLabel("\(title) \(row.title)")
            .accessibilityIdentifier(id)
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.question).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            // Side by side when they fit, one under the other when they don't.
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize { HStack(spacing: 8) { choices } }
                VStack(alignment: .leading, spacing: 8) { choices }
            }
        }
        .padding(.leading, 46)
    }

    @ViewBuilder
    private var choices: some View {
        ForEach(Array(row.choices.enumerated()), id: \.offset) { i, choice in
            Button(choice.title) { withAnimation { engine.choose(kept.choices[i], row: row.id, in: card) } }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("say.choice.\(row.area).\(i)")
        }
        .fontWeight(.semibold)
        .buttonBorderShape(.capsule)
        .tint(tint)
        Button("Don't log") { withAnimation { engine.leave(row.id, in: card) } }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.secondary)
            .accessibilityIdentifier("say.leave.\(row.area)")
    }
}

/// A meal's line follows its estimate, which comes a little later.
private struct MealNumbers: View {
    let id: UUID
    let detail: String
    @Query private var meals: [Meal]

    init(id: UUID, detail: String) {
        self.id = id
        self.detail = detail
        _meals = Query(filter: #Predicate<Meal> { $0.id == id })
    }

    var body: some View {
        let line = meals.first.map { MealLogic.line($0.nutrition) } ?? ""
        let more = !line.isEmpty ? line : MealEstimator.shared.working.contains(id) ? "estimating" : ""
        Text([detail, more].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

/// What a tap on a row opens: the form of the module it went to. What the sheet needs is noted here:
/// the record itself can be deleted while the sheet is still sliding away.
struct SayForm: Identifiable {
    enum Kind {
        case meal(Meal)
        case body(BodyReading, BodyKind, card: UUID, row: UUID)
        case countdown(Countdown)
        case stock(CabinetItem, CabinetKind)
        case med(Medication)
    }

    let id = UUID()
    let kind: Kind
}

struct SayFormView: View {
    @Environment(\.dismiss) private var dismiss
    let form: SayForm

    var body: some View {
        switch form.kind {
        case .meal(let meal):
            NavigationStack {
                MealView(meal: meal)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                                .fontWeight(.semibold)
                                .keyboardShortcut(.save)
                                .accessibilityIdentifier("say.form.done")
                        }
                    }
            }
        case .body(let reading, let kind, let card, let row):
            BodyEntrySheet(kind: kind, last: nil, editing: reading) { new in
                SayEngine.shared.replaceRef(row, in: card, with: .body(new.id),
                                            detail: "\(BodyLogic.display(kind, value: new.value, value2: new.value2)) \(kind.unit) · \(SayText.mark(new.date, .later))")
            }
            .presentationDetents([.medium])
        case .countdown(let item): CountdownEditView(item: item)
        case .stock(let item, let kind): CabinetEditView(kind: kind, item: item)
        case .med(let med): MedEditView(med: med)
        }
    }
}
