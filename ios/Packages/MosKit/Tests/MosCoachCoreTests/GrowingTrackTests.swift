import Foundation
import MosFusion
import XCTest
@testable import MosMapCore

/// All data is made up. The line that is drawn piece by piece has to be the one that was drawn as a whole before.
final class GrowingTrackTests: XCTestCase {
    /// Everything a stored or running track can contain: repeated, missing and jumping positions, gaps, rows in the wrong order, old formats.
    private func randomTrack(_ g: inout SplitMix, rows: Int, legacy: Bool) -> [TrackPoint] {
        var t = Double.random(in: 0...1e4, using: &g), lat = 47.4, lon = 12.2, fixTime = t, out = [TrackPoint]()
        let still = legacy && Bool.random(using: &g)
        for _ in 0..<rows {
            switch Int.random(in: 0..<60, using: &g) {
            case 0: t += .random(in: 4...20, using: &g)
            case 1: t -= 0.3
            default: t += .random(in: 0.05...1.2, using: &g)
            }
            if Int.random(in: 0..<3, using: &g) > 0 {
                fixTime = t - .random(in: 0...0.4, using: &g)
                let jump = Int.random(in: 0..<80, using: &g) == 0 ? 0.02 : 0
                lat += .random(in: -1.5e-4...1e-5, using: &g) + jump
                lon += .random(in: -1e-4...1e-4, using: &g)
            }
            let edge = Int.random(in: 0..<9, using: &g) == 0 ? 0 : Double.random(in: 1...60, using: &g)
            var p = TrackPoint(t: t, lat: lat, lon: lon, speed: still ? 0 : [-1, 0, 11.5].randomElement(using: &g)!, alt: 1500, edgeLeft: edge, edgeRight: edge / 2, g: 1.2)
            if Int.random(in: 0..<40, using: &g) == 0 { p.lat = 0; p.lon = 0 }
            if !legacy { p.fixTime = fixTime; p.accuracy = Int.random(in: 0..<20, using: &g) == 0 ? nil : .random(in: 3...30, using: &g) }
            out.append(p)
        }
        return out
    }

    private func whole(_ track: [TrackPoint]) -> [GrowingTrack.Step] { TrackReplay(track).steps().map { GrowingTrack.Step($0.from, $0.to) } }

    func testGrowingLineIsTheWholeLine() {
        var g = SplitMix(2026), openOnly = 0, steps = 0
        for i in 0..<60 {
            let track = randomTrack(&g, rows: .random(in: 0...1500, using: &g), legacy: i % 4 == 0)
            var line = GrowingTrack(), n = 0, drawn = [GrowingTrack.Step](), end = [GrowingTrack.Step]()
            while n < track.count {
                n = min(track.count, n + .random(in: 1...90, using: &g))
                let part = Array(track[..<n])
                // what is on the map if only the changed part is drawn again
                switch line.update(part) {
                case .none: XCTFail("the track has grown")
                case .open: end = line.open; openOnly += 1
                case .all: drawn = line.closed; end = line.open
                }
                let expected = whole(part)
                XCTAssertEqual(drawn + end, expected, "track \(i), \(n) rows")
                XCTAssertLessThan(end.count, GrowingTrack.block)
                steps = max(steps, expected.count)
                XCTAssertEqual(line.update(part), .none)
            }
        }
        XCTAssertGreaterThan(openOnly, 500, "most changes only touch the end")
        XCTAssertGreaterThan(steps, 2 * GrowingTrack.block)
    }

    func testAnotherTrackIsReadFromTheBeginning() {
        var g = SplitMix(3)
        var line = GrowingTrack()
        XCTAssertEqual(line.update([]), .none)
        let a = randomTrack(&g, rows: 700, legacy: false)
        XCTAssertEqual(line.update(a), .all)
        // the same times, but one position in the middle and the last row differ: a run that was corrected
        var b = a
        b[300].lat += 1e-4; b[699].lat += 1e-4
        for next in [Array(a[..<200]), b, Array(b.dropFirst(5)), randomTrack(&g, rows: 900, legacy: true), a + a.map { var p = $0; p.t += 20_000; p.fixTime = p.fixTime.map { $0 + 20_000 }; return p }] {
            XCTAssertEqual(line.update(next), .all)
            XCTAssertEqual(line.closed + line.open, whole(next))
        }
        XCTAssertEqual(line.update([]), .all)
        XCTAssertTrue(line.closed.isEmpty && line.open.isEmpty)
    }

    /// Old tracks without the time of a position stored 0 for an unknown speed. The first real speed changes what the zeros before mean.
    func testFirstSpeedOfAnOldTrackChangesTheOnesBefore() {
        func row(_ i: Int, _ speed: Double) -> TrackPoint {
            TrackPoint(t: Double(i), lat: 47.4 - Double(i) * 1e-4, lon: 12.2, speed: speed, alt: 1500, edgeLeft: 0, edgeRight: 0, g: 0)
        }
        var line = GrowingTrack(), track = (0..<10).map { row($0, 0) }
        _ = line.update(track)
        XCTAssertTrue(line.open.allSatisfy { $0.speed == nil })
        track.append(row(10, 9))
        XCTAssertEqual(line.update(track), .all)
        XCTAssertEqual(line.open, whole(track))
        XCTAssertEqual(line.open.first?.speed, 0)
    }

    func testMarkedSectionIsThatOfTheReplay() {
        var g = SplitMix(9)
        for _ in 0..<20 {
            let track = randomTrack(&g, rows: 900, legacy: false), replay = TrackReplay(track)
            var line = GrowingTrack()
            _ = line.update(track)
            for _ in 0..<20 {
                let a = track.randomElement(using: &g)!.t, b = track.randomElement(using: &g)!.t, range = min(a, b)...max(a, b)
                XCTAssertEqual(line.steps(in: range), replay.steps(in: range).map { GrowingTrack.Step($0.from, $0.to) })
            }
        }
    }

    /// Six hours with a position every second: the long part goes to the map every 4 minutes, not every second.
    func testLongRecordingRedrawsTheLongPartRarely() {
        var line = GrowingTrack(), track = [TrackPoint](), all = 0
        for i in 0..<21_600 {
            track.append(TrackPoint(t: Double(i), lat: 47.4 - Double(i % 2000) * 1e-5, lon: 12.2, speed: 9, alt: 1500, edgeLeft: 20, edgeRight: 20, g: 1, fixTime: Double(i), accuracy: 5))
            if line.update(track) == .all { all += 1 }
        }
        XCTAssertLessThanOrEqual(all, 21_600 / GrowingTrack.block + 1)
        XCTAssertEqual(line.closed + line.open, whole(track))
    }
}
