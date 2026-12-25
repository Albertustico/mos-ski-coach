import XCTest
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
        let hash = String(repeating: "0", count: 64)
        #if canImport(CryptoKit)
        throw XCTSkip("the hashes here are placeholders, run on Linux")
        #else
        let pack = MapPack(revision: revision, files: names.map { .init(name: $0, size: size ?? text.utf8.count, sha256: hash) })
        let manifest = folder.appendingPathComponent(MapPack.manifest)
        try JSONEncoder().encode(pack).write(to: manifest)
        return urls + [manifest]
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
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: maps.appendingPathComponent("pack").path).count, 2)   // one folder and the pointer
        MapPack.deactivate(in: maps)
        XCTAssertNil(try active())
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
