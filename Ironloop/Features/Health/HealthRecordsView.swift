import Charts
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Lab reports: scan or import one, and every test becomes a trend you can follow across labs.
struct HealthRecordsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \LabReport.date, order: .reverse) private var reports: [LabReport]
    @Query(sort: \LabResult.date) private var results: [LabResult]

    @State private var scanning = false
    @State private var importing = false
    @State private var pdfPages: [UIImage] = []
    @State private var opened: LabReport?
    @State private var problem: String?
    @State private var progress: String?
    /// Parts already read, so trying again after a hiccup only reads the rest.
    @State private var partsRead: [[Data]: ServerAPI.LabScan] = [:]
    @State private var search = ""
    @State private var searching = false

    private let tint = Module.health.tint

    /// Latest result per test, most recent report first.
    private var latest: [LabResult] {
        var seen: [String: LabResult] = [:]
        for r in results {
            let k = r.key.lowercased()
            if let old = seen[k], old.date > r.date { continue }
            seen[k] = r
        }
        return seen.values.sorted { ($0.section, $0.key) < ($1.section, $1.key) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if search.trimmingCharacters(in: .whitespaces).isEmpty { everything } else { found }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .searchable(text: $search, isPresented: $searching, prompt: "Test, lab or finding")
        .searchKeyboardStaysDown()
        .navigationTitle("Health records")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .sheet(isPresented: $scanning, onDismiss: { pdfPages = []; partsRead = [:]; progress = nil }) {
            PhotoScanSheet(
                title: "Scan a report",
                hint: "Photograph each page that has results. Flat, well lit and the whole page in frame works best. A long report takes a few minutes. Up to 4 pages can finish if you leave Ironloop; keep it open for longer reports (parts already read are kept).",
                tint: tint,
                maxPhotos: LabLogic.maxPages,
                maxSide: 2200,
                initial: pdfPages,
                progress: progress,
                carryOnLimit: LabLogic.pagesPerPart
            ) { jpegs in
                guard let r = try await readAll(jpegs) else { return false }
                opened = save(r, pages: jpegs)
                return true
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            guard case let .success(url) = result else { return }
            let (pages, total) = Self.render(pdf: url, maxPages: LabLogic.maxPages)
            if pages.isEmpty {
                problem = "Couldn't open that PDF."
            } else {
                problem = total > pages.count ? "That PDF has \(total) pages. Only the first \(pages.count) are read." : nil
                pdfPages = pages
                scanning = true
            }
        }
        .navigationDestination(item: $opened) { report in
            LabReportView(report: report)
        }
    }

    /// Tests by the name they go by or the one a lab printed, and reports by lab, date or what is written in them.
    @ViewBuilder
    private var found: some View {
        let keys = Set(results.filter { TextFind.matches(search, in: [$0.key, $0.name, $0.section]) }.map { $0.key.lowercased() })
        let tests = latest.filter { keys.contains($0.key.lowercased()) }
        let papers = reports.filter { TextFind.matches(search, in: [$0.lab, $0.remarks, $0.date.formatted(.dateTime.day().month(.wide).year())]) }
        if !tests.isEmpty { section("Tests", rows: tests) }
        if !papers.isEmpty { reportList(papers) }
        if tests.isEmpty, papers.isEmpty { ContentUnavailableView.search(text: search).padding(.top, 40) }
    }

    @ViewBuilder
    private var everything: some View {
        addCard
        NavigationLink { DoctorSummaryView() } label: {
            Card {
                HStack(spacing: 14) {
                    IconBadge(symbol: "stethoscope", tint: tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Summary for the doctor").font(.headline).foregroundStyle(.primary)
                        Text("Medicines, readings and labs as a PDF").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("health.doctor")
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
        }
        if reports.isEmpty {
            Card {
                Text("Scan a lab report and every test becomes a trend here, matched across labs. Out-of-range results are pulled to the top.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else {
            let flagged = latest.filter { $0.flag == .high || $0.flag == .low }
            let normal = latest.filter { $0.flag != .high && $0.flag != .low }
            SideBySide {
                if !flagged.isEmpty { section("Outside the range", rows: flagged) }
                if !normal.isEmpty { section("All tests", rows: normal) }
                reportList(reports)
            }
        }
    }

    private var addCard: some View {
        HStack(spacing: 12) {
            Button { pdfPages = []; problem = nil; scanning = true } label: {
                Label("Scan a report", systemImage: "doc.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(tint, in: Capsule())
                    .foregroundStyle(.white)
            }
            .accessibilityIdentifier("health.scan")
            Button { importing = true } label: {
                Label("PDF", systemImage: "doc.fill")
                    .font(.headline)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 20)
                    .background(tint.opacity(0.15), in: Capsule())
            }
            .accessibilityIdentifier("health.pdf")
        }
        .padding(.top, 4)
    }

    private func section(_ title: String, rows: [LabResult]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        NavigationLink { LabTestView(key: r.key) } label: {
                            LabRow(result: r, history: history(r.key))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("health.test.\(r.key)")
                        if i < rows.count - 1 { Divider().padding(.leading, 14) }
                    }
                }
            }
        }
    }

    private func reportList(_ reports: [LabReport]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reports").font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(reports.enumerated()), id: \.element.id) { i, rep in
                        NavigationLink { LabReportView(report: rep) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rep.date, format: .dateTime.day().month(.abbreviated).year()).font(.body.weight(.medium))
                                    let n = results.filter { $0.reportID == rep.id }.count
                                    Text([rep.lab, n == 0 ? "" : "\(n) test\(n == 1 ? "" : "s")"].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if UndatedReports.shared.ids.contains(rep.id) {
                                        Text("Check the date").font(.footnote.weight(.semibold)).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("health.report.\(i)")
                        if i < reports.count - 1 { Divider().padding(.leading, 12) }
                    }
                }
            }
        }
    }

    private func history(_ key: String) -> [LabLogic.Point] {
        results.filter { LabLogic.sameKey($0.key, key) }.compactMap { r in r.value.map { LabLogic.Point(date: r.date, value: $0) } }
    }

    private func readAll(_ jpegs: [Data]) async throws -> ServerAPI.LabScan? {
        let parts = LabLogic.parts(jpegs)
        var scans: [ServerAPI.LabScan] = []
        for (i, part) in parts.enumerated() {
            if parts.count > 1 {
                let first = i * LabLogic.pagesPerPart + 1
                progress = "Reading pages \(first)–\(first + part.count - 1) of \(jpegs.count)…"
            }
            if let done = partsRead[part] { scans.append(done); continue }
            let scan = try await ServerAPI.scanLab(jpegs: part)
            partsRead[part] = scan
            scans.append(scan)
        }
        return LabLogic.joined(scans)
    }

    private func save(_ r: ServerAPI.LabScan, pages: [Data]) -> LabReport {
        // A date still to come was misread just the same.
        let read = LabLogic.date(r.date).flatMap { $0 > .now.addingTimeInterval(86400) ? nil : $0 }
        let date = read ?? .now
        let report = LabReport(date: date, lab: r.lab.trimmingCharacters(in: .whitespaces))
        if read == nil { UndatedReports.shared.add(report.id) }
        report.pages = pages
        report.remarks = r.remarks ?? ""
        context.insert(report)
        for t in r.tests where !(t.value == nil && t.text.isEmpty) {
            let res = LabResult(reportID: report.id, date: date, key: LabLogic.normalisedKey(t.key, name: t.name), name: t.name)
            res.value = t.value
            res.text = t.text
            res.unit = t.unit
            res.low = t.low
            res.high = t.high
            res.flagRaw = t.flag
            res.section = t.section
            context.insert(res)
        }
        try? context.save()
        return report
    }

    /// Renders up to `maxPages` PDF pages as images for reading.
    static func render(pdf url: URL, maxPages: Int) -> (pages: [UIImage], total: Int) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let doc = PDFDocument(url: url) else { return ([], 0) }
        let pages = (0..<min(doc.pageCount, maxPages)).compactMap { i -> UIImage? in
            guard let page = doc.page(at: i) else { return nil }
            let box = page.bounds(for: .mediaBox)
            let scale = 2200 / max(box.width, box.height)
            return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox).compact(maxSide: 2200)
        }
        return (pages, doc.pageCount)
    }
}

/// One test: name, latest value coloured by range, and a small trend.
private struct LabRow: View {
    let result: LabResult
    let history: [LabLogic.Point]

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(result.key).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if history.count >= 2 {
                Chart(history, id: \.date) { p in
                    LineMark(x: .value("Date", p.date), y: .value("Value", p.value))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Date", p.date), y: .value("Value", p.value)).symbolSize(12)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .foregroundStyle(LabColors.color(result.flag))
                .frame(width: 56, height: 26)
            }
            Text(valueText)
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(LabColors.color(result.flag))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private var valueText: String {
        if let v = result.value { return LabLogic.format(v) + (result.unit.isEmpty ? "" : " " + result.unit) }
        return result.text
    }

    /// The range is what matters at a glance; dates are on the test's own page.
    private var subtitle: String {
        let range = LabLogic.range(low: result.low, high: result.high)
        if range.isEmpty, result.value != nil, !result.text.isEmpty { return result.text }
        if range.isEmpty { return result.date.formatted(.dateTime.month(.abbreviated).year()) }
        return "Range " + range + (result.unit.isEmpty ? "" : " " + result.unit)
    }
}

enum LabColors {
    static func color(_ f: LabFlag) -> Color {
        switch f {
        case .high, .low: .orange
        case .normal: .green
        case .none: .primary
        }
    }

    static func word(_ f: LabFlag) -> String {
        switch f {
        case .high: "High"
        case .low: "Low"
        case .normal: "In range"
        case .none: ""
        }
    }
}

/// Every reading of one test over time, with its reference range shaded.
struct LabTestView: View {
    let key: String
    @Query(sort: \LabResult.date, order: .reverse) private var all: [LabResult]
    @Query private var reports: [LabReport]

    private var rows: [LabResult] { all.filter { LabLogic.sameKey($0.key, key) } }
    private var points: [LabLogic.Point] { rows.compactMap { r in r.value.map { LabLogic.Point(date: r.date, value: $0) } } }

    var body: some View {
        List {
            if let latest = rows.first {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(latest.value.map(LabLogic.format) ?? latest.text)
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                                .foregroundStyle(LabColors.color(latest.flag))
                            Text(latest.unit).font(.title3).foregroundStyle(.secondary)
                            Spacer()
                            Text(LabColors.word(latest.flag)).font(.subheadline.weight(.semibold)).foregroundStyle(LabColors.color(latest.flag))
                        }
                        if latest.value != nil, !latest.text.isEmpty { Text(latest.text).font(.subheadline) }
                        if let change = LabLogic.change(points, unit: latest.unit) {
                            Text(change).font(.subheadline).foregroundStyle(.secondary)
                        }
                        let range = LabLogic.range(low: latest.low, high: latest.high)
                        if !range.isEmpty {
                            Text("Reference range \(range) \(latest.unit)").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if points.count >= 2 {
                        Chart {
                            if let band = LabLogic.band(low: latest.low, high: latest.high, values: points.map(\.value)) {
                                RectangleMark(yStart: .value("Low", band.lowerBound), yEnd: .value("High", band.upperBound))
                                    .foregroundStyle(.green.opacity(0.12))
                            }
                            ForEach(points, id: \.date) { p in
                                LineMark(x: .value("Date", p.date), y: .value("Value", p.value))
                                    .interpolationMethod(.monotone)
                                PointMark(x: .value("Date", p.date), y: .value("Value", p.value))
                            }
                        }
                        .foregroundStyle(Module.health.tint)
                        .frame(height: 200)
                        .padding(.vertical, 6)
                    }
                }
            }
            Section("History") {
                ForEach(rows) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.date, format: .dateTime.day().month(.abbreviated).year())
                            let lab = reports.first { $0.id == r.reportID }?.lab ?? ""
                            if !lab.isEmpty { Text(lab).font(.footnote).foregroundStyle(.secondary) }
                            if r.value != nil, !r.text.isEmpty { Text(r.text).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text((r.value.map(LabLogic.format) ?? r.text) + (r.unit.isEmpty ? "" : " " + r.unit))
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(LabColors.color(r.flag))
                    }
                }
            }
            if let name = rows.first?.name, name != key {
                Section {} footer: { Text("Printed as \u{201C}\(name)\u{201D}.") }
            }
        }
        .navigationTitle(key)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Reports whose sample date couldn't be read. They say today until you set it, and the trends and
/// the doctor's summary go by that date, so they keep asking.
@MainActor
@Observable
final class UndatedReports {
    static let shared = UndatedReports()
    private static let key = "health.undated"

    private(set) var ids: Set<UUID>

    private init() { ids = Set((UserDefaults.standard.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:))) }

    func add(_ id: UUID) {
        ids.insert(id)
        save()
    }

    func remove(_ id: UUID) {
        guard ids.remove(id) != nil else { return }
        save()
    }

    private func save() { UserDefaults.standard.set(ids.map(\.uuidString), forKey: Self.key) }
}

/// One report: its results by panel, its date (fixable), and the original pages.
struct LabReportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var report: LabReport
    @Query private var all: [LabResult]
    @State private var confirmDelete = false
    @State private var page: PageRef?
    /// Small versions of the pages, made once: decoding thirty photos on every key press is slow.
    @State private var thumbs: [UIImage?] = []

    private struct PageRef: Identifiable { let id: Int }

    private var rows: [LabResult] { all.filter { $0.reportID == report.id } }
    private var sections: [String] { Array(Set(rows.map(\.section))).sorted() }

    var body: some View {
        List {
            Section {
                if UndatedReports.shared.ids.contains(report.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("The date on this report couldn't be read, so it says today. Set the day the sample was taken.", systemImage: "calendar.badge.exclamationmark")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                        Button("The date is right") { UndatedReports.shared.remove(report.id) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    }
                }
                DatePicker("Sample date", selection: $report.date, displayedComponents: .date)
                TextField("Lab", text: $report.lab)
            }
            ForEach(sections, id: \.self) { s in
                Section(s.isEmpty ? "Results" : s) {
                    ForEach(rows.filter { $0.section == s }) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name)
                                let range = LabLogic.range(low: r.low, high: r.high)
                                if !range.isEmpty { Text("range \(range)").font(.caption).foregroundStyle(.secondary) }
                                // "10.5 cm" and "4 mm calculus in lower pole": the words matter as much as the number.
                                if r.value != nil, !r.text.isEmpty { Text(r.text).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text((r.value.map(LabLogic.format) ?? r.text) + (r.unit.isEmpty ? "" : " " + r.unit))
                                .font(.body.monospacedDigit().weight(.semibold))
                                .foregroundStyle(LabColors.color(r.flag))
                        }
                    }
                }
            }
            if !report.remarks.isEmpty {
                Section("Written in the report") {
                    Text(report.remarks).textSelection(.enabled).accessibilityIdentifier("health.remarks")
                }
            }
            if !thumbs.isEmpty {
                Section("Pages") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(thumbs.indices, id: \.self) { i in
                                if let img = thumbs[i] {
                                    Button { page = PageRef(id: i) } label: {
                                        Image(uiImage: img).resizable().scaledToFill()
                                            .frame(width: 90, height: 120)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Page \(i + 1), open full screen")
                                    .accessibilityIdentifier("health.page.\(i)")
                                }
                            }
                        }
                    }
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }
            }
            Section {
                Button("Delete report", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete this report?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) {
                            for r in rows { context.delete(r) }
                            UndatedReports.shared.remove(report.id)
                            context.delete(report)
                            try? context.save()
                            dismiss()
                        }
                    } message: {
                        Text("Its results leave your trends too.")
                    }
            }
        }
        .navigationTitle(report.lab.isEmpty ? "Report" : report.lab)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: report.date) { _, d in
            // The results follow the report's date, so trends stay right.
            for r in rows { r.date = d }
            UndatedReports.shared.remove(report.id)
            try? context.save()
        }
        .task(id: report.id) {
            let data = report.pagesData
            thumbs = await Task.detached(priority: .userInitiated) {
                ((try? PropertyListDecoder().decode([Data].self, from: data)) ?? []).map { UIImage(data: $0)?.compact(maxSide: 480) }
            }.value
        }
        .fullScreenCover(item: $page) { ref in
            let pages = report.pages
            PageViewer(title: "Page", count: pages.count, start: ref.id, shareName: "Lab report") { pages.indices.contains($0) ? pages[$0] : nil }
        }
    }
}
