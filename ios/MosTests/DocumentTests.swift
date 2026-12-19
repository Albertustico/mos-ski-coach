import MosCore
import PDFKit
import XCTest
@testable import Mos

@MainActor
final class DocumentTests: XCTestCase {
    private func page(_ lines: [String]) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 2
        return UIGraphicsImageRenderer(size: CGSize(width: 800, height: 1000), format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 800, height: 1000))
            for (i, l) in lines.enumerated() { (l as NSString).draw(at: CGPoint(x: 50, y: 60 + CGFloat(i) * 70), withAttributes: [.font: UIFont.systemFont(ofSize: 34), .foregroundColor: UIColor.black]) }
        }
    }
    /// Printed text only. Handwriting has to be tested with a real notebook.
    func testTextRecognitionReadsAPrintedPage() async throws {
        let t = try await OCR.text([page(["Mathe S. 42 Nr. 3", "Deutsch Aufsatz schreiben"])])
        XCTAssertTrue(t.contains("Mathe"), t); XCTAssertTrue(t.contains("42"), t); XCTAssertTrue(t.contains("Aufsatz"), t)
    }
    func testPdfWithTwoPages() throws {
        let d = PDFMaker.make([page(["Eins"]), page(["Zwei"])])
        XCTAssertEqual(PDFText.pages(d).count, 2)
        XCTAssertEqual(PDFMaker.images(try XCTUnwrap(PDFDocument(data: d))).count, 2)
    }
    func testMissingNetworkIsReported() async {
        do { _ = try await Net.shared.get(URL(string: "https://mos.invalid/x")!, cache: "test-none", maxAge: 0); XCTFail("no error") } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }
    func testOldTermsAreKeptForComparison() {
        defer { TermsRecord.clear() }
        TermsRecord.merged(url: "https://example.com/agb", title: "AGB", text: "Alt. Stand: Mai 2026").save()
        let r = TermsRecord.merged(url: "https://example.com/agb", title: "AGB", text: "Neu. Stand: Juni 2026")
        XCTAssertEqual(r.old, "Alt. Stand: Mai 2026"); XCTAssertEqual(r.version, "Stand: Juni 2026")
    }
}
