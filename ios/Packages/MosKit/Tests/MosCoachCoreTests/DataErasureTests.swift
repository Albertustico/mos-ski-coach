import Foundation
import XCTest
@testable import MosCoachCore

/// Real files in folders of their own. All content is made up.
final class DataErasureTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var erasure: DataErasure {
        DataErasure(support: folder.appendingPathComponent("support"), temporary: folder.appendingPathComponent("tmp"))
    }
    private let zone = TimeZone(identifier: "Europe/Vienna")!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for part in ["support", "tmp", "library"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(part), withIntermediateDirectories: true)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func make(_ path: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("made up".utf8).write(to: url)
        return url
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testNothingGoesWithoutARequest() throws {
        let note = try make("support/SkiDays.json")
        var cleared = false
        XCTAssertEqual(erasure.perform { cleared = true }, [])
        XCTAssertTrue(exists(note))
        XCTAssertFalse(cleared)
    }

    func testPhotosAndDataGoAndOriginalsStay() throws {
        let original = try make("library/holiday.jpg")
        let photos = DayPhotos(root: erasure.support.appendingPathComponent("DayPhotos"))
        let photo = try photos.add(Data(contentsOf: original), on: Date(), zone)
        try FileManager.default.createSymbolicLink(at: erasure.temporary.appendingPathComponent("link"), withDestinationURL: original)
        let data = try [make("support/default.store"), make("support/Piste-v1.sqlite"), make("support/SkiDays.json"), make("tmp/clip.mov")]
        let kept = try [make("support/VoicePacks/a.m4a"), make("support/maps/alps.pmtiles")]
        try erasure.request()
        var cleared = 0
        XCTAssertEqual(erasure.perform { cleared += 1 }, [])
        XCTAssertFalse(exists(photo))
        for url in data { XCTAssertFalse(exists(url), url.lastPathComponent) }
        for url in kept + [original] { XCTAssertTrue(exists(url), url.lastPathComponent) }
        XCTAssertEqual(cleared, 1)
        XCTAssertFalse(erasure.isRequested)
        // what is added afterwards stays at the next start
        let new = try make("support/SkiDays.json")
        XCTAssertEqual(erasure.perform { cleared += 1 }, [])
        XCTAssertTrue(exists(new))
        XCTAssertEqual(cleared, 1)
    }

    /// The app may end at any point: the request goes last, so the next start finishes the deletion.
    func testACrashOnTheWayIsFinishedAtTheNextStart() throws {
        let store = try make("support/default.store")
        try erasure.request()
        // ended after the files and before the settings
        let request = folder.appendingPathComponent("support/erase.pending"), copy = folder.appendingPathComponent("library/request")
        _ = erasure.perform {
            XCTAssertFalse(exists(store))
            XCTAssertTrue(erasure.isRequested)
            try? FileManager.default.copyItem(at: request, to: copy)
        }
        try FileManager.default.moveItem(at: copy, to: request)
        var cleared = 0
        XCTAssertEqual(erasure.perform { cleared += 1 }, [])
        XCTAssertEqual(cleared, 1)
        XCTAssertFalse(erasure.isRequested)
    }

    func testAPhotoImportedAfterTheTapGoesToo() throws {
        try erasure.request()
        let photos = DayPhotos(root: erasure.support.appendingPathComponent("DayPhotos"))
        let late = try photos.add(Data([1]), on: Date(), zone)
        XCTAssertEqual(erasure.perform {}, [])
        XCTAssertFalse(exists(late))
    }

    func testAPartialFailureStaysRequestedAndCanBeRepeated() throws {
        try XCTSkipIf(getuid() == 0, "root may delete from a folder without write permission")
        let stuck = try make("support/DayPhotos/2027-02-13/a.photo")
        let day = stuck.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: day.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: day.path) }
        try erasure.request()
        var cleared = false
        XCTAssertEqual(erasure.perform { cleared = true }, ["DayPhotos"])
        XCTAssertTrue(erasure.isRequested)
        XCTAssertFalse(cleared)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: day.path)
        XCTAssertEqual(erasure.perform { cleared = true }, [])
        XCTAssertFalse(exists(stuck))
        XCTAssertTrue(cleared)
    }

    func testARequestCanBeTakenBack() throws {
        let note = try make("support/SkiDays.json")
        try erasure.request()
        try erasure.cancel()
        XCTAssertEqual(erasure.perform {}, [])
        XCTAssertTrue(exists(note))
    }
}
