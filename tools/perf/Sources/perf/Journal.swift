#if canImport(SQLite3)
import Foundation
import MosCoachCore
import MosFusion

private func size(_ url: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? 0
}

private func packet(_ i: Int, _ n: inout Noise) -> Data {
    var d = Data([UInt8(i & 0xFF), UInt8(i >> 8 & 0xFF), 0, 0, 0, 0, 2, 4])
    // a moving sensor: neighbouring values are close to each other, the last bits are noise
    for k in 0..<40 {
        let wave: Double = 9000 * sin(Double(i) / 20 + Double(k)), v = Int16(clamping: Int(wave + 60 * n.unit()))
        d.append(UInt8(truncatingIfNeeded: v)); d.append(UInt8(truncatingIfNeeded: v >> 8))
    }
    return d
}

/// As the app does it: every packet when it comes, and regular calls from the timer of the recording. Takes as long as it says,
/// because the journal goes by the clock. Count what it hands to the disk from outside, see README.md.
private func live(_ j: RunJournal, seconds: Int, phone: Bool) throws {
    var n = Noise(5)
    try j.begin(epoch: Date(timeIntervalSince1970: 1_700_000_000), phone: phone)
    let track = Fixture.track(run: 0, seconds: seconds), turns = Fixture.turns(run: 0, seconds: seconds)
    let rate = phone ? 100 : 52, begin = ProcessInfo.processInfo.systemUptime
    for i in 0..<seconds * rate {
        let t = Double(i) / Double(rate), wait = begin + t - ProcessInfo.processInfo.systemUptime
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        if phone {
            var v: [Double] = [t, 0.1 * sin(t), -0.98]
            for size in [0.05, 0.3, 0.2, 0.1, 1.0, 1.2, 1.0] { v.append(size * n.unit()) }
            try j.append(.init(phone: v))
        } else {
            try j.append(.init(side: i % 2 == 0 ? .left : .right, packet: packet(i, &n), arrival: t))
        }
        if i * 10 / rate != (i + 1) * 10 / rate, i * 10 / rate < track.count { try j.append(.init(point: track[i * 10 / rate])) }
        if let turn = turns.first(where: { $0.end - track[0].t > t && $0.end - track[0].t <= t + 1 / Double(rate) }) { try j.append(.init(turn: turn)) }
        #if BEFORE
        let every = 1.0
        #else
        let every = RunJournal.flushSeconds
        #endif
        if Int(t / every) != Int((t + 1 / Double(rate)) / every) { try j.flush() }
    }
}

/// Writes recordings faster than they happen, with a commit about every 0.75 s of recording.
private func record(_ j: RunJournal, hours: Double, phone: Bool, _ first: Int) throws {
    var n = Noise(UInt64(first + 11))
    try j.begin(epoch: Date(timeIntervalSince1970: 1_700_000_000 + Double(first) * 86400), phone: phone)
    let blocks = Int(hours * 3600 / 0.75)
    let track = Fixture.track(run: first, seconds: 480), turns = Fixture.turns(run: first, seconds: 480)
    let cycle = 1440        // blocks of 0.75 s: 8 minutes down, 10 minutes up
    for b in 0..<blocks {
        let t = Double(b) * 0.75, k = b % cycle
        if phone {
            for i in 0..<75 {
                let s = t + Double(i) / 100
                var v: [Double] = [s, 0.1 * sin(s), -0.98]
                for size in [0.05, 0.3, 0.2, 0.1, 1.0, 1.2, 1.0] { v.append(size * n.unit()) }
                try j.append(.init(phone: v))
            }
        } else {
            for i in 0..<39 {
                try j.append(.init(side: i % 2 == 0 ? .left : .right, packet: packet(b * 39 + i, &n), arrival: t + Double(i) * 0.0192))
            }
        }
        if k < 640 {
            if b % 4 != 3 { try j.append(.init(point: track[min(k * 7, track.count - 1)])) }
            if k % 12 < 5, k / 3 < turns.count { try j.append(.init(turn: turns[k / 3])) }
        }
        try j.flush()
        if k == 640 { try j.flush(run: FinishedRun(summary: Fixture.summary(turns, seconds: 480), turns: turns, jumps: [], track: track), epoch: Date(timeIntervalSince1970: 1_700_000_000), id: UUID()) }
    }
}

func journalMeasurements() throws {
    guard wanted.isEmpty || wanted.contains(where: { "journal".contains($0) || $0.hasPrefix("journal") }) else { return }
    // ALTO_KEEP=folder: the journals stay there, for example to try tools/bench/journal_report.py on them
    let keep = ProcessInfo.processInfo.environment["ALTO_KEEP"]
    let folder = (keep.map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory).appendingPathComponent("alto-perf-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { if keep == nil { try? FileManager.default.removeItem(at: folder) } }
    for (name, phone) in [("boots", false), ("phone", true)] {
        let url = folder.appendingPathComponent(name + ".sqlite")
        try measure("journal.write 1 h, \(name)", times: 1) { _ in
            let j = try RunJournal(url)
            try record(j, hours: 1, phone: phone, 0)
        }
        if wanted.isEmpty || wanted.contains(where: "journal.write 1 h, \(name)".contains) {
            print("  \(name): \((size(url) + size(URL(fileURLWithPath: url.path + "-wal"))) / 1_000_000) MB for one hour")
        }
    }
    for (name, phone) in [("journal.live boots", false), ("journal.live phone", true)] where wanted.contains(name) {
        let url = folder.appendingPathComponent("live.sqlite")
        try live(RunJournal(url), seconds: 120, phone: phone)
        print("  \(name): \(size(url) / 1000) kB for two minutes")
    }
    // a whole season that nobody cleaned up: the start of the app only needs the tail
    let url = folder.appendingPathComponent("season.sqlite")
    guard wanted.isEmpty || wanted.contains(where: "journal.recover".contains) else { return }
    do {
        let j = try RunJournal(url)
        for d in 0..<8 { try record(j, hours: 1.5, phone: false, d); try j.flush(end: true) }
        _ = try j.forget(RunMark(id: UUID(), start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 1)))
    }
    print("  season: \(size(url) / 1_000_000) MB")
    try measure("journal.recover nothing open, 12 h stored", times: 3) { s in s.add(try RunJournal(url).recover().count) }
    do { try record(RunJournal(url), hours: 0.5, phone: false, 9) }
    try measure("journal.recover half an hour open", times: 3) { s in
        for e in try RunJournal(url).recover() { s.add(e.run.track.count); s.add(e.run.turns.count); s.add(e.run.summary.distance) }
    }
}
#endif
