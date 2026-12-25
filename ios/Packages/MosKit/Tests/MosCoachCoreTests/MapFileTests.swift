import XCTest
import MosFusion
@testable import MosMapCore

final class MapFileTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private var maps: URL { repo.appendingPathComponent("ios/Mos/Resources/Maps") }
    private var template: Data { get throws { try Data(contentsOf: repo.appendingPathComponent("maps/mos_style.json")) } }

    func testBundledMapsAreIntact() throws {
        for (name, zoom) in [("skiwelt_base", 15), ("ski_at", 14), ("contours_skiwelt", 14)] {
            let f = try PMTilesFile(contentsOf: maps.appendingPathComponent(name + ".pmtiles"))
            XCTAssertGreaterThanOrEqual(f.maxZoom, zoom - 1, name)
            XCTAssertTrue(f.covers(lat: 47.475, lon: 12.22), name)      // SkiWelt
        }
        XCTAssertFalse(try PMTilesFile(contentsOf: maps.appendingPathComponent("skiwelt_base.pmtiles")).covers(lat: 45.9, lon: 7.7))
    }

    func testDamagedMapsAreRejected() throws {
        let url = maps.appendingPathComponent("contours_skiwelt.pmtiles")
        let file = try Data(contentsOf: url)
        func problem(_ d: Data, _ size: Int) -> PMTilesFile.Problem? {
            do { _ = try PMTilesFile(header: d, size: size); return nil } catch { return error as? PMTilesFile.Problem }
        }
        XCTAssertNil(problem(file, file.count))
        XCTAssertEqual(problem(file, file.count - 1), .cutOff)          // the last tile is missing
        XCTAssertEqual(problem(file.prefix(60), 60), .cutOff)
        XCTAssertEqual(problem(Data("<html>".utf8), 6), .notAMap)
        XCTAssertEqual(problem(Data(count: 500), 500), .notAMap)
        var old = file.prefix(200)
        old[7] = 2
        XCTAssertEqual(problem(old, file.count), .version(2))
        var raster = file.prefix(200)
        raster[99] = 2
        XCTAssertEqual(problem(raster, file.count), .wrongTiles)
        var huge = file.prefix(200)
        for i in 8..<16 { huge[i] = 0xFF }
        XCTAssertEqual(problem(huge, file.count), .cutOff)              // no overflow
        XCTAssertThrowsError(try PMTilesFile(contentsOf: maps.appendingPathComponent("nothing.pmtiles")))
    }

    /// A small archive with a header and a root directory that can be read, but no real tiles.
    private func archive(_ change: (inout Data) -> Void = { _ in }) -> Data {
        var d = Data(count: 200)
        func put(_ v: UInt64, _ at: Int) { for i in 0..<8 { d[at + i] = UInt8(truncatingIfNeeded: v >> (8 * i)) } }
        d.replaceSubrange(0..<8, with: Array("PMTiles".utf8) + [3])
        for (at, offset, length) in [(8, 127, 20), (24, 147, 10), (40, 157, 0), (56, 157, 43)] { put(UInt64(offset), at); put(UInt64(length), at + 8) }
        d[97] = 2; d[98] = 2; d[99] = 1; d[100] = 6; d[101] = 14
        for (at, v) in [(102, 9.5), (106, 46.3), (110, 17.2), (114, 49.1)] {
            let n = UInt32(bitPattern: Int32((v * 1e7).rounded()))
            for i in 0..<4 { d[at + i] = UInt8(truncatingIfNeeded: n >> (8 * UInt32(i))) }
        }
        d[127] = 0x1F; d[128] = 0x8B
        change(&d)
        return d
    }

    /// Everything the import used to accept although the map could not be loaded afterwards.
    private var broken: [(String, Data)] {
        [("no root", archive { $0[16] = 0 }), ("no tiles", archive { $0[64] = 0 }), ("raster", archive { $0[99] = 2 }),
         ("zoom", archive { $0[100] = 15 }), ("zoom 255", archive { $0[101] = 255 }), ("west of east", archive { $0[105] = 0x7F }),
         ("latitude", archive { $0[117] = 0x7F }), ("root in header", archive { $0[8] = 20 }), ("overlap", archive { $0[56] = 130 }),
         ("compression", archive { $0[97] = 0 }), ("tile compression", archive { $0[98] = 3 }), ("root not gzip", archive { $0[127] = 0 }),
         ("cut off", archive().prefix(199)), ("text", Data("<html>".utf8))]
    }

    private func folder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("maps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    private func install(_ source: URL, _ target: URL, limit: Int = 1000) throws {
        _ = try MapImport.install(source, as: target, limit: limit) { try PMTilesFile(contentsOf: $0) }
    }

    func testAnImportTheMapCouldNotLoadLeavesTheOldMap() throws {
        let d = try folder(), new = d.appendingPathComponent("new"), maps = d.appendingPathComponent("MosMaps")
        let target = maps.appendingPathComponent("ski_alps.pmtiles")
        for (name, data) in broken {
            try data.write(to: new)
            XCTAssertThrowsError(try install(new, target), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), name)
        }
        try archive().write(to: new)
        try install(new, target)
        XCTAssertEqual(try Data(contentsOf: target), archive())
        for (name, data) in broken {
            try data.write(to: new)
            XCTAssertThrowsError(try install(new, target), name)
            XCTAssertEqual(try Data(contentsOf: target), archive(), name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: maps.path), ["ski_alps.pmtiles"], name)
        }
        XCTAssertThrowsError(try install(d.appendingPathComponent("nothing"), target))
        try archive().write(to: new)
        XCTAssertThrowsError(try install(new, target, limit: 100)) { XCTAssertEqual($0 as? MapImport.Problem, .tooLarge) }
        XCTAssertEqual(try Data(contentsOf: target), archive())
    }

    func testAGoodImportReplacesTheOldMapAndKeepsTheOriginal() throws {
        let d = try folder(), new = d.appendingPathComponent("new"), maps = d.appendingPathComponent("MosMaps")
        let target = maps.appendingPathComponent("ski_alps.pmtiles")
        // sections in another order: root, tiles, metadata
        let other = archive { $0[24] = 190; $0[56] = 147 }
        try archive().write(to: new)
        try install(new, target)
        try Data("rest".utf8).write(to: maps.appendingPathComponent(".import-old"))      // the app was closed during an import
        try other.write(to: new)
        try install(new, target)
        XCTAssertEqual(try Data(contentsOf: target), other)
        XCTAssertEqual(try Data(contentsOf: new), other)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: maps.path), ["ski_alps.pmtiles"])
    }

    func testACancelledImportLeavesTheOldMap() async throws {
        let d = try folder(), new = d.appendingPathComponent("new"), target = d.appendingPathComponent("ski_alps.pmtiles")
        try Data("old".utf8).write(to: target)
        try archive().write(to: new)
        let task = Task {
            try MapImport.install(new, as: target, limit: 1000) { copy in
                _ = try PMTilesFile(contentsOf: copy)
                withUnsafeCurrentTask { $0?.cancel() }      // the file is fine, the cancellation comes just before the swap
            }
        }
        do { try await task.value; XCTFail("not cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: target), Data("old".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path).sorted(), ["new", "ski_alps.pmtiles"])
    }

    private func style(_ f: StyleBuilder.Files, daylight: Bool = true) throws -> [String: Any] {
        let d = try StyleBuilder.build(template: template, files: f, glyphs: "file:///g", daylight: daylight)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    func testPistesArePaleAndThinOnTheDayMapUnlessAskedForInFull() throws {
        let u = URL(fileURLWithPath: "/m/x.pmtiles")
        let files = StyleBuilder.Files(base: u, austria: u, ski: u, contours: u)
        func paint(_ id: String, daylight: Bool, full: Bool) throws -> [String: Any] {
            let data = try StyleBuilder.build(template: try template, files: files, glyphs: "asset://g", daylight: daylight, fullPistes: full)
            let style = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let layers = try XCTUnwrap(style["layers"] as? [[String: Any]])
            return try XCTUnwrap(layers.first { $0["id"] as? String == id }?["paint"] as? [String: Any])
        }
        /// Width at zoom 13, the stops are zoom and width in turn.
        func width(_ paint: [String: Any]) throws -> Double {
            try XCTUnwrap((paint["line-width"] as? [Any])?[6] as? NSNumber).doubleValue
        }
        for id in ["runs", "runs_halo"] {
            let pale = try paint(id, daylight: true, full: false), full = try paint(id, daylight: true, full: true)
            XCTAssertNotNil(pale["line-opacity"])
            XCTAssertNil(full["line-opacity"])
            XCTAssertNil(try paint(id, daylight: false, full: false)["line-opacity"])
            XCTAssertLessThan(try width(pale), try width(full), id)
        }
        XCTAssertEqual(try paint("runs", daylight: true, full: false)["line-opacity"] as? Double, 0.4)
    }

    /// The map drops a line shorter than its tolerance, and a track is made of one short line per GPS step:
    /// a whole run or ski day disappeared when zoomed out.
    func testNoStepOfTheTrackIsSimplifiedAway() throws {
        let u = URL(fileURLWithPath: "/m/x.pmtiles")
        for daylight in [true, false] {
            let sources = try XCTUnwrap(try style(.init(base: u, austria: nil, ski: u, contours: u), daylight: daylight)["sources"] as? [String: [String: Any]])
            for name in ["track", "track_open", "section"] { XCTAssertEqual(sources[name]?["tolerance"] as? Int, 0, name) }
        }
    }

    func testStyleUsesOnlyLocalFiles() throws {
        let u = URL(fileURLWithPath: "/m/x.pmtiles")
        for daylight in [true, false] {
            let s = try style(.init(base: u, austria: u, ski: u, contours: u), daylight: daylight)
            let sources = try XCTUnwrap(s["sources"] as? [String: [String: Any]])
            for (name, source) in sources where source["type"] as? String == "vector" {
                XCTAssertEqual(source["url"] as? String, "pmtiles://file:///m/x.pmtiles", name)
            }
            XCTAssertEqual(Set(["track", "track_open", "section", "area", "cursor"]).subtracting(sources.keys), [])
        }
        let server = Data(String(decoding: try template, as: UTF8.self)
            .replacingOccurrences(of: "{{GLYPHS}}", with: "https://example.org").utf8)
        XCTAssertThrowsError(try StyleBuilder.build(template: server, files: .init(base: u, austria: nil, ski: u, contours: u), glyphs: "")) {
            guard case .notOffline = $0 as? StyleBuilder.Failure else { return XCTFail("\($0)") }
        }
        let remote = URL(string: "https://example.org/x.pmtiles")!
        XCTAssertThrowsError(try style(.init(base: remote, austria: nil, ski: u, contours: u)))
    }

    func testMissingFilesLeaveTheRestOfTheMap() throws {
        let u = URL(fileURLWithPath: "/m/x.pmtiles")
        let s = try style(.init(base: nil, austria: nil, ski: u, contours: nil))
        let sources = try XCTUnwrap(s["sources"] as? [String: Any])
        let layers = try XCTUnwrap(s["layers"] as? [[String: Any]])
        XCTAssertNil(sources["base"])
        XCTAssertNil(sources["contours"])
        for l in layers { if let n = l["source"] as? String { XCTAssertNotNil(sources[n], n) } }
        XCTAssertTrue(layers.contains { $0["id"] as? String == "runs" })
        XCTAssertTrue(layers.contains { $0["id"] as? String == "track" })
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: s), as: UTF8.self).contains("{{"))
        // only the downloaded map is there
        let at = try style(.init(base: nil, austria: u, ski: nil, contours: nil))
        XCTAssertTrue(try XCTUnwrap(at["layers"] as? [[String: Any]]).contains { $0["source"] as? String == "base_at" })
    }

    func testSkiWeltContoursStayUnderAnImportedAustriaFile() throws {
        let u = URL(fileURLWithPath: "/a.pmtiles"), sw = URL(fileURLWithPath: "/sw.pmtiles")
        func ids(_ f: StyleBuilder.Files) throws -> [String] {
            (try style(f)["layers"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.filter { $0.hasPrefix("contour") }
        }
        let alone = try ids(.init(base: u, austria: nil, ski: u, contours: u))
        let both = try ids(.init(base: u, austria: nil, ski: u, contours: u, detailContours: sw))
        XCTAssertFalse(alone.isEmpty)
        XCTAssertEqual(Set(both), Set(alone + alone.map { $0 + "_sw" }))
    }

    func testUnknownValuesHaveTheirOwnColour() throws {
        for daylight in [true, false] {
            XCTAssertEqual(TrackScale.colour(nil, daylight: daylight), TrackScale.unknown)
            XCTAssertEqual(TrackScale.colour(.nan, daylight: daylight), TrackScale.unknown)
            XCTAssertNotEqual(TrackScale.colour(0, daylight: daylight), TrackScale.unknown)
            XCTAssertEqual(TrackScale.colour(500, daylight: daylight), (daylight ? TrackScale.day : TrackScale.night).last?.rgb)
        }
        XCTAssertEqual(TrackScale.colour(40, daylight: true), 0x177BD0)
        XCTAssertEqual(TrackScale.hex(0x0D5FC7), "#0D5FC7")
        let u = URL(fileURLWithPath: "/m/x.pmtiles")
        let layers = try XCTUnwrap(style(.init(base: u, austria: nil, ski: u, contours: u))["layers"] as? [[String: Any]])
        let colour = (layers.first { $0["id"] as? String == "track" }?["paint"] as? [String: Any])?["line-color"] as? [Any]
        XCTAssertEqual(colour?.first as? String, "case")
        XCTAssertEqual(colour?.last as? String, "#9AA5B1")
        // the open end of a recording looks like the rest of the line
        var end = try XCTUnwrap(layers.first { $0["id"] as? String == "track_open" })
        XCTAssertEqual(end["source"] as? String, "track_open")
        end["id"] = "track"; end["source"] = "track"
        XCTAssertEqual(end as NSDictionary, try XCTUnwrap(layers.first { $0["id"] as? String == "track" }) as NSDictionary)
    }
}
