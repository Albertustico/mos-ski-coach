import Foundation
import MosCoachCore
import MosFusion
import MosMapCore

let runSeconds = 480, dayRuns = 20
let run = Fixture.run(3, seconds: runSeconds)

// MARK: stored runs

let coded = TrackCodec.encode(run.track)
print("rows per run \(run.track.count), \(coded.count) bytes stored, \(MemoryLayout<TrackPoint>.stride) bytes per row in memory, \(run.turns.count) turns")
measure("track.encode one run") { s in s.add(TrackCodec.encode(run.track)) }
measure("track.decode one run") { s in for p in TrackCodec.decode(coded) ?? [] { s.add(p) } }
measure("track.decode ski day, 20 runs") { s in for _ in 0..<dayRuns { s.add(TrackCodec.decode(coded)?.count ?? 0) } }

let summaryData = StoredRun.data(run.summary)
let library = (0..<500).map { StoredRun.data(Fixture.summary(Fixture.turns(run: $0, seconds: runSeconds), seconds: runSeconds)) }
print("summary \(summaryData.count) bytes")
measure("summary.decode 500 runs") { s in
    for d in library { s.add((try? JSONDecoder().decode(RunSummary.self, from: d))?.altoIQ ?? -1) }
}
let turnData = run.turns.map { StoredRun.data($0) }
print("turn \(turnData[0].count) bytes")
measure("turns.decode one run") { s in
    for d in turnData { s.add((try? JSONDecoder().decode(TurnMetrics.self, from: d))?.maxEdge) }
}
measure("turns.decode season, 500 runs", times: 1) { s in
    for _ in 0..<500 { for d in turnData { s.add((try? JSONDecoder().decode(TurnMetrics.self, from: d))?.maxEdge) } }
}

// MARK: map

let replay = TrackReplay(run.track)
measure("replay.init one run") { s in
    let r = TrackReplay(run.track)
    s.add(r.fixes.count)
    for p in r.points { s.add(p) }
}
measure("replay.position 60 pictures a second, 60 s") { s in
    for i in 0..<3600 {
        let p = replay.position(at: run.track[0].t + Double(i) / 60)
        s.add(p?.lat); s.add(p?.radius)
    }
}
measure("replay.section 100 drags") { s in
    for i in 0..<100 {
        let t = run.track[0].t + Double(i)
        let part = TrackSection(replay, t...(t + 60))
        s.add(part.distance); s.add(part.medianEdge); s.add(part.topSpeed)
    }
}
let day = DayTrack.join((0..<dayRuns).map { .init(start: Double($0) * 1200, points: Fixture.track(run: $0, seconds: runSeconds)) })
measure("day.replay 20 runs") { s in s.add(TrackReplay(day).steps().count) }

// MARK: motion in 3D

let motion = MotionReplay(track: run.track, turns: run.turns, phone: false, measured: true, hasGap: false)
measure("motion.init one run") { s in
    let m = MotionReplay(track: run.track, turns: run.turns, phone: false, measured: true, hasGap: false)
    for p in m.trail { s.add(p.x); s.add(p.z); s.add(p.heading) }
}
func pictures(_ s: inout Sum, turning: Int?) {
    let start = motion.turns[40].start
    for i in 0..<600 {
        let t = start + Double(i % 100) * 0.018
        let p = motion.pose(at: t, turning: turning)
        s.add(p.left.tilt); s.add(p.right.tilt); s.add(p.left.turned); s.add(p.right.turned); s.add(p.left.pitch)
        let trail = motion.trail(until: t, seconds: 3.5)
        for d in MotionDash.make(trail, seconds: 3.5, width: 0.09) { s.add(d.corners[0].x); s.add(d.strength) }
    }
}
measure("motion.pictures 600, whole run") { s in pictures(&s, turning: nil) }
measure("motion.pictures 600, one turn") { s in pictures(&s, turning: 40) }

// MARK: video

let frames = (0..<18_000).map { Double($0) / 60 }
let sync = VideoSync(offset: run.track[0].t + 5, uncertainty: 0.1)
measure("video.telemetry 5 min, 60 pictures a second") { s in
    let v = VideoTelemetry(frames: frames, sync: sync, track: run.track, turnEnds: run.turns.map(\.end))
    for r in v.rows { s.add(r.distance); s.add(r.turns ?? -1); s.add(r.index ?? -1) }
}

// MARK: pistes

let maps = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../ios/Mos/Resources/Maps").standardizedFileURL
let index = try? Data(contentsOf: maps.appendingPathComponent("ski_index_at.json")), directory = index.flatMap { try? PisteDirectory(json: $0) }
if let index, let directory {
    measure("pistes.load directory", times: 3) { s in s.add((try? PisteDirectory(json: index))?.entries.count ?? 0) }
    measure("pistes.visit one run") { s in s.add(directory.visit(run.track).pistes.count) }
    measure("pistes.search") { s in for e in directory.search("hopfgarten") { s.add(e.id) } }
}

screenMeasurements(turnData: turnData, summaries: library, track: coded)

#if canImport(SQLite3)
try journalMeasurements()
try seasonMeasurements(pistes: directory)
#endif
