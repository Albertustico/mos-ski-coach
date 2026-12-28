import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import MosMapCore

final class MapPackTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("in"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }
    private var maps: URL { root.appendingPathComponent("maps") }

    /// Three small files and their manifest; `text` is the content of each.
    private func files(_ revision: String, _ text: String, size: Int? = nil) throws -> [URL] {
        let folder = root.appendingPathComponent("in")
        let names = MapPack.names.sorted()
        var urls: [URL] = []
        for name in names {
            let url = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            urls.append(url)
        }
        let pack = MapPack(revision: revision, files: names.map { .init(name: $0, size: size ?? text.utf8.count, sha256: hash(text)) })
        let manifest = folder.appendingPathComponent(MapPack.manifest)
        try JSONEncoder().encode(pack).write(to: manifest)
        return urls + [manifest]
    }

    /// Without CryptoKit only the form of the hash is looked at.
    private func hash(_ text: String) -> String {
        #if canImport(CryptoKit)
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        #else
        return String(repeating: "0", count: 64)
        #endif
    }

    private func active() throws -> String? {
        try MapPack.file("ski_index_at.json", in: maps).map { try String(contentsOf: $0, encoding: .utf8) }
    }

    func testInstallSwitchesAsAWhole() throws {
        XCTAssertNil(try active())
        try MapPack.install(files("a1", "one"), in: maps) { _ in }
        XCTAssertEqual(try active(), "one")
        try MapPack.install(files("a2", "two"), in: maps) { _ in }
        XCTAssertEqual(try active(), "two")
        XCTAssertEqual(try entries(), 3)       // the new folder, the one before it and the pointer
        try MapPack.install(files("a3", "three"), in: maps) { _ in }
        XCTAssertEqual(try entries(), 3)
        MapPack.deactivate(in: maps)
        XCTAssertNil(try active())
    }

    private func entries() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: maps.appendingPathComponent("pack").path).count
    }

    /// Folders that nothing points to: after a switch back, or left by an app that was closed during an install.
    func testInstallRemovesAbandonedFolders() throws {
        try MapPack.install(files("a1", "one"), in: maps) { _ in }
        MapPack.deactivate(in: maps)
        try FileManager.default.createDirectory(at: maps.appendingPathComponent("pack/a0-half"), withIntermediateDirectories: true)
        try MapPack.install(files("a2", "two"), in: maps) { _ in }
        XCTAssertEqual(try entries(), 2)
        XCTAssertEqual(try active(), "two")
    }

    func testChangedContentOfTheSameSizeIsRejected() throws {
        #if canImport(CryptoKit)
        try MapPack.install(files("a1", "one"), in: maps) { _ in }
        let damaged = try files("a2", "two")
        let tiles = try XCTUnwrap(damaged.first { $0.lastPathComponent == "ski_at.pmtiles" })
        try Data("tw0".utf8).write(to: tiles)
        XCTAssertThrowsError(try MapPack.install(damaged, in: maps) { _ in }) {
            XCTAssertEqual($0 as? MapPack.Problem, .damaged("ski_at.pmtiles"))
        }
        XCTAssertEqual(try active(), "one")
        #else
        throw XCTSkip("the hashes are only compared where CryptoKit exists")
        #endif
    }

    func testOfflineMissingOrEmptyMemberHidesWholePack() throws {
        for empty in [true, false] {
            try MapPack.install(files("a1", "one"), in: maps) { _ in }
            let tile = try XCTUnwrap(MapPack.file("ski_at.pmtiles", in: maps))
            if empty { try Data().write(to: tile) } else { try FileManager.default.removeItem(at: tile) }
            for name in MapPack.names { XCTAssertNil(MapPack.file(name, in: maps)) }
        }
    }

    func testTruncatedMembersOrLostManifestHideNewInstall() throws {
        for member in MapPack.names.union([MapPack.manifest]) {
            try MapPack.install(files("original", "whole"), in: maps) { _ in }
            let tile = try XCTUnwrap(MapPack.file("ski_at.pmtiles", in: maps))
            let path = tile.deletingLastPathComponent().appendingPathComponent(member)
            if member == MapPack.manifest { try FileManager.default.removeItem(at: path) }
            else { try Data("w".utf8).write(to: path) }
            for name in MapPack.names { XCTAssertNil(MapPack.file(name, in: maps)) }
        }
    }

    func testLegacyFolderWithoutManifestKeepsItsMaps() throws {
        let root = maps.appendingPathComponent("pack")
        let folder = root.appendingPathComponent("legacy-12345678")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in MapPack.names { try Data("legacy".utf8).write(to: folder.appendingPathComponent(name)) }
        try Data(folder.lastPathComponent.utf8).write(to: root.appendingPathComponent("active"))
        XCTAssertEqual(try active(), "legacy")
    }

    func testAnyFailureKeepsTheOldPack() throws {
        try MapPack.install(files("a1", "one"), in: maps) { _ in }
        let wrongSize = try files("a2", "two", size: 99)
        XCTAssertThrowsError(try MapPack.install(wrongSize, in: maps) { _ in })
        let good = try files("a3", "three")
        XCTAssertThrowsError(try MapPack.install(good.filter { $0.lastPathComponent != "ski_at.pmtiles" }, in: maps) { _ in })
        XCTAssertThrowsError(try MapPack.install(good, in: maps) { if $0.lastPathComponent == "ski_lines_at.json" { throw CocoaError(.fileReadCorruptFile) } })
        XCTAssertEqual(try active(), "one")
    }

    func testManifestRules() {
        func manifest(_ revision: String, _ name: String) -> Data {
            let files = (MapPack.names.subtracting(["ski_at.pmtiles"]).sorted() + [name]).map { "{\"name\":\"\($0)\",\"size\":1,\"sha256\":\"x\"}" }
            return Data("{\"schema\":1,\"revision\":\"\(revision)\",\"files\":[\(files.joined(separator: ","))]}".utf8)
        }
        XCTAssertNoThrow(try MapPack.read(manifest("2026-12", "ski_at.pmtiles")))
        XCTAssertThrowsError(try MapPack.read(manifest("../x", "ski_at.pmtiles")))
        XCTAssertThrowsError(try MapPack.read(manifest("2026-12", "../../ski_at.pmtiles")))
    }
}
