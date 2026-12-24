import XCTest
@testable import MosMapCore

final class KeptFileTests: XCTestCase {
    private func file() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)")
        try Data([1]).write(to: url)
        return url
    }

    func testAFileIsReusedOnlyForTheSameInputsAndWhileItExists() throws {
        let url = try file()
        let kept = KeptFile(url, made: "video a, run 1, revision 1")
        XCTAssertTrue(kept.holds("video a, run 1, revision 1"))
        XCTAssertFalse(kept.holds("video a, run 1, revision 2"))
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(kept.holds("video a, run 1, revision 1"))
    }

    func testReleasingItDeletesTheFile() throws {
        let url = try file()
        var kept: KeptFile<Int>? = KeptFile(url, made: 1)
        XCTAssertEqual(kept?.url, url)
        kept = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
