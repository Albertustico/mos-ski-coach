#if canImport(SQLite3)
import Foundation
import MosCoachCore
import MosFusion
import MosMapCore

/// Highest memory use of the process so far in MB. Linux only, 0 elsewhere.
private func peak() -> Int {
    guard let text = try? String(contentsOfFile: "/proc/self/status", encoding: .utf8),
          let line = text.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM") }) else { return 0 }
    return (line.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) } ?? 0) / 1000
}

// Work over all runs of long seasons: the map of everything skied, the backup, its import and what the coach learns from it.
func seasonMeasurements(pistes: PisteDirectory?) throws {
    guard wanted.isEmpty || wanted.contains(where: { $0.hasPrefix("long") }) else { return }
    let count = 500, day = Date(timeIntervalSince1970: 1_700_000_000)
    let samples = (0..<8).map { Fixture.run($0, seconds: 480) }, tracks = samples.map { StoredRun.data($0.track) }
    let runs = (0..<count).map { i -> TransferRun in
        let f = samples[i % samples.count], start = day.addingTimeInterval(Double(i / 20) * 86400 + Double(i % 20) * 1100)
        let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", i))!
        return TransferRun(session: String(i / 20), sessionStart: start, sessionEnd: nil, number: i % 20 + 1, start: start, end: start.addingTimeInterval(480), summary: f.summary,
                           stored: StoredRun.data(f.summary, id: id, zone: "Europe/Vienna"), track: tracks[i % samples.count], turns: f.turns.map { .init(start: $0.start, isRight: $0.isRight, maxEdge: $0.maxEdge, duration: $0.duration, metrics: StoredRun.data($0)) })
    }
    print("  \(count) runs, \(peak()) MB")

    measure("long.skied map, 500 runs", times: 3) { s in
        let lines = SkiedLines.thinned(runs.flatMap { SkiedLines.of(StoredTrack($0.track).points) })
        s.add(lines.count)
        for p in lines.joined() { s.add(p.lat); s.add(p.lon) }
    }
    measure("long.marks of 500 runs", times: 5) { s in for r in runs { s.add(r.mark.id?.uuidString.count ?? 0) } }
    let marks = runs.map(\.mark)
    measure("long.learned, which of 500 are open", times: 3) { s in
        var learned = LearnedRuns(since: .distantPast)
        for m in marks { _ = learned.admit(m) }
        s.add(learned.pending(marks).count)
    }
    if let pistes {
        let input = runs.map { PisteRunInput(id: $0.mark.id!.uuidString, start: $0.start, summary: StoredRun.summary($0.summary)!, turns: $0.turns.map(\.metrics), track: $0.track, notedSnow: []) }
        measure("long.pistes, history of 500 runs", times: 1) { s in s.add(PisteProgress.histories(input, directory: pistes).count) }
        measure("long.pistes, only the matches kept", times: 3) { s in s.add(PisteProgress.histories(input.compactMap { PisteProgress.Match($0, directory: pistes) }).count) }
    }

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("alto-perf-\(UUID().uuidString).altobackup")
    defer { try? FileManager.default.removeItem(at: url) }
    try measure("long.backup write", times: 3) { s in
        let w = try BackupFile.Writer(url), e = PropertyListEncoder()
        e.outputFormat = .binary
        try w.add(.header, e.encode(DataTransfer.Header(created: day)))
        for r in runs { try w.add(.run, e.encode(r)) }
        try w.finish()
    }
    print("  backup \(((try? Data(contentsOf: url, options: .mappedIfSafe).count) ?? 0) / 1_000_000) MB")
    var transfer: DataTransfer?
    try measure("long.backup check", times: 3) { s in
        transfer = try DataTransfer([url])
        s.add(transfer!.runs.count)
    }
    print("  peak \(peak()) MB")
    guard let transfer else { return }
    measure("long.import, compare with 500 runs here", times: 3) { s in
        s.add(transfer.runs.filter { r in !marks.contains { TransferRun.same($0, r) } }.count)
    }
    try measure("long.import, read the file", times: 3) { s in
        var reader = transfer.reader()[0]
        while let next = try reader.next() { s.add(next.run!.turns.count); s.add(next.run!.track.count) }
    }
    let suite = "alto-perf-\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    TransferCredit(defaults).add(marks)
    measure("long.import, which runs get credit", times: 1) { s in
        s.add(TransferCredit(defaults).among(marks).count)
    }
    try measure("long.coach learns 500 runs", times: 1) { s in
        var agent = AdaptiveCoachAgent(profile: RiderProfile(since: .distantPast))
        for (r, mark) in zip(runs, marks) {
            let turns = r.turns.map { (try? JSONDecoder().decode(TurnMetrics.self, from: $0.metrics)) ?? TurnMetrics() }
            agent.learn(turns, of: StoredRun.summary(r.summary)!, mark: mark, afternoon: false)
        }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        s.add(try e.encode(agent.profile))
    }
}
#endif
