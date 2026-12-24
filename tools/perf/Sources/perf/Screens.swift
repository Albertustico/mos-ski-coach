import Foundation
import MosCoachCore
import MosFusion
import MosMapCore

// What the app does each time a screen is opened or drawn, before (ALTO_BEFORE) and now.

private extension Sum {
    mutating func add(_ segments: [SkillSegment]) {
        for p in segments {
            add(p.iq); add(p.turnRange.lowerBound); add(p.turnRange.upperBound)
            for (name, value) in p.metrics.map({ ("\($0.key)", $0.value) }).sorted(by: { $0.0 < $1.0 }) { add(Data(name.utf8)); add(value) }
        }
    }
}

/// Clean turns in a row, clean turns with even edges in a row and kinds of snow, as the trophies counted them up to 0aa8d76.
private func rows(_ turns: [TurnMetrics?]) -> (clean: Int, even: Int, snow: Set<String>) {
    var row = 0, evenRow = 0, best = 0, bestEven = 0, end: Double?, snow = Set<String>()
    for t in turns {
        guard let m = t, m.reliable == true else { row = 0; evenRow = 0; continue }
        if let end, m.start - end > AltoScore.maxPause { row = 0; evenRow = 0 }
        end = m.end
        let clean = m.parallelism >= 90 && (m.edgeReversal ?? 100) < 5 && m.prediction != nil && m.prediction?.kind != .drift
        row = clean ? row + 1 : 0
        best = max(best, row)
        evenRow = clean && m.evenEdges ? evenRow + 1 : 0
        bestEven = max(bestEven, evenRow)
        if clean, let p = m.prediction, (p.surfaceConfidence ?? 0) >= 55, let surface = p.surface {
            snow.insert(p.chopped == true ? "bumps" : surface == .ice ? "ice" : surface == .soft ? "soft" : "groomed")
        }
    }
    return (best, bestEven, snow)
}

func screenMeasurements(turnData: [Data], summaries: [Data], track: Data) {
    let runs = 100, version = Fixture.run(3, seconds: 480).summary.scoreVersion
    let stored = turnData.enumerated().map { (start: Double($0.offset), data: $0.element) }

    // the season index and the trophies ask for all turns of all runs, each time the list of runs changes
    #if BEFORE
    func open(_ s: inout Sum) {
        for _ in 0..<runs {
            let turns = stored.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.data) }
            s.add(SkillSegment.split(turns.sorted { $0.start < $1.start }, scoreVersion: version))
        }
        for _ in 0..<runs {
            let r = rows(stored.map { try? JSONDecoder().decode(TurnMetrics.self, from: $0.data) })
            s.add(r.clean); s.add(r.even); s.add(r.snow.count)
        }
    }
    // the score history counts the segments of the season in every drawing, also while a finger moves over its chart. `RunAnalysis` keeps
    // 40 runs, so with more than that every one was read again
    measure("season.segments one drawing, 100 runs", times: 3) { s in
        for _ in 0..<runs {
            let turns = stored.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.data) }.sorted { $0.start < $1.start }
            _ = (TrackCodec.decode(track), AltoMedian(turns))
            s.add(SkillSegment.split(turns, scoreVersion: version).count)
        }
    }
    measure("season.open first time, 100 runs", times: 3) { s in open(&s) }
    measure("season.open again, 100 runs", times: 3) { s in open(&s) }
    #else
    func open(_ s: inout Sum, _ digest: (Int) -> RunDigest) {
        for i in 0..<runs { s.add(digest(i).segments) }
        for i in 0..<runs { let r = digest(i); s.add(r.clean); s.add(r.even); s.add(r.snow.count) }
    }
    var known = [Int: RunDigest]()
    measure("season.open first time, 100 runs", times: 3) { s in
        known = [:]
        for i in 0..<runs { known[i] = RunDigest(stored: stored, scoreVersion: version) }
        open(&s) { known[$0]! }
    }
    if known.isEmpty { known = Dictionary(uniqueKeysWithValues: (0..<runs).map { ($0, RunDigest(stored: stored, scoreVersion: version)) }) }
    measure("season.open again, 100 runs", times: 3) { s in open(&s) { known[$0]! } }
    measure("season.segments one drawing, 100 runs", times: 3) { s in for i in 0..<runs { s.add(known[i]!.segments.count) } }
    #endif

    // one property of the summary for each run in a list
    #if BEFORE
    func summary(_ d: Data) -> RunSummary? { try? JSONDecoder().decode(RunSummary.self, from: d) }
    #else
    func summary(_ d: Data) -> RunSummary? { StoredRun.summary(d) }
    #endif
    for d in summaries { _ = summary(d) }
    measure("summary.again, 500 runs") { s in for d in summaries { s.add(summary(d)?.altoIQ ?? -1) } }

    // the map during a recording gets the whole track with each new position, one a second
    for hours in [1, 3, 6] {
        let full = (0..<hours * 3600 + 240).map { i -> TrackPoint in
            TrackPoint(t: Double(i), lat: 47.49 - Double((i + 900) % 1800) * 8e-5, lon: 12.19 + 6e-5 * sin(Double(i)), speed: 9 + sin(Double(i)), alt: 1500,
                       edgeLeft: 30 + 10 * sin(Double(i)), edgeRight: 30, g: 1.2, fixTime: Double(i), accuracy: 5)
        }
        let parts = (1...240).map { Array(full[..<(hours * 3600 + $0)]) }
        var drawn = 0
        #if BEFORE
        measure("map.live 4 min after \(hours) h", times: 1) { s in
            for p in parts {
                let steps = TrackReplay(p).steps().map { a, b in (a.lat, a.lon, b.lat, b.lon, b.strongestEdge()) }
                drawn += steps.count
                s.add(steps.count); s.add(steps.last?.2); s.add(steps.last?.4)
            }
        }
        #else
        var line = GrowingTrack()
        _ = line.update(Array(full[..<(hours * 3600)]))
        measure("map.live 4 min after \(hours) h", times: 1) { s in
            for p in parts {
                switch line.update(p) {
                case .none: break
                case .open: drawn += line.open.count
                case .all: drawn += line.open.count + line.closed.count
                }
                let last = line.open.last ?? line.closed.last
                s.add(line.closed.count + line.open.count); s.add(last?.to.lat); s.add(last?.edge)
            }
        }
        #endif
        if drawn > 0 { print("  \(drawn / parts.count) line parts handed to the map for each new position") }
    }
}
