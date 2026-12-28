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

    func testWrongLayerRoleCannotReplaceAnotherMap() throws {
        let pairs = [("ski_at", "ski_alps"), ("contours_skiwelt", "contours_at"), ("skiwelt_base", "at_base")]
        for (file, alias) in pairs {
            let url = maps.appendingPathComponent(file + ".pmtiles")
            for role in pairs.flatMap({ [$0.0, $0.1] }) {
                if role == file || role == alias {
                    XCTAssertNoThrow(try PMTilesFile(contentsOf: url, role: role + ".pmtiles"))
                } else {
                    XCTAssertThrowsError(try PMTilesFile(contentsOf: url, role: role + ".pmtiles")) {
                        XCTAssertEqual($0 as? PMTilesFile.Problem, .wrongTiles)
                    }
                }
            }
        }
    }

    /// The start of the root directory is right in all of them, which used to be enough.
    func testADamagedRootOfARealMapIsRejected() throws {
        let file = try Data(contentsOf: maps.appendingPathComponent("contours_skiwelt.pmtiles"))
        let root = try PMTilesFile(contentsOf: maps.appendingPathComponent("contours_skiwelt.pmtiles")).root
        let url = try folder().appendingPathComponent("map.pmtiles")
        for at in [root.lowerBound + 20, (root.lowerBound + root.upperBound) / 2, root.upperBound - 5] {
            var bad = file
            bad[at] ^= 0x10
            try bad.write(to: url)
            XCTAssertThrowsError(try PMTilesFile(contentsOf: url), "\(at)") { XCTAssertEqual($0 as? PMTilesFile.Problem, .damaged) }
        }
    }

    func testGzipOfEveryKind() throws {
        let text = Data((0..<3000).map { UInt8(truncatingIfNeeded: ($0 * $0) >> 5) })
        for (name, packed) in Self.packed {
            let data = try XCTUnwrap(Data(base64Encoded: packed), name)
            XCTAssertEqual(Gzip.unpack(data, limit: 3000), text, name)
            XCTAssertNil(Gzip.unpack(data, limit: 2999), name)
            XCTAssertNil(Gzip.unpack(data + [0], limit: 3000), name)
            for n in stride(from: 0, to: data.count, by: 7) { XCTAssertNil(Gzip.unpack(data.prefix(n), limit: 3000), "\(name) \(n)") }
        }
        // whatever stands in it, it ends without a crash and never with other data
        let good = try XCTUnwrap(Data(base64Encoded: Self.packed[1].1))
        for i in 10..<good.count { for bit in 0..<8 {
            var bad = good
            bad[i] ^= 1 << UInt8(bit)
            if let out = Gzip.unpack(bad, limit: 5000) { XCTAssertEqual(out, text) }
        } }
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

    /// Made with Python's gzip: one entry, 43 bytes at the start of the tiles.
    private static let root: [UInt8] = [0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xFF, 0x63, 0x64, 0x65, 0xD4, 0x66, 0x04, 0x00, 0x57, 0x89, 0x29, 0xCC, 0x05, 0x00, 0x00, 0x00]

    /// A small archive with a header and a root directory that can be read, but no real tiles.
    private func archive(_ change: (inout Data) -> Void = { _ in }) -> Data {
        let leaf = 127 + Self.root.count, tiles = leaf + 10
        var d = Data(count: tiles + 43)
        func put(_ v: UInt64, _ at: Int) { for i in 0..<8 { d[at + i] = UInt8(truncatingIfNeeded: v >> (8 * i)) } }
        d.replaceSubrange(0..<8, with: Array("PMTiles".utf8) + [3])
        for (at, offset, length) in [(8, 127, Self.root.count), (24, leaf, 10), (40, tiles, 0), (56, tiles, 43)] { put(UInt64(offset), at); put(UInt64(length), at + 8) }
        d[97] = 2; d[98] = 2; d[99] = 1; d[100] = 6; d[101] = 14
        for (at, v) in [(102, 9.5), (106, 46.3), (110, 17.2), (114, 49.1)] {
            let n = UInt32(bitPattern: Int32((v * 1e7).rounded()))
            for i in 0..<4 { d[at + i] = UInt8(truncatingIfNeeded: n >> (8 * UInt32(i))) }
        }
        d.replaceSubrange(127..<leaf, with: Self.root)
        change(&d)
        return d
    }

    /// Everything the import used to accept although the map could not be loaded afterwards.
    private var broken: [(String, Data)] {
        [("no root", archive { $0[16] = 0 }), ("no tiles", archive { $0[64] = 0 }), ("raster", archive { $0[99] = 2 }),
         ("zoom", archive { $0[100] = 15 }), ("zoom 255", archive { $0[101] = 255 }), ("west of east", archive { $0[105] = 0x7F }),
         ("latitude", archive { $0[117] = 0x7F }), ("root in header", archive { $0[8] = 20 }), ("overlap", archive { $0[56] = 130 }),
         ("compression", archive { $0[97] = 0 }), ("tile compression", archive { $0[98] = 3 }), ("root not gzip", archive { $0[127] = 0 }),
         ("root checksum", archive { $0[127 + Self.root.count - 8] ^= 1 }), ("root changed", archive { $0[139] ^= 4 }),
         ("root cut off", archive { $0[16] -= 9 }), ("entry behind the tiles", archive { $0[64] = 42 }), ("cut off", archive().dropLast()), ("text", Data("<html>".utf8))]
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
        let other = archive { $0[24] = 195; $0[56] = 152 }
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
        func layers(daylight: Bool, full: Bool) throws -> [[String: Any]] {
            let data = try StyleBuilder.build(template: try template, files: files, glyphs: "asset://g", daylight: daylight, fullPistes: full)
            let style = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(style["layers"] as? [[String: Any]])
        }
        func paint(_ id: String, daylight: Bool, full: Bool) throws -> [String: Any] {
            try XCTUnwrap(try layers(daylight: daylight, full: full).first { $0["id"] as? String == id }?["paint"] as? [String: Any])
        }
        /// Width at zoom 13, the stops are zoom and width in turn.
        func width(_ paint: [String: Any]) throws -> Double {
            try XCTUnwrap((paint["line-width"] as? [Any])?[6] as? NSNumber).doubleValue
        }
        let pale = try paint("runs", daylight: true, full: false), full = try paint("runs", daylight: true, full: true)
        XCTAssertNil(full["line-opacity"])
        XCTAssertNil(try paint("runs", daylight: false, full: false)["line-opacity"])
        XCTAssertLessThan(try width(pale), try width(full))
        // every piste is one line by day, a black one no wider than a red one; the dark map needs a light edge around it
        func lines(daylight: Bool, full: Bool) throws -> [String] {
            try layers(daylight: daylight, full: full).filter { $0["source-layer"] as? String == "runs" && $0["type"] as? String == "line" }.compactMap { $0["id"] as? String }
        }
        XCTAssertEqual(try lines(daylight: true, full: false), ["runs"])
        XCTAssertEqual(try lines(daylight: true, full: true), ["runs"])
        XCTAssertEqual(try lines(daylight: false, full: false), ["runs_halo", "runs"])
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

    private static let packed = [("fixed codes, name and extra field", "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"),
        ("own codes", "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")]
}
