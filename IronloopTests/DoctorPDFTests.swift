import PDFKit
import XCTest
@testable import Ironloop

/// Draws the PDF, so its pages end up among the screenshots to look at.
final class DoctorPDFTests: XCTestCase {
    @MainActor
    func testPDFFillsPagesWithoutBlankOnes() throws {
        var s = DoctorSummary(name: "Sample Person", made: Date(timeIntervalSince1970: 1_797_000_000))
        s.sections = [
            .init(title: "About", rows: [.init(name: "Allergies", detail: "Penicillin"), .init(name: "Conditions", detail: "Mild asthma")]),
            .init(title: "Medicines now", rows: [.init(name: "Vitamin D3", detail: "1000 IU · 9:00 AM · after breakfast · marked taken 26 of 30 doses in 30 days")]),
            .init(title: "Lab results, latest of each", rows: (1...30).map { .init(name: "Test \($0)", detail: "5.9 % (range under 5.7) on 23 Nov 2026", flagged: $0 < 4) }),
        ]
        let doc = try XCTUnwrap(PDFDocument(data: SummaryPDF(summary: s, questions: "Is the inhaler still needed?\nWhen should I repeat the blood test?").render()))
        XCTAssertEqual(doc.pageCount, 2)
        for n in 0..<doc.pageCount {
            let page = try XCTUnwrap(doc.page(at: n))
            XCTAssertGreaterThan((page.string ?? "").count, 40, "page \(n + 1) is blank")
            let shot = XCTAttachment(image: page.thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox))
            shot.name = "62c-doctor-pdf-\(n + 1)"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }
}
