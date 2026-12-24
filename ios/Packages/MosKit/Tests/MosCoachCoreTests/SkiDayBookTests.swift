import XCTest
@testable import MosCoachCore

final class SkiDayBookTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("SkiDays.json") }
    private let zone = TimeZone(identifier: "Europe/Vienna")!
    private let day = Date(timeIntervalSince1970: 1_802_422_800)      // 2027-02-12 in Vienna

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("days-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func sample() -> SkiDayNote {
        var n = SkiDayNote()
        n.text = "Fog until noon"; n.skis = "Test ski 170"; n.boots = "Test boot"; n.snow = [.hard, .ice]
        return n
    }

    func testAppWithoutTheFileHasEmptyNotes() {
        let book = SkiDayBook(file)
        XCTAssertNil(book.problem)
        XCTAssertTrue(book.note(on: day, zone).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "reading creates nothing")
    }

    func testNoteSurvivesAndCanBeRemoved() throws {
        var book = SkiDayBook(file)
        try book.set(sample(), on: day, zone)
        var again = SkiDayBook(file)
        XCTAssertEqual(again.note(on: day, zone), sample())
        XCTAssertTrue(again.note(on: day.addingTimeInterval(86_400), zone).isEmpty)
        XCTAssertEqual(again.lastEquipment(before: day.addingTimeInterval(86_400), zone)?.skis, "Test ski 170")
        XCTAssertNil(again.lastEquipment(before: day, zone))
        try again.set(SkiDayNote(), on: day, zone)
        XCTAssertTrue(SkiDayBook(file).note(on: day, zone).isEmpty)
    }

    /// A20: each day keeps its own skis and boots, a later change does not reach back.
    func testOlderDaysKeepTheirEquipment() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let zone = TimeZone(identifier: "Europe/Vienna")!
        let first = Date(timeIntervalSince1970: 1_800_000_000), second = first.addingTimeInterval(86_400)
        var book = SkiDayBook(file)
        var note = SkiDayNote()
        note.skis = "Test slalom 165"; note.boots = "Test boot A"
        try book.set(note, on: first, zone)
        note.skis = "Test giant 180"; note.boots = "Test boot B"
        try book.set(note, on: second, zone)
        XCTAssertEqual(SkiDayBook(file).note(on: first, zone).skis, "Test slalom 165")
        XCTAssertEqual(SkiDayBook(file).note(on: first, zone).boots, "Test boot A")
        XCTAssertEqual(SkiDayBook(file).note(on: second, zone).skis, "Test giant 180")
    }

    func testDayFollowsTheCalendarOfThePlace() {
        let late = Date(timeIntervalSince1970: 1_802_471_400)         // 23:30 in Vienna, 22:30 UTC
        XCTAssertEqual(SkiDayBook.key(late, zone), SkiDayBook.key(day, zone))
        XCTAssertNotEqual(SkiDayBook.key(late.addingTimeInterval(3600), zone), SkiDayBook.key(day, zone))
    }

    /// Migration: fewer fields than today, wrong types, and fields of a later app.
    func testOlderAndLaterFieldsAreReadAndKept() throws {
        let key = SkiDayBook.key(day, zone)
        let text = #"{"version":1,"author":"x","days":{"\#(key)":{"text":"Old note","snow":["ice","corn",3],"photo":"a.jpg"},"2027-01-01":{"skis":5},"broken":7}}"#
        try Data(text.utf8).write(to: file)
        var book = SkiDayBook(file)
        XCTAssertNil(book.problem)
        var n = book.note(on: day, zone)
        XCTAssertEqual(n.text, "Old note")
        XCTAssertEqual(n.snow, [.ice])
        XCTAssertEqual(n.skis, "")
        n.skis = "Test ski"
        try book.set(n, on: day, zone)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let saved = try XCTUnwrap((root["days"] as? [String: Any])?[key] as? [String: Any])
        XCTAssertEqual(root["author"] as? String, "x")
        XCTAssertEqual(saved["photo"] as? String, "a.jpg")
        XCTAssertEqual(saved["snow"] as? [String], ["ice", "corn"])
        XCTAssertEqual(saved["skis"] as? String, "Test ski")
    }

    func testFileOfANewerAppIsReadButNotChanged() throws {
        let key = SkiDayBook.key(day, zone)
        let data = Data(#"{"version":2,"days":{"\#(key)":{"text":"New"}}}"#.utf8)
        try data.write(to: file)
        var book = SkiDayBook(file)
        XCTAssertEqual(book.problem, .newerVersion)
        XCTAssertEqual(book.note(on: day, zone).text, "New")
        XCTAssertThrowsError(try book.set(sample(), on: day, zone))
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testDamagedFileIsSetAside() throws {
        try Data("{\"version\":1,".utf8).write(to: file)
        var book = SkiDayBook(file)
        XCTAssertEqual(book.problem, .damaged)
        try book.set(sample(), on: day, zone)
        XCTAssertEqual(SkiDayBook(file).note(on: day, zone), sample())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("damaged") }.count, 1)
    }

    func testTwoRecordingsOfADayKeepTheirOwnEquipment() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("book-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let morning = Date(timeIntervalSinceReferenceDate: 800_000_000.25), noon = morning.addingTimeInterval(3 * 3600)
        var day = SkiDayNote()
        day.skis = "Day skis"
        day.snow = [.groomed]
        var a = SkiDayNote(), b = SkiDayNote()
        a.skis = "Slalom"; a.boots = "Boot A"
        b.skis = "All mountain"; b.boots = "Boot B"; b.text = "wider"
        var book = SkiDayBook(url)
        try book.set(day, on: morning)
        try book.set(a, recording: morning)
        try book.set(b, recording: noon)
        try book.set(b, recording: noon)

        var again = SkiDayBook(url)
        XCTAssertEqual(again.note(recording: morning), a)
        XCTAssertEqual(again.note(recording: noon), b)
        XCTAssertEqual(again.note(on: morning), day)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual((root["recordings"] as? [String: Any])?.count, 2)

        b.boots = "Boot C"
        try again.set(b, recording: noon)
        XCTAssertEqual(again.note(recording: morning), a)
        XCTAssertEqual(again.note(on: morning), day)

        // a change of the day note leaves the recordings alone, and an emptied entry is gone
        day.text = "good day"
        try again.set(day, on: morning)
        try again.set(SkiDayNote(), recording: noon)
        let last = SkiDayBook(url)
        XCTAssertEqual(last.note(recording: morning), a)
        XCTAssertTrue(last.note(recording: noon).isEmpty)
        XCTAssertEqual(last.note(on: morning), day)
    }

    func testDayDataIsNotDividedAmongRecordings() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("book-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"version":1,"days":{"2027-01-03":{"skis":"Old skis"}}}"#.utf8).write(to: url)
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-03T10:00:00Z"))
        let book = SkiDayBook(url)
        XCTAssertEqual(book.note(on: date, zone).skis, "Old skis")
        XCTAssertTrue(book.note(recording: date).isEmpty)
    }
}
