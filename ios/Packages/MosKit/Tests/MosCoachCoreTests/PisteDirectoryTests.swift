import XCTest
import MosFusion
@testable import MosMapCore

final class PisteDirectoryTests: XCTestCase {
    // piste 1 runs north, piste 2 crosses it, an unnamed piste far east, one lift; Berg is area 0
    private let json = """
    {"areas":[{"n":"Söll","lon":12.2,"lat":47.5},{"n":"Far","lon":13.0,"lat":47.0}],
     "pistes":[{"n":"Hohe Salve","r":"1","k":"easy","a":0,"p":[[12.2,47.5,12.2,47.51]]},
               {"n":"","r":"2","k":"intermediate","a":0,"p":[[12.195,47.505,12.205,47.505]]},
               {"n":"","r":"","k":"easy","a":0,"p":[[12.21,47.5,12.21,47.51]]},
               {"n":"Weit","r":"9","k":"easy","a":1,"p":[[13.0,47.0,13.0,47.01]]}],
     "lifts":[{"n":"Salvenbahn","r":"","k":"gondola","a":0,"p":[[12.22,47.5,12.22,47.51]]}]}
    """

    private func directory() throws -> PisteDirectory { try PisteDirectory(json: Data(json.utf8)) }

    private func track(lon: Double, from: Double, to: Double, accuracy: Double? = 5) -> [TrackPoint] {
        (0...20).map { i in
            TrackPoint(t: Double(i), lat: from + (to - from) * Double(i) / 20, lon: lon, speed: 10, alt: 0,
                       edgeLeft: 0, edgeRight: 0, g: 1, accuracy: accuracy)
        }
    }

    func testRiddenOnlyAlongAUsefulLength() throws {
        let d = try directory()
        let along = d.visit(track(lon: 12.2, from: 47.501, to: 47.504))
        XCTAssertEqual(along.area, 0)
        XCTAssertEqual(along.pistes.map { d.entries[$0].ref }, ["1"])     // piste 2 is only crossed or not reached
        XCTAssertEqual(d.visit(track(lon: 12.2, from: 47.501, to: 47.5016)).pistes, [])   // 67 m
        let across = d.visit(track(lon: 12.202, from: 47.5035, to: 47.5065))
        XCTAssertEqual(across.pistes, [])                                  // over piste 2, 150 m beside piste 1
    }

    func testCrossingDoesNotCount() throws {
        let d = try directory()
        // straight lines through the middle of piste 1 (1.1 km north), one position every 10 m
        for degrees in [30.0, 45, 60, 90] {
            let a = degrees * .pi / 180, kx = 111_195 * cos(47.503 * .pi / 180)
            var line: [TrackPoint] = []
            for i in -25...25 {
                let metres = Double(i) * 10
                let lat: Double = 47.503 + metres * cos(a) / 111_195
                let lon: Double = 12.2 + metres * sin(a) / kx
                line.append(TrackPoint(t: Double(i + 25), lat: lat, lon: lon, speed: 10, alt: 0, edgeLeft: 0, edgeRight: 0, g: 1, accuracy: 5))
            }
            XCTAssertFalse(d.visit(line).pistes.contains(0), "\(degrees) degrees")
        }
        // along it, but less than a quarter of its length
        XCTAssertEqual(d.visit(track(lon: 12.2, from: 47.501, to: 47.5028)).pistes, [])   // 200 m
    }

    func testUnclearStaysUnknown() throws {
        let d = try directory()
        XCTAssertEqual(d.visit(track(lon: 12.2, from: 47.501, to: 47.504, accuracy: 80)), .init(area: nil, pistes: []))
        XCTAssertEqual(d.visit(track(lon: 12.3, from: 47.501, to: 47.504)).area, nil)
        XCTAssertEqual(d.visit(track(lon: 12.21, from: 47.501, to: 47.504)).pistes, [])   // unnamed
    }

    func testSearch() throws {
        let d = try directory()
        XCTAssertEqual(d.search("soll salve").map(\.title), ["1 · Hohe Salve", "Salvenbahn"])
        XCTAssertEqual(d.search("2").map(\.title), ["Piste 2"])
        XCTAssertEqual(d.search("", area: 0, lifts: false).map(\.ref), ["1", "2"])
        XCTAssertEqual(d.search(""), [])
        XCTAssertEqual(d.pisteCount(area: 0), 2)
    }

    func testNearestAreaAndProgress() throws {
        let d = try directory()
        XCTAssertEqual(d.nearestArea(lat: 47.02, lon: 13.0)?.area, 1)
        XCTAssertEqual(d.nearestArea(lat: 47.02, lon: 13.0)?.distance ?? 0, 1112, accuracy: 5)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let visit = d.visit(track(lon: 12.2, from: 47.501, to: 47.504))
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let p = PisteDirectory.progress([(day, 200, visit), (day + 600, 0, visit), (day + 86_400, 100, visit),
                                         (day, 500, .init(area: nil, pistes: []))], calendar: calendar)
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0]?.days, 2)
        XCTAssertEqual(p[0]?.runs, 3)
        XCTAssertEqual(p[0]?.descent, 300)
        XCTAssertEqual(p[0]?.ridden.count, 1)
    }

    func testShapeAndBounds() throws {
        let d = try directory()
        let lines = d.shape(of: 0)
        XCTAssertEqual(lines, [[.init(lat: 47.5, lon: 12.2), .init(lat: 47.51, lon: 12.2)]])
        let box = try XCTUnwrap(PisteDirectory.bounds(lines))
        XCTAssertEqual(box.ne.lat - box.sw.lat, 0.01, accuracy: 1e-9)
        XCTAssertEqual(box.ne.lon - box.sw.lon, 0.003, accuracy: 1e-9)     // a north-south line gets some width
        XCTAssertNil(PisteDirectory.bounds([]))
    }

    /// N189: equal name and number in two places are two entries, also within one area; one with several difficulties is one.
    func testGroupNumbersKeepEqualNamesApart() throws {
        let d = try PisteDirectory(json: Data("""
        {"areas":[{"n":"A","lon":12.2,"lat":47.5}],"lifts":[],
         "pistes":[{"n":"Skiweg","r":"247","k":"easy","a":0,"g":0,"p":[[12.2,47.5,12.2,47.51]]},
                   {"n":"Skiweg","r":"247","k":"intermediate","a":0,"g":0,"p":[[12.2,47.51,12.2,47.52]]},
                   {"n":"Skiweg","r":"247","k":"easy","a":0,"g":1,"p":[[13.2,47.0,13.2,47.01]]},
                   {"n":"Skiweg","r":"247","k":"easy","a":-1,"g":2,"p":[[14.2,47.0,14.2,47.01]]}]}
        """.utf8))
        XCTAssertEqual(d.entries.count, 3)
        XCTAssertEqual(d.entries[0].kinds, ["easy", "intermediate"])
        XCTAssertEqual(d.pisteCount(area: 0), 2)
        XCTAssertEqual(d.pisteCount(area: 9), 0)
    }

    /// The bundled file loads and knows the SkiWelt.
    func testBundledIndex() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Mos/Resources/Maps/ski_index_at.json").standardized
        let d = try PisteDirectory(json: Data(contentsOf: url))
        let skiwelt = try XCTUnwrap(d.areas.firstIndex { $0.name.hasPrefix("SkiWelt") })
        XCTAssertGreaterThan(d.pisteCount(area: skiwelt), 50)
        XCTAssertFalse(d.search("hohe salve").isEmpty)
        // with and without umlauts, and the area itself, also one without a line
        func area(_ text: String) -> [String] { d.searchAreas(text).map { d.areas[$0].name } }
        for text in ["Sölden", "solden", "Soelden", "SO\u{0308}LDEN"] { XCTAssertTrue(area(text).contains("Sölden"), text) }
        XCTAssertEqual(d.search("Soelden").map(\.id), d.search("Sölden").map(\.id))
        XCTAssertEqual(area("aflenzer buergeralm"), ["Aflenzer Bürgeralm"])
        for i in d.areas.indices { XCTAssertTrue(d.searchAreas(d.areas[i].name).contains(i), d.areas[i].name) }
        XCTAssertEqual(area("grossglockner"), area("Großglockner"))
        XCTAssertFalse(area("grossglockner").isEmpty)
        XCTAssertEqual(area("sankt anton"), area("St. Anton"))
        for text in ["Sa", "San", "Sank", "Sankt", "sankt a", "st", "St."] { XCTAssertTrue(area(text).contains { $0.contains("St. Anton") }, text) }
        XCTAssertEqual(area(" "), [])
        XCTAssertEqual(area("xyzzy"), [])
        // N193: areas without an assigned line are listed too
        XCTAssertGreaterThan(Set(d.areas.map(\.name)).count, 360)
    }
}
