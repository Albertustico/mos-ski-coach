import XCTest
@testable import MosCoachCore
@testable import MosFusion
import MosMapCore

/// What the season, day, run and video screens work out. Matrix rows are named in each section.
final class SeasonFiguresTests: XCTestCase {
    private var utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    private func turns(_ level: Double, _ n: Int = 8, from: Double = 100, kind: SwingKind = .short) -> [TurnMetrics] {
        (0..<n).map { i in
            var m = TurnMetrics()
            m.start = from + Double(i); m.duration = 1; m.isRight = i % 2 == 0
            m.maxEdge = 40; m.speed = 10; m.gPeak = 2; m.reliable = true
            m.quality = TurnQuality(balance: level, edging: level, rotary: level, rhythm: level)
            m.prediction = SwingPrediction(kind: kind, confidence: 90, highBand: 0.1, chopped: false)
            return m
        }
    }
    /// A run of an older version of the app: it has its score but no score version.
    private func old(_ iq: Int) -> RunSummary {
        var s = RunSummary()
        s.turnCount = 10; s.maxEdge = 30; s.moIQ = iq
        return s
    }
    private func new(_ level: Double) -> RunSummary { RunSummary(turns: turns(level)) }

    // MARK: seasons (7.1)

    func testTheSeasonChangesOnTheFirstOfJuly() {
        XCTAssertEqual(SeasonCalendar.year(of: date(2027, 6, 30, 23), calendar: utc), 2026)
        XCTAssertEqual(SeasonCalendar.year(of: date(2027, 7, 1, 0), calendar: utc), 2027)
        XCTAssertEqual(SeasonCalendar.year(of: date(2027, 1, 1), calendar: utc), 2026)
        XCTAssertEqual(SeasonCalendar.start(of: 2026, calendar: utc), date(2026, 7, 1, 0))
        XCTAssertEqual(SeasonCalendar.name(2099), "Season 99 | 00")
    }

    func testTheArrowsSkipEmptySeasonsButReachTheCurrentOne() {
        let none = SeasonCalendar.neighbours(of: 2026, seasonsWithRuns: [], current: 2026)
        XCTAssertNil(none.earlier); XCTAssertNil(none.later)
        let gap = SeasonCalendar.neighbours(of: 2023, seasonsWithRuns: [2023, 2023, 2021], current: 2026)
        XCTAssertEqual(gap.earlier, 2021); XCTAssertEqual(gap.later, 2026)
        XCTAssertNil(SeasonCalendar.neighbours(of: 2026, seasonsWithRuns: [2023], current: 2026).later)
    }

    // MARK: totals by day (7.2) and highlights (7.10)

    func testTotalsPerDayNewestFirst() {
        let runs = [(date(2027, 1, 2, 9), 300.0), (date(2027, 1, 1), 500), (date(2027, 1, 2, 14), 200)]
        let days = SeasonDays.split(runs, calendar: utc, date: { $0.0 }, total: { $0.reduce(0) { $0 + $1.1 } })
        XCTAssertEqual(days.map(\.day), [date(2027, 1, 2, 0), date(2027, 1, 1, 0)])
        XCTAssertEqual(days.map(\.value), [500, 500])
        // two equal days: always the later one, not whichever the dictionary gives first
        for _ in 0..<20 {
            XCTAssertEqual(SeasonDays.most(runs, calendar: utc, date: { $0.0 }, total: { $0.reduce(0) { $0 + $1.1 } })?.day, date(2027, 1, 2, 0))
        }
    }

    func testNoHighlightForNothing() {
        let nothing: [(Date, Double)] = []
        XCTAssertNil(SeasonDays.most(nothing, calendar: utc, date: { $0.0 }, total: { _ in 1 }))
        XCTAssertNil(SeasonDays.most([(date(2027, 1, 1), 0.0)], calendar: utc, date: { $0.0 }, total: { $0[0].1 }))
    }

    // MARK: score versions, history (7.3) and bests (7.8)

    func testOnlyTheNewestVersionIsRanked() {
        let items: [(day: Date, version: String?, iq: Int)] = [(date(2027, 1, 3), "b", 90), (date(2026, 3, 1), nil, 150), (date(2027, 1, 1), "b", 80)]
        XCTAssertEqual(ScoreVersions.latest(items, date: { $0.day }, version: { $0.version }).map(\.iq), [90, 80])
        XCTAssertEqual(ScoreVersions.latest([items[1]], date: { $0.day }, version: { $0.version }).map(\.iq), [150])
        XCTAssertTrue(ScoreVersions.latest([] as [Int], date: { _ in Date() }, version: { _ in nil }).isEmpty)
    }

    func testTheHistoryLineStaysInOneGroup() {
        XCTAssertEqual(ScoreHistory.line([]), [])
        var rejected = new(70); rejected.confirmed = false
        var gap = new(70); gap.hasGap = true
        let runs = [(start: date(2027, 1, 5), summary: new(80)), (start: date(2026, 2, 1), summary: old(100)),
                    (start: date(2027, 1, 2), summary: new(60)), (start: date(2027, 1, 3), summary: gap),
                    (start: date(2027, 1, 6), summary: rejected), (start: date(2027, 1, 4), summary: RunSummary())]
        XCTAssertEqual(ScoreHistory.line(runs), [2, 0])
        XCTAssertEqual(ScoreHistory.line([runs[1]]), [0])
        let many = (0..<25).map { (start: date(2027, 1, 1 + $0), summary: new(70)) }
        XCTAssertEqual(ScoreHistory.line(many), Array(5..<25))
    }

    func testWhyARunHasNoTechnique() {
        XCTAssertNil(new(70).unratedReason)
        XCTAssertTrue(new(70).rated)
        var gap = new(70); gap.hasGap = true
        XCTAssertFalse(gap.rated)
        XCTAssertTrue(gap.unratedReason!.contains("not measured reliably"))
        XCTAssertTrue(RunSummary().unratedReason!.contains("No turns"))
    }

    // MARK: turn types (5.3)

    func testTurnTypesCountTheUnknownOnes() {
        var rows = turns(70, 4, kind: .short) + turns(70, 2, from: 200, kind: .gs)
        rows[0].reliable = false
        rows[1].prediction = nil
        let types = TurnTypes(rows, total: 9)
        XCTAssertEqual(types.shares.map(\.kind), [.style(.short), .style(.long)])
        XCTAssertEqual(types.shares.map(\.count), [2, 2])
        XCTAssertEqual(types.shares[0].tempo, 60)
        XCTAssertEqual(types.unknown, 5)
        // a suspected snowplow has its own line, whatever style the model saw, and turns from before the edges decided have none
        rows[2].wedge = true; rows[2].bootTurn = 60
        rows[3].wedge = true
        let wedge = TurnTypes(rows, total: 9)
        XCTAssertEqual(wedge.shares.map(\.kind), [.style(.short), .style(.long), .snowplow])
        XCTAssertEqual(wedge.shares.map(\.count), [1, 2, 1])
        XCTAssertEqual(wedge.unknown, 5)
        rows[2].reliable = false
        XCTAssertNil(TurnTypes.kind(rows[2]))
        let empty = TurnTypes([])
        XCTAssertTrue(empty.shares.isEmpty); XCTAssertEqual(empty.total, 0); XCTAssertEqual(empty.unknown, 0)
    }

    // MARK: values per turn (3.16), goals (3.18), season lines (7.5)

    func testAValueThatWasNotMeasuredIsNotZero() {
        var rows = turns(70, 3)
        rows[1].reliable = false
        XCTAssertEqual(rows.map { TurnFigure.iq.reading($0) }, [112, nil, 112])
        XCTAssertEqual(TurnFigure.peakG.mean(rows), 2)
        XCTAssertNil(TurnFigure.lean.mean(rows))
        XCTAssertNil(TurnFigure.iq.mean([]))
    }

    func testTheScaleOfTheBars() {
        XCTAssertEqual([0, -3, .nan, 0.9, 1, 37, 100, 101].map(ChartScale.limit), [1, 1, 1, 1, 1, 40, 100, 150])
    }

    func testGoalOfTheNextLevel() {
        XCTAssertNil(SkillGoal.of(.angle, average: 40, trained: nil))
        XCTAssertNil(SkillGoal.of(.force, average: 2, trained: 3))
        XCTAssertNil(SkillGoal.of(.grip, average: nil, trained: nil))
        XCTAssertNil(SkillGoal.of(nil, average: 50, trained: nil))
        XCTAssertEqual(SkillGoal.of(.grip, average: 0, trained: nil)?.level, 1)
        XCTAssertEqual(SkillGoal.of(.grip, average: 100, trained: nil)?.level, 30)
        XCTAssertEqual(SkillGoal.of(.grip, average: 100, trained: 4)?.level, 4)
        XCTAssertEqual(SkillGoal.of(.parallel, average: 25, trained: nil)?.value, SkiSkill.parallel.target(2))
        XCTAssertEqual(Metric.parallel.skill, .parallel)
        XCTAssertNil(Metric.angle.skill)
    }

    func testTheSeasonLineOfTheScoreLeavesOlderVersionsOut() {
        XCTAssertTrue(TurnDay.group([], calendar: utc).isEmpty)
        let days = TurnDay.group([(start: date(2027, 1, 2), version: "b", turns: turns(70, 2)),
                                  (start: date(2026, 12, 30), version: nil, turns: turns(90, 2)),
                                  (start: date(2027, 1, 2, 15), version: "b", turns: turns(50, 2))], calendar: utc)
        XCTAssertEqual(days.map(\.id), [date(2026, 12, 30, 0), date(2027, 1, 2, 0)])
        XCTAssertNil(TurnFigure.iq.seasonMean(days[0]))
        XCTAssertNil(TurnFigure.pillar(0).seasonMean(days[0]))
        XCTAssertEqual(TurnFigure.iq.seasonMean(days[1]), 96)
        // a measurement is no score, so it stays
        XCTAssertEqual(TurnFigure.peakG.seasonMean(days[0]), 2)
        XCTAssertEqual(TurnFigure.tempo.seasonMean(days[0]), 60)
    }

    // MARK: run and segment views (5.6, 5.7)

    private func point(_ t: Double, alt: Double = 1500, speed: Double = 8, lat: Double = 47.45) -> TrackPoint {
        TrackPoint(t: t, lat: lat, lon: 12.2, speed: speed, alt: alt, edgeLeft: 20, edgeRight: 20, g: 1)
    }

    func testHeightAndSpeedOfAPart() {
        XCTAssertNil(RunParts.drop([])); XCTAssertNil(RunParts.drop([point(0)])); XCTAssertNil(RunParts.topSpeed([point(0, speed: -1)]))
        XCTAssertEqual(RunParts.drop([point(0, alt: 0), point(1, alt: 1600), point(2, alt: 1550), point(3, alt: 0)]), 50)
        XCTAssertEqual(RunParts.drop([point(0, alt: 1500), point(1, alt: 1510)]), 0)
        XCTAssertEqual(RunParts.topSpeed([point(0, speed: -1), point(1, speed: 12), point(2, speed: 9)]), 12)
    }

    func testTheTrackOfASegmentAndTheTurnUnderAFinger() {
        let rows = turns(70, 3, from: 10)          // 10...13 s
        let track = (8...16).map { point(Double($0), lat: 47.45 + Double($0) * 1e-4) }
        XCTAssertEqual(RunParts.track(track, during: rows).map(\.t), [10, 11, 12, 13])
        XCTAssertTrue(RunParts.track(track, during: []).isEmpty)
        XCTAssertEqual(RunParts.turn(rows, on: track, lat: 47.45 + 11e-4, lon: 12.2, within: 30), 1)
        XCTAssertNil(RunParts.turn(rows, on: track, lat: 47.45 + 8e-4, lon: 12.2, within: 5), "before the first turn")
        XCTAssertNil(RunParts.turn(rows, on: track, lat: 47.6, lon: 12.2, within: 30))
        XCTAssertNil(RunParts.turn(rows, on: [], lat: 47.45, lon: 12.2, within: 30))
    }

    func testAGapInTheChartIsNotDrawnOver() {
        let track = [point(0), point(1, alt: 0), point(2), point(3)]
        XCTAssertEqual(TracePoint.make(track) { $0.shownAltitude }.map(\.part), [0, 1, 1])
        XCTAssertTrue(TracePoint.make([]) { $0.shownAltitude }.isEmpty)
        let long = TracePoint.make((0..<2000).map { point(Double($0)) }) { $0.shownAltitude }
        XCTAssertLessThanOrEqual(long.count, 501)
        XCTAssertEqual(long.last?.id, 1999)
    }

    func testTheHighestPointSkipsUnknownHeights() {
        XCTAssertNil(RunParts.highest([(key: Int, metres: Double?)]()))
        XCTAssertNil(RunParts.highest([(key: 1, metres: nil)]))
        let best = RunParts.highest([(key: 1, metres: nil), (key: 2, metres: -12), (key: 3, metres: 2100), (key: 4, metres: 2100)])
        XCTAssertEqual(best?.key, 3)
        XCTAssertEqual(best?.metres, 2100)
    }
}
