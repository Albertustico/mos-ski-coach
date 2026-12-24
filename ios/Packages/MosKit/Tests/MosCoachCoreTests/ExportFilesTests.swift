import Foundation
import XCTest
@testable import MosCoachCore

/// Real files in a folder of their own. All content is made up.
final class ExportFilesTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var files: ExportFiles { ExportFiles(root: folder.appendingPathComponent("AltoExports")) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func original(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("original".utf8).write(to: url)
        return url
    }

    func testAnExportThatWasHandedOutNeverChanges() throws {
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try files.write([("Run-1", "json", Data("old".utf8))], at: at)[0]
        let second = try files.write([("Run-1", "json", Data("new".utf8))], at: at)[0]
        XCTAssertNotEqual(first.lastPathComponent, second.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: first), Data("old".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("new".utf8))
    }

    func testNothingOutsideIsDeleted() throws {
        let video = try original("holiday.mov")
        let copy = try files.copy(video, stem: "video", kind: .video)
        XCTAssertTrue(files.owns(copy))
        XCTAssertThrowsError(try files.remove(video))
        XCTAssertThrowsError(try files.remove(files.root))
        XCTAssertThrowsError(try files.remove(files.root.appendingPathComponent("video")))
        XCTAssertThrowsError(try files.remove(files.root.appendingPathComponent("video/x/../../../holiday.mov")))
        try files.remove(copy)
        XCTAssertFalse(exists(copy))
        XCTAssertNoThrow(try files.remove(copy))
        try files.removeAll()
        XCTAssertTrue(exists(video))
    }

    func testRemovingOneKindLeavesTheOthersAndTheNewest() throws {
        let export = try files.write([("a", "csv", Data([1]))])[0]
        let old = try files.write([("j", "sqlite", Data([2]))], kind: .journal)[0]
        let new = try files.write([("j", "sqlite", Data([3]))], kind: .journal)[0]
        try files.removeAll([.journal], keeping: new)
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(new))
        XCTAssertTrue(exists(export))
    }

    func testAFailedDeletionIsReported() throws {
        try XCTSkipIf(getuid() == 0, "root may delete from a folder without write permission")
        let url = try files.write([("a", "csv", Data([1]))])[0]
        let kind = url.deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: kind.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: kind.path) }
        XCTAssertThrowsError(try files.removeAll())
        XCTAssertThrowsError(try files.remove(url))
    }

    func testAFailedExportLeavesNothingBehind() throws {
        XCTAssertThrowsError(try files.write([("ok", "csv", Data([1])), ("no/such/folder", "csv", Data([2]))]))
        let left = FileManager.default.enumerator(atPath: files.root.path)?.allObjects as? [String] ?? []
        XCTAssertEqual(left.filter { $0.hasSuffix(".csv") }, [])
    }

    func testOnlyExactLeftoverNamesGo() throws {
        let snapshot = try original("Mos-\(UUID().uuidString).sqlite")
        let others = try [original("Mos-notes.sqlite"), original("Piste-v1.sqlite"), original("mos_\(UUID().uuidString).mov")]
        let friends = try original("mos_crew.json")
        try ExportFiles.removeLeftovers(in: folder)
        XCTAssertFalse(exists(snapshot))
        XCTAssertFalse(exists(friends))
        for url in others { XCTAssertTrue(exists(url)) }
    }
}

#if canImport(SQLite3)
final class JournalCopyTests: XCTestCase {
    func testCopiesGoWithTheRawData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ExportFiles(root: folder.appendingPathComponent("AltoExports"))
        let journal = try RunJournal(folder.appendingPathComponent("j.sqlite"))
        let first = try journal.snapshot(into: files)
        let second = try journal.snapshot(into: files)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        let export = try files.write([("a", "json", Data([1]))])[0]
        try journal.deleteRawData(copies: files)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.path))
    }
}
#endif
