import CoreTransferable
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// One page to show or send a doctor: conditions, medicines, recent readings and labs. Made on the
/// phone; nothing leaves it until you share the PDF.
struct DoctorSummaryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("doctor.questions") private var questions = ""
    @State private var summary: DoctorSummary?

    private let tint = Module.health.tint

    var body: some View {
        Form {
            Section {
                TextField("What do you want to ask?", text: $questions, axis: .vertical)
                    .lineLimit(2...8)
                    .accessibilityIdentifier("doctor.questions")
            } header: {
                Text("For this visit")
            } footer: {
                Text("Goes at the top of the PDF.")
            }
            if let summary {
                ForEach(summary.sections) { s in
                    Section(s.title) {
                        ForEach(s.rows, id: \.self) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(r.name).fontWeight(.medium)
                                    if r.flagged {
                                        Image(systemName: "exclamationmark.circle.fill").font(.footnote).foregroundStyle(.orange).accessibilityLabel("Outside the range")
                                    }
                                }
                                if !r.detail.isEmpty { Text(r.detail).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                if summary.sections.isEmpty {
                    Section { Text("Nothing to summarise yet. Medicines, readings, lab reports and your Emergency card fill this in.").foregroundStyle(.secondary) }
                }
            }
        }
        .tint(tint)
        .navigationTitle("For the doctor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let summary {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: SummaryPDF(summary: summary, questions: questions.trimmingCharacters(in: .whitespacesAndNewlines)),
                              preview: SharePreview("Health summary"))
                        .accessibilityIdentifier("doctor.share")
                }
            }
        }
        .onAppear { summary = Self.build(context) }
    }

    static func build(_ context: ModelContext, now: Date = .now) -> DoctorSummary {
        func all<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }
        var out = DoctorSummary(made: now)

        let card = EmergencyInfo.merged(all(FetchDescriptor<EmergencyInfo>()))
        if let card {
            out.name = card.fullName
            let rows = [("Allergies", card.allergies), ("Conditions", card.conditions), ("Blood group", card.bloodGroup)]
                .filter { !$0.1.isEmpty }.map { DoctorSummary.Row(name: $0.0, detail: $0.1) }
            if !rows.isEmpty { out.sections.append(.init(title: "About", rows: rows)) }
        }

        let cal = Calendar.current
        let days = 30
        let from = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now)) ?? now
        let logs = DoseLog.standing(all(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from })), all(FetchDescriptor<DoseUndo>()))
        let meds = all(FetchDescriptor<Medication>(sortBy: [SortDescriptor(\.name)]))
        // A course that has run its length counts as stopped even before the app has closed it.
        func isCurrent(_ m: Medication) -> Bool { m.isActive && !MedLogic.courseEnded(end: m.endDate, now: now) }
        let current = meds.filter(isCurrent).map { m -> DoctorSummary.Row in
            var parts = [m.dose, m.times.sorted().map(MedLogic.timeLabel(minutes:)).joined(separator: ", ")].filter { !$0.isEmpty }
            if !m.weekdays.isEmpty { parts.append("on " + m.weekdays.sorted().map { cal.shortWeekdaySymbols[max(0, min(6, $0 - 1))] }.joined(separator: ", ")) }
            if !m.instructions.isEmpty { parts.append(m.instructions.lowercased()) }
            let doses = (0..<days).compactMap { cal.date(byAdding: .day, value: $0, to: from) }
                .flatMap { m.schedule.doses(on: $0) }
                .filter { $0 >= m.createdAt.addingTimeInterval(-60) }
                .map { t in (scheduled: t, taken: logs.contains { $0.medicationID == m.id && $0.scheduledFor == t && $0.takenAt != nil }) }
            if let t = DoctorSummaryLogic.taken(doses, days: days, now: now) { parts.append(t) }
            return .init(name: m.name, detail: parts.joined(separator: " · "))
        }
        if !current.isEmpty { out.sections.append(.init(title: "Medicines now", rows: current)) }
        let half = now.addingTimeInterval(-180 * 86400)
        let stopped = meds.filter { !isCurrent($0) && ($0.endDate ?? $0.createdAt) >= half }
            .map { DoctorSummary.Row(name: $0.name, detail: [$0.dose, $0.endDate.map { "until \(DoctorSummaryLogic.day($0))" } ?? "stopped"].filter { !$0.isEmpty }.joined(separator: " · ")) }
        if !stopped.isEmpty { out.sections.append(.init(title: "Stopped in the last 6 months", rows: stopped)) }

        let body = DoctorSummaryLogic.body(all(FetchDescriptor<BodyReading>()).map { .init(kind: $0.kind, date: $0.date, value: $0.value, value2: $0.value2) }, days: 90, now: now)
        if !body.isEmpty { out.sections.append(.init(title: "Readings, last 90 days", rows: body)) }

        let labs = DoctorSummaryLogic.labs(all(FetchDescriptor<LabResult>()).map {
            .init(key: $0.key, name: $0.name, date: $0.date, value: $0.value, text: $0.text, unit: $0.unit, low: $0.low, high: $0.high, flag: $0.flag)
        })
        if !labs.isEmpty { out.sections.append(.init(title: "Lab results, latest of each", rows: labs)) }
        let written = all(FetchDescriptor<LabReport>(sortBy: [SortDescriptor(\.date, order: .reverse)]))
            .filter { !$0.remarks.isEmpty }.prefix(5)
            .map { DoctorSummary.Row(name: [$0.lab, DoctorSummaryLogic.day($0.date)].filter { !$0.isEmpty }.joined(separator: ", "), detail: $0.remarks) }
        if !written.isEmpty { out.sections.append(.init(title: "Written in the latest reports", rows: Array(written))) }
        return out
    }
}

/// The PDF, drawn only when you actually share it.
struct SummaryPDF: Transferable {
    let summary: DoctorSummary
    let questions: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { doc in await doc.render() }
            .suggestedFileName("Health summary.pdf")
    }

    @MainActor
    func render() -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)  // A4
        let area = page.insetBy(dx: 48, dy: 52)
        let storage = NSTextStorage(attributedString: text())
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var containers: [NSTextContainer] = []
        while containers.count < 100 {
            let c = NSTextContainer(size: area.size)
            c.lineFragmentPadding = 0
            layout.addTextContainer(c)
            layout.ensureLayout(for: c)
            let glyphs = layout.glyphRange(for: c)
            guard glyphs.length > 0 else { break }
            containers.append(c)
            if NSMaxRange(glyphs) >= layout.numberOfGlyphs { break }
        }

        return UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            for (n, c) in containers.enumerated() {
                ctx.beginPage()
                let glyphs = layout.glyphRange(for: c)
                layout.drawBackground(forGlyphRange: glyphs, at: area.origin)
                layout.drawGlyphs(forGlyphRange: glyphs, at: area.origin)
                let foot = NSAttributedString(string: "Page \(n + 1) of \(containers.count)", attributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray])
                foot.draw(at: CGPoint(x: area.minX, y: page.maxY - 34))
            }
        }
    }

    private func text() -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular, _ color: UIColor = .black, before: CGFloat = 0, after: CGFloat = 2) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = after
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p]))
        }
        add(summary.name.isEmpty ? "Health summary" : "Health summary: \(summary.name)", 20, .bold)
        add("Made \(DoctorSummaryLogic.day(summary.made)) from the patient's own records.", 10, .regular, .darkGray, after: 6)
        if !questions.isEmpty {
            add("Questions for this visit", 13, .bold, before: 10, after: 4)
            add(questions, 11)
        }
        for s in summary.sections {
            add(s.title, 13, .bold, before: 14, after: 4)
            for r in s.rows {
                add(r.flagged ? "\(r.name)  (outside range)" : r.name, 11, .semibold, before: 2, after: 0)
                if !r.detail.isEmpty { add(r.detail, 10.5, .regular, .darkGray, after: 3) }
            }
        }
        // The last line break would start an empty page when the text just fills one.
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }
}
