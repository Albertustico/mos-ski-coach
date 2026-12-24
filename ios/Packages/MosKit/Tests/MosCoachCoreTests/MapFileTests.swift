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

    private func style(_ f: StyleBuilder.Files, daylight: Bool = true) throws -> [String: Any] {
        let d = try StyleBuilder.build(template: template, files: f, glyphs: "file:///g", daylight: daylight)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: d) as? [String: Any])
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
