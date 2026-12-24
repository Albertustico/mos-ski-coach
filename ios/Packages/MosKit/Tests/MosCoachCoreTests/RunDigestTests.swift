import Foundation
import XCTest
@testable import MosCoachCore
@testable import MosFusion

/// All data is made up. What is kept in memory has to be the same as what was read from the database every time before.
final class RunDigestTests: XCTestCase {
    // MARK: season and trophies

    /// The trophy rules as `AppModel.rebuildAwards` had them before `RunDigest`, on the stored rows of one run.
    private func before(_ rows: [(start: Double, data: Data)]) -> (chain: Int, even: Int, snow: Set<String>) {
        var streak = 0, evenStreak = 0, chain = 0, even = 0, snow = Set<String>()
        var end: Double?
        for rec in rows.sorted(by: { $0.start < $1.start }) {
            guard let m = try? JSONDecoder().decode(TurnMetrics.self, from: rec.data), m.reliable == true else { streak = 0; evenStreak = 0; continue }
            if let end, m.start - end > AltoScore.maxPause { streak = 0; evenStreak = 0 }
            end = m.end
            let clean = m.parallelism >= 90 && (m.edgeReversal ?? 100) < 5 && m.prediction != nil && m.prediction?.kind != .drift
            streak = clean ? streak + 1 : 0
            chain = max(chain, streak)
            evenStreak = clean && m.evenEdges ? evenStreak + 1 : 0
            even = max(even, evenStreak)
            if clean, let p = m.prediction, (p.surfaceConfidence ?? 0) >= 55, let surface = p.surface {
                snow.insert(p.chopped == true ? "bumps" : surface == .ice ? "ice" : surface == .soft ? "soft" : "groomed")
            }
        }
        return (chain, even, snow)
    }

    private func quality(_ v: Double) throws -> TurnQuality {
        var q = try JSONDecoder().decode(TurnQuality.self, from: Data(#"{"balance":0,"edging":0,"rotary":0,"rhythm":0}"#.utf8))
        q.balance = v; q.edging = v + 1; q.rotary = v + 2; q.rhythm = v + 3
        return q
    }

    private func randomRun(_ g: inout SplitMix) throws -> [(start: Double, data: Data)] {
        var t = Double.random(in: 0...1e5, using: &g), rows = [(start: Double, data: Data)]()
        var kind = SwingKind.short
        for i in 0..<Int.random(in: 0...60, using: &g) {
            var m = TurnMetrics()
            m.start = t; m.duration = .random(in: 0.6...3, using: &g); m.isRight = i % 2 == 0
            m.parallelism = .random(in: 86...100, using: &g); m.edgeSimilarity = .random(in: 86...100, using: &g)
            m.edgeReversal = Int.random(in: 0..<12, using: &g) == 0 ? nil : .random(in: 0...5.5, using: &g)
            m.maxEdge = .random(in: 10...60, using: &g); m.gPeak = .random(in: 1...3, using: &g)
            m.reliable = Int.random(in: 0..<14, using: &g) == 0 ? (Bool.random(using: &g) ? nil : false) : true
            m.quality = try quality(.random(in: 20...90, using: &g))
            if Int.random(in: 0..<10, using: &g) == 0 { kind = [.short, .medium, .gs, .drift].randomElement(using: &g)! }
            if Int.random(in: 0..<16, using: &g) > 0 {
                m.prediction = SwingPrediction(kind: kind, confidence: .random(in: 50...99, using: &g), surface: Surface.allCases.randomElement(using: &g),
                                               surfaceConfidence: .random(in: 40...99, using: &g), highBand: 0.1, chopped: [nil, false, true].randomElement(using: &g)!)
            }
            m.wedge = Bool.random(using: &g) ? nil : Bool.random(using: &g)
            rows.append((m.start, Int.random(in: 0..<25, using: &g) == 0 ? Data("damaged".utf8) : StoredRun.data(m)))
            t = m.end + (Int.random(in: 0..<15, using: &g) == 0 ? .random(in: 0...6, using: &g) : .random(in: 0...0.2, using: &g))
        }
        return rows.shuffled(using: &g)     // the database gives them in no order
    }

    func testDigestEqualsReadingEveryTurnAgain() throws {
        var g = SplitMix(41), rowsOfTwo = 0, styles = 0, terrains = Set<String>()
        for i in 0..<300 {
            let rows = try randomRun(&g), version = i % 5 == 0 ? nil : i % 7 == 0 ? "best8.3" : AltoScore.currentVersion
            let digest = RunDigest(stored: rows, scoreVersion: version), old = before(rows)
            XCTAssertEqual(digest.clean, old.chain, "run \(i)")
            XCTAssertEqual(digest.even, old.even, "run \(i)")
            XCTAssertEqual(digest.snow, old.snow, "run \(i)")
            // as `SeasonIndex.load` did it
            let turns = rows.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.data) }.sorted { $0.start < $1.start }
            let parts = SkillSegment.split(turns, scoreVersion: version)
            XCTAssertEqual(digest.segments.count, parts.count)
            for (a, b) in zip(digest.segments, parts) {
                XCTAssertEqual(a.discipline, b.discipline); XCTAssertEqual(a.iq, b.iq); XCTAssertEqual(a.scale, b.scale)
                XCTAssertEqual(a.metrics, b.metrics); XCTAssertEqual(a.readings, b.readings); XCTAssertEqual(a.turnRange, b.turnRange)
                XCTAssertEqual(a.wedgeChecked, b.wedgeChecked); XCTAssertEqual(a.wedgeSuspected, b.wedgeSuspected)
            }
            // as `SnowBestCard` did it
            XCTAssertEqual(digest.terrain, SnowBest.estimate(turns.filter { $0.reliable == true }.compactMap { $0.prediction?.terrainLabel }))
            if let t = digest.terrain { terrains.insert(t) }
            rowsOfTwo += old.chain > 1 ? 1 : 0
            styles += Set(parts.map(\.discipline)).count > 1 ? 1 : 0
        }
        // otherwise the comparison would say nothing
        XCTAssertGreaterThan(rowsOfTwo, 100)
        XCTAssertGreaterThan(styles, 30)
        XCTAssertGreaterThan(terrains.count, 1)
    }

    func testRunWithoutTurnsHasAnEmptyDigest() {
        let d = RunDigest(stored: [], scoreVersion: nil)
        XCTAssertTrue(d.segments.isEmpty && d.snow.isEmpty && d.clean == 0 && d.even == 0)
    }

    // MARK: summaries

    func testKnownSummaryIsTheStoredOne() throws {
        var s = RunSummary()
        s.turnCount = 12; s.maxEdge = 50; s.topSpeed = 14; s.scoreVersion = AltoScore.currentVersion
        let data = StoredRun.data(s, id: UUID())
        for _ in 0..<3 { XCTAssertEqual(try XCTUnwrap(StoredRun.summary(data)), try JSONDecoder().decode(RunSummary.self, from: data)) }
        // the rider's answer is seen at once, and taking it back as well
        let said = try XCTUnwrap(StoredRun.summary(data, confirmed: false))
        XCTAssertEqual(StoredRun.summary(said)?.confirmed, false)
        XCTAssertNil(try XCTUnwrap(StoredRun.summary(data)).confirmed)
        XCTAssertNil(StoredRun.summary(Data("damaged".utf8)))
        XCTAssertNil(StoredRun.summary(Data()))
    }

    /// Foundation compares `Data` by all bytes, but its hash sees only the first 80. Every summary with a long common beginning would be searched one by one.
    func testSummariesThatBeginAlikeHaveDifferentHashes() {
        let begin = Data(repeating: 65, count: 200)
        let keys = (0..<100).map { BytesKey(data: begin + Data([UInt8($0)])) }
        XCTAssertEqual(Set(keys.map(\.hashValue)).count, 100)
        XCTAssertEqual(Set(keys).count, 100)
        // equal bytes are one key, wherever they lie
        XCTAssertEqual(BytesKey(data: (Data([1]) + begin).dropFirst()), BytesKey(data: begin))
        XCTAssertEqual(BytesKey(data: (Data([1]) + begin).dropFirst()).hashValue, BytesKey(data: begin).hashValue)
    }

    // MARK: status of the sensors

    func testStatusIsWrittenWhenItSaysSomethingNew() {
        var n = StatusNews(), writes = 0
        let begin = Date(timeIntervalSince1970: 1_700_000_000)
        // an hour of both sensors, one status every 5 s, the battery loses 1 % every 6 minutes
        for i in 0..<720 {
            for side in Side.allCases where n.take(side, firmware: "2.2", battery: 90 - i / 72, at: begin.addingTimeInterval(Double(i) * 5)) { writes += 1 }
        }
        XCTAssertLessThanOrEqual(writes, 2 * (60 + 10))
        XCTAssertGreaterThanOrEqual(writes, 2 * 60)
        let later = begin.addingTimeInterval(3600)
        XCTAssertTrue(n.take(.left, firmware: "2.2", battery: 50, at: later))
        XCTAssertFalse(n.take(.left, firmware: "2.2", battery: 50, at: later.addingTimeInterval(5)))
        XCTAssertTrue(n.take(.left, firmware: "2.3", battery: 50, at: later.addingTimeInterval(6)))
        XCTAssertTrue(n.take(.left, firmware: "2.3", battery: 49, at: later.addingTimeInterval(7)))
        XCTAssertTrue(n.take(.left, firmware: "2.3", battery: 49, at: begin), "the clock was set back")
        n.forget(.left)
        XCTAssertTrue(n.take(.left, firmware: "2.3", battery: 49, at: begin))
    }

    // MARK: memory

    func testCacheStaysSmallAndKeepsWhatIsUsed() {
        let c = RecentCache<Int, Int>(capacity: 100)
        c[-1] = 7
        for i in 0..<10_000 {
            c[i] = i
            XCTAssertLessThanOrEqual(c.count, 200)
            XCTAssertEqual(c[-1], 7, "in use the whole time")
            XCTAssertEqual(c[i], i)
        }
        XCTAssertNil(c[0])
        c[9_999] = nil
        XCTAssertNil(c[9_999])
        c[-1] = 8
        XCTAssertEqual(c[-1], 8)
    }

    /// Never a wrong value, whatever is asked for in whatever order.
    func testCacheNeverMixesUpValues() {
        var g = SplitMix(5), truth = [Int: Int]()
        let c = RecentCache<Int, Int>(capacity: 8)
        for i in 0..<20_000 {
            let k = Int.random(in: 0..<40, using: &g)
            switch Int.random(in: 0..<4, using: &g) {
            case 0: c[k] = i; truth[k] = i
            case 1: c[k] = nil; truth[k] = nil
            default: if let v = c[k] { XCTAssertEqual(v, truth[k]) }
            }
        }
    }

    func testCacheIsSafeOnManyThreads() {
        let c = RecentCache<Int, Int>(capacity: 50)
        DispatchQueue.concurrentPerform(iterations: 8) { n in
            for i in 0..<5_000 {
                let k = (i * (n + 1)) % 300
                if let v = c[k] { XCTAssertEqual(v, k * 3) } else { c[k] = k * 3 }
            }
        }
        XCTAssertLessThanOrEqual(c.count, 100)
    }
}

/// The same numbers in every run of the tests.
struct SplitMix: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
        return z ^ z >> 31
    }
}
