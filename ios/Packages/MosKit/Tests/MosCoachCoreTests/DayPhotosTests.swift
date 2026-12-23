import XCTest
@testable import MosCoachCore

final class DayPhotosTests: XCTestCase {
    private let zone = TimeZone(identifier: "Europe/Vienna")!

    func testPhotosStayWithTheirDayInTheOrderAdded() throws {
        let store = DayPhotos(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let day = Date(timeIntervalSince1970: 1_800_000_000), next = day.addingTimeInterval(86_400)
        XCTAssertTrue(store.list(day, zone).isEmpty)
        let second = try store.add(Data([2]), on: day, added: day.addingTimeInterval(2), zone)
        let first = try store.add(Data([1]), on: day, added: day.addingTimeInterval(1), zone)
        try store.add(Data([3]), on: next, zone)
        XCTAssertEqual(store.list(day, zone).map(\.lastPathComponent), [first, second].map(\.lastPathComponent))
        try store.remove(first)
        XCTAssertEqual(store.list(day, zone).count, 1)
        XCTAssertEqual(store.list(next, zone).count, 1)
    }

    func testEmptyDataAndForeignFilesAreRefused() {
        let store = DayPhotos(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        XCTAssertThrowsError(try store.add(Data(), on: Date(), zone))
        XCTAssertThrowsError(try store.remove(FileManager.default.temporaryDirectory.appendingPathComponent("x/y.photo")))
    }
}
