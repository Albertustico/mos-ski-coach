#if canImport(SQLite3)
import Foundation
@testable import MosCoachCore
import MosFusion
import MosMapCore
import SQLite3
import XCTest

final class DataTransferTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private let day = Date(timeIntervalSince1970: 1_770_000_000.123)
    private func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
    private func turn(_ t: Double) -> TurnMetrics { var m = TurnMetrics(); m.start = t; m.duration = 1; m.maxEdge = 40; m.reliable = true; return m }
    private func finished(_ t: Double) -> FinishedRun {
        var s = RunSummary(turns: [turn(t), turn(t + 1)])
        s.start = t; s.end = t + 60
        return FinishedRun(summary: s, turns: [turn(t), turn(t + 1)], jumps: [], track: (0..<5).map { TrackPoint(t: t + Double($0), lat: 47 + Double($0) / 1e4, lon: 12, speed: 8, alt: 1500, edgeLeft: 0, edgeRight: 0, g: 1) })
    }
    private func run(_ t: Double, id: UUID? = UUID()) -> TransferRun {
        let f = finished(t)
        return TransferRun(session: "1", sessionStart: day, sessionEnd: nil, number: 1, start: day.addingTimeInterval(t), end: day.addingTimeInterval(t + 60), summary: f.summary,
                           stored: StoredRun.data(f.summary, id: id), track: StoredRun.data(f.track), turns: f.turns.map(TransferRun.Turn.init))
    }
    private func backup(_ name: String = "a", runs: [TransferRun], version: Int = 1, created: Date? = nil, more: (BackupFile.Writer) throws -> Void = { _ in }) throws -> URL {
        let url = file(name), w = try BackupFile.Writer(url), e = PropertyListEncoder()
        var h = DataTransfer.Header(created: created ?? day)
        h.version = version
        try w.add(.header, e.encode(h))
        for r in runs { try w.add(.run, e.encode(r)) }
        try more(w)
        try w.finish()
        return url
    }
    private func problem(_ urls: URL...) -> BackupFile.Problem? {
        do { _ = try DataTransfer(urls); return nil } catch { return error as? BackupFile.Problem }
    }

    // MARK: the backup

    func testNewestMetadataPerFieldRegardlessOfSelectionOrder() throws {
        let old = try backup("old", runs: [run(0)]) {
            try $0.add(.settings, SettingsTransfer.data(["name": "old"]))
            try $0.add(.coach, Data([1]))
            try $0.add(.notes, Data([2]))
        }
        let new = try backup("new", runs: [run(600)], created: day.addingTimeInterval(60)) {
            try $0.add(.settings, SettingsTransfer.data(["name": "new"]))
            try $0.add(.coach, Data([3]))
        }
        for urls in [[old, new], [new, old]] {
            let t = try DataTransfer(urls)
            XCTAssertEqual(SettingsTransfer.read(try XCTUnwrap(t.settings))?["name"] as? String, "new")
            XCTAssertEqual(t.coach, Data([3]))
            XCTAssertEqual(t.notes, Data([2]))
            XCTAssertEqual(t.runs.count, 2)
        }
    }

    func testABackupIsReadCompletely() throws {
        let runs = [run(0), run(600)]
        let url = try backup(runs: runs) {
            try $0.add(.settings, SettingsTransfer.data(["name": "A", "sensor.left": "x", "AppleLanguages": ["de"]]))
            try $0.add(.photo, PropertyListEncoder().encode(DataTransfer.Photo(day: "2027-02-13", name: "1-A.photo", data: Data([1]))))
        }
        let t = try DataTransfer([url])
        XCTAssertEqual(t.runs, runs.map(\.mark))
        XCTAssertEqual([t.complete, t.photos, t.tracks, t.unreadable], [2, 1, 0, 0])
        XCTAssertEqual(SettingsTransfer.read(try XCTUnwrap(t.settings))?.keys.sorted(), ["name"], "a sensor has another name on every iPhone")
        var reader = t.reader()[0]
        let first = try XCTUnwrap(reader.next()?.run)
        XCTAssertEqual(first.summary, runs[0].summary)
        XCTAssertEqual(first.track, runs[0].track)
        XCTAssertEqual(first.turns.map(\.metrics), runs[0].turns.map(\.metrics))
    }

    /// Cut off anywhere, or one byte changed anywhere: nothing of it is used.
    func testNoDamagedBackupIsAccepted() throws {
        let whole = try Data(contentsOf: backup(runs: [run(0)]) { try $0.add(.notes, Data("{}".utf8)) }), url = file("b")
        for n in stride(from: 8, to: whole.count, by: 3) {
            try whole.prefix(n).write(to: url)
            XCTAssertEqual(problem(url), .damaged, "\(n) of \(whole.count)")
        }
        for at in stride(from: 8, to: whole.count, by: 5) {
            var bad = whole
            bad[at] ^= 1
            try bad.write(to: url)
            XCTAssertEqual(problem(url), .damaged, "byte \(at)")
        }
        try (whole + [0]).write(to: url)
        XCTAssertEqual(problem(url), .damaged)
    }

    func testAMissingRecordIsSeen() throws {
        let a = try Data(contentsOf: backup("a", runs: [run(0), run(600)])), b = try Data(contentsOf: backup("b", runs: [run(0)])), url = file("c")
        // the records of one with the end of the other
        try (b.dropLast(17) + a.suffix(17)).write(to: url)
        XCTAssertEqual(problem(url), .damaged)
    }

    func testOtherFilesAreRefused() throws {
        XCTAssertEqual(problem(try backup(runs: [run(0)], version: 2)), .newerVersion)
        for (i, text) in ["", "hello", "{\"version\":1}", "[]", "SQLite format 3"].enumerated() {
            let url = file("x\(i)")
            try Data(text.utf8).write(to: url)
            XCTAssertNotNil(problem(url), text)
        }
        let good = try backup("good", runs: [run(0)])
        XCTAssertNotNil(problem(good, file("x1")), "one bad file and nothing is taken over")
    }

    // MARK: files of the first version

    private func journal(_ use: (RunJournal) throws -> Void) throws -> URL {
        let j = try RunJournal(file("journal"))
        try use(j)
        return try j.snapshot(into: ExportFiles(root: file("copies")))
    }

    func testTheJournalBringsEveryRunThatWasNotDeleted() throws {
        let ids = (0..<4).map { _ in UUID() }
        let url = try journal { j in
            for (n, id) in ids.enumerated() {
                if n % 2 == 0 { try j.begin(epoch: day, phone: false, zone: "Europe/Vienna") }
                try j.append(.init(side: .left, packet: Data([1])))
                try j.flush(run: finished(Double(n) * 600), epoch: day, id: id, end: n % 2 == 1)
            }
            try j.forget(RunMark(id: ids[1], start: day.addingTimeInterval(600), end: day.addingTimeInterval(660)))
        }
        let t = try DataTransfer([url])
        XCTAssertEqual(t.runs.map(\.id), [ids[0], ids[2], ids[3]])
        XCTAssertEqual(t.unreadable, 0)
        XCTAssertFalse(t.hasSettings)
        var reader = t.reader()[0], runs = [TransferRun]()
        while let r = try reader.next() { runs.append(try XCTUnwrap(r.run)) }
        XCTAssertEqual(runs.map(\.number), [1, 1, 2])
        XCTAssertEqual(runs[1].session, runs[2].session)
        XCTAssertNotEqual(runs[0].session, runs[1].session)
        XCTAssertEqual(StoredTrack(runs[0].track).points.count, 5)
        XCTAssertEqual(runs[0].turns.count, 2)
        XCTAssertEqual(StoredRun.timeZone(runs[0].summary), "Europe/Vienna")
    }

    /// Journals from before runs had an ID: a new one at every reading would make another run of it each time.
    func testARunWithoutIDStaysTheSameRun() throws {
        let url = try journal { j in try j.begin(epoch: day, phone: false); try j.flush(run: finished(0), epoch: day, id: nil, end: true) }
        let a = try DataTransfer([url]).runs, b = try DataTransfer([url]).runs
        XCTAssertEqual(a.count, 1)
        XCTAssertNil(a[0].id)
        XCTAssertTrue(TransferRun.same(a[0], b[0]))
        XCTAssertEqual(try DataTransfer([url, url]).runs.count, 1)
    }

    /// The best values of a transfer that has stopped are not lost.
    func testRunsWaitUntilTheyAreCounted() throws {
        let suite = "TransferCredit", d = try XCTUnwrap(UserDefaults(suiteName: suite))
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        let a = run(0).mark, b = run(600).mark
        TransferCredit(d).add([])
        XCTAssertFalse(TransferCredit(d).isWaiting)
        TransferCredit(d).add([a])
        TransferCredit(d).add([a, b])          // the next try
        XCTAssertEqual(TransferCredit(d).among([b, run(1200).mark, a]), [b, a], "in the given order, and a run of this iPhone is not counted again")
        TransferCredit(d).done()
        XCTAssertFalse(TransferCredit(d).isWaiting)
    }

    func testADamagedJournalIsRefusedAndNotTouched() throws {
        let whole = try Data(contentsOf: journal { j in
            try j.begin(epoch: day, phone: false)
            for n in 0..<20 { try j.flush(run: finished(Double(n) * 600), epoch: day, id: UUID(), end: true) }
        }), url = file("cut")
        for part in [0.3, 0.6, 0.95] {
            let cut = whole.prefix(Int(Double(whole.count) * part))
            try cut.write(to: url)
            XCTAssertEqual(problem(url), .damaged)
            XCTAssertEqual(try Data(contentsOf: url), cut)
        }
    }

    /// As `MosStore.export()` writes it: whole seconds, no ID, values that were not measured are null.
    private func list(_ rows: [(t: Double, number: Int, answer: Bool?, skis: String?)]) throws -> Data {
        let iso = ISO8601DateFormatter()
        return try JSONEncoder().encode(rows.map { r -> JSONValue in
            var s = finished(r.t).summary
            s.confirmed = r.answer; s.baselineIQ = 120
            var o = [String: JSONValue]()
            o["start"] = .string(iso.string(from: day.addingTimeInterval(r.t))); o["end"] = .string(iso.string(from: day.addingTimeInterval(r.t + 60)))
            o["number"] = .int(r.number); o["summary"] = try s.known(); o["timeZone"] = .string("Europe/Vienna")
            if let skis = r.skis { o["recording"] = .object(["start": .string(iso.string(from: day.addingTimeInterval(-60))), "skis": .string(skis)]) }
            return .object(o)
        })
    }

    func testTheListOfRunsHasValuesButNoTrack() throws {
        let url = file("list.json")
        try list([(0, 1, nil, "Blue"), (600, 2, false, "Blue"), (4000, 1, nil, nil)]).write(to: url)
        let t = try DataTransfer([url])
        XCTAssertEqual([t.runs.count, t.complete], [3, 0])
        var reader = t.reader()[0], all = [(run: TransferRun, said: DataTransfer.Said)]()
        while let r = try reader.next() { all.append((try XCTUnwrap(r.run), r.said)) }
        XCTAssertEqual(all[0].run.session, all[1].run.session)
        XCTAssertNotEqual(all[1].run.session, all[2].run.session)
        XCTAssertEqual(all[0].said.equipment?.skis, "Blue")
        XCTAssertNil(all[2].said.equipment)
        XCTAssertEqual(StoredRun.summary(all[1].run.summary)?.confirmed, false)
        XCTAssertEqual(StoredRun.summary(all[0].run.summary)?.turnCount, 2)
        XCTAssertEqual(StoredTrack(all[0].run.track).status, .missing, "said as it is, not as a run without GPS")
        // the same runs in the journal: every one counts once
        let ids = [UUID(), UUID(), UUID()], times = [0.0, 600, 4000]
        let j = try journal { j in try j.begin(epoch: day, phone: false); for (id, x) in zip(ids, times) { try j.flush(run: finished(x), epoch: day, id: id, end: true) } }
        let both = try DataTransfer([url, j])
        XCTAssertEqual(both.runs.map(\.id), ids, "the journal comes first, it knows more")
        XCTAssertEqual(both.complete, 3)
        // cut off
        let data = try Data(contentsOf: url)
        for n in [1, data.count / 2, data.count - 1] {
            try data.prefix(n).write(to: file("cut.json"))
            XCTAssertEqual(problem(file("cut.json")), .damaged)
        }
    }

    /// The list was made before the rider deleted a run, the journal afterwards. Also an older backup does not bring it back.
    func testNoOlderFileBringsADeletedRunBack() throws {
        let ids = [UUID(), UUID()], url = file("list.json")
        try list([(0, 1, nil, nil), (600, 2, true, nil)]).write(to: url)
        let j = try journal { j in
            try j.begin(epoch: day, phone: false)
            for (n, id) in ids.enumerated() { try j.flush(run: finished(Double(n) * 600), epoch: day, id: id, end: true) }
            try j.forget(RunMark(id: ids[1], start: day.addingTimeInterval(600), end: day.addingTimeInterval(660)))
        }
        for urls in [[j, url], [url, j], [j, try backup(runs: [run(0, id: ids[0]), run(600, id: ids[1])])]] {
            let t = try DataTransfer(urls)
            XCTAssertEqual(t.runs.map(\.id), [ids[0]])
            XCTAssertEqual([t.leftOut, t.onlyInJournal, t.onlyInList], [1, 0, 0])
        }
    }

    /// A run that is only in one of the two files is neither deleted nor lost, and the rider hears that they differ.
    func testFilesThatDoNotBelongTogetherAreNamed() throws {
        let url = file("list.json")
        try list([(0, 1, nil, nil), (5000, 2, false, nil), (9000, 1, nil, nil)]).write(to: url)
        let j = try journal { j in
            try j.begin(epoch: day, phone: false)
            for n in [0.0, 600, 700] { try j.flush(run: finished(n), epoch: day, id: UUID(), end: true) }
        }
        let t = try DataTransfer([url, j])
        XCTAssertEqual([t.runs.count, t.complete, t.onlyInJournal, t.onlyInList, t.leftOut, t.unclear], [5, 3, 2, 2, 0, 0])
        // tracks are counted over all files
        XCTAssertEqual(try DataTransfer([j, backup(runs: [run(20000), run(21000)])]).complete, 5)
    }

    /// The same second at start and end, but other turns: that proves nothing.
    func testARunThatFitsOnlyByTimeIsNamed() throws {
        var other = finished(0)
        other.summary.turnCount = 9
        let url = file("list.json"), j = try journal { j in try j.begin(epoch: day, phone: false); try j.flush(run: other, epoch: day, id: UUID(), end: true) }
        try list([(0, 1, false, "Blue")]).write(to: url)
        let t = try DataTransfer([url, j])
        XCTAssertEqual([t.runs.count, t.unclear], [1, 1])
        // the ID decides alone
        let known = t.runs[0]
        let plan = t.plan(here: [.init(known, turns: 1)], deletedHere: [])
        XCTAssertEqual([plan.new.count, plan.unclear.count], [0, 1])
    }

    /// All orders of the given runs, each in a file of its own and all in one.
    private func plans(_ runs: [TransferRun], here: [TransferPlan.Known] = [], gone: [RunMark] = []) throws -> [TransferPlan] {
        func orders<T>(_ a: [T]) -> [[T]] { a.isEmpty ? [[]] : a.indices.flatMap { i in var b = a; let x = b.remove(at: i); return orders(b).map { [x] + $0 } } }
        var n = 0
        return try orders(runs).flatMap { all in
            n += 1
            return [try DataTransfer(all.enumerated().map { try backup("o\(n)-\($0)", runs: [$1]) }), try DataTransfer([backup("o\(n)", runs: all)])].map { $0.plan(here: here, deletedHere: gone) }
        }
    }
    private func cut(_ r: TransferRun, id: UUID?, _ from: Double, _ to: Double) -> TransferRun {
        var r = r, s = StoredRun.summary(r.summary)!
        s.interrupted = true; s.start += from; s.end = s.start - from + to
        r.start = r.start.addingTimeInterval(from); r.end = day.addingTimeInterval(s.end)
        r.summary = StoredRun.data(s, id: id)
        return r
    }

    /// Astra's audit: a part without an ID lies in two runs. Which of them it was nobody knows, whatever comes first.
    func testTheOrderOfTheFilesDoesNotMatter() throws {
        let a = UUID(), b = UUID(), runs = [run(0, id: a), run(20, id: b)], part = cut(run(0, id: nil), id: nil, 15, 55)
        for p in try plans(runs + [part]) {
            XCTAssertEqual(Set(p.new.map(\.id)), [a, b])
            XCTAssertEqual(p.unclear, [part.mark])
        }
        // with one of the two it is clear, unless other turns were counted
        for p in try plans([runs[0], part]) { XCTAssertEqual([p.new.count, p.unclear.count], [1, 0]) }
        var other = part
        other.turnCount = 1
        for p in try plans([runs[0], other]) { XCTAssertEqual([p.new.count, p.unclear.count], [1, 1]) }
    }

    /// A run here without an ID, and two of that time in the file: before, both went into it and one was gone.
    func testTwoRunsNeverGoIntoOne() throws {
        let runs = [run(0), run(0)], old = RunMark(id: nil, start: day, end: day.addingTimeInterval(60))
        for p in try plans(runs, here: [.init(old, turns: 2)]) {
            XCTAssertEqual(p.new, [])
            XCTAssertEqual(p.unclear.count, 2)
            XCTAssertFalse(p.coversHere)
        }
        for p in try plans([runs[0]], here: [.init(old, turns: 2)]) {
            XCTAssertEqual([p.new.count, p.unclear.count], [0, 0])
            XCTAssertEqual(p.groups.map(\.status), [.here(0)])
        }
        // two IDs with the same times stay two runs
        for p in try plans(runs) { XCTAssertEqual([p.new.count, p.unclear.count], [2, 0]) }
    }

    /// The journal gave a run that was cut off an ID of its own, an older backup has it whole with the first one.
    func testARebuiltRunIsNamedBesideTheWholeOne() throws {
        let whole = run(0), part = cut(run(0), id: UUID(), 5, 40)
        for p in try plans([whole], here: [.init(part.mark, turns: 1)]) {
            XCTAssertEqual([p.new.count, p.unclear.count, p.betterThanHere], [0, 1, 1])
            XCTAssertFalse(p.coversHere, "its settings stay")
            let text = try XCTUnwrap(UnclearRuns.text(p.unclear, betterThanHere: p.betterThanHere))
            XCTAssertTrue(text.hasPrefix("1 run (") && text.contains("delete the run at that time here"), text)
        }
        // after the rider has deleted the part, the whole one comes
        for p in try plans([whole], gone: [part.mark]) { XCTAssertEqual(p.new.map(\.id), [whole.mark.id]) }
        for p in try plans([part], here: [.init(whole.mark, turns: 2)]) { XCTAssertEqual([p.new.count, p.unclear.count, p.betterThanHere], [0, 1, 0]) }
        // both only in files: the whole one is taken
        for p in try plans([whole, part]) where p.groups.count == 2 && !p.unclear.isEmpty { XCTAssertEqual(p.new.map(\.id), [whole.mark.id]) }
        XCTAssertTrue(try DataTransfer([backup("x", runs: [part]), backup("y", runs: [whole])]).runs.map(\.id) == [whole.mark.id])
        // the run after it is another one
        for p in try plans([run(60)], here: [.init(part.mark, turns: 1)]) { XCTAssertEqual([p.new.count, p.unclear.count], [1, 0]) }
    }

    func testTheSameFileTwiceGivesNothingNew() throws {
        for id in [UUID(), nil] {
            for unknown in [nil, true] {
                var r = run(0, id: id), s = StoredRun.summary(r.summary)!
                s.dayUnknown = unknown
                r.summary = StoredRun.data(s, id: id)
                let t = try DataTransfer([backup(runs: [r])])
                XCTAssertEqual(t.runs.count, 1)
                let again = t.plan(here: t.runs.map { .init($0, turns: 2) }, deletedHere: [])
                XCTAssertEqual(again.new, [], "\(String(describing: id)) \(String(describing: unknown))")
                XCTAssertEqual(again.unclear.count, id == nil && unknown == true ? 1 : 0)
                XCTAssertEqual(again.coversHere, id != nil || unknown != true, "a stopped import goes on with its settings")
            }
        }
    }

    /// The comparison runs beside the screen's own work, also after many seasons.
    func testManyRunsAreComparedQuickly() throws {
        let entries = (0..<3000).map { n in TransferPlan.Entry(source: 0, run: .init(RunMark(id: n % 5 == 0 ? nil : UUID(), start: day.addingTimeInterval(Double(n) * 600), end: day.addingTimeInterval(Double(n) * 600 + 60)), turns: 20), isComplete: true) }
        let begun = Date(), p = TransferPlan(entries, here: entries.map(\.run), deletedHere: [], deletedThere: [])
        XCTAssertEqual([p.new.count, p.unclear.count], [0, 0])
        XCTAssertTrue(p.coversHere)
        let took = Date().timeIntervalSince(begun)
        print("compared in \(took) s")
        XCTAssertLessThan(took, 20)
        XCTAssertEqual(TransferPlan(entries, here: [], deletedHere: [], deletedThere: []).new.count, 3000)
    }

    /// The data export of this version names the runs, that of an earlier one does not.
    func testTheListOfRunsCarriesTheirIDs() throws {
        let id = UUID(), url = file("ids.json")
        var row: [String: JSONValue] = ["start": .string("2027-02-13T10:00:00Z"), "end": .string("2027-02-13T10:01:00Z"), "number": .int(1), "summary": try finished(0).summary.known()]
        try JSONEncoder().encode([JSONValue.object(row)]).write(to: url)
        XCTAssertNil(try DataTransfer([url]).runs[0].id)
        row["runID"] = .string(id.uuidString)
        try JSONEncoder().encode([JSONValue.object(row)]).write(to: url)
        XCTAssertEqual(try DataTransfer([url]).runs.map(\.id), [id])
    }

    func testSensorsAreOnlyAddedToTheSameRun() throws {
        let used = [SensorUsed(side: .left, id: UUID(), firmware: "2.2", rate: 104)], plain = StoredRun.data(finished(0).summary, id: UUID())
        var other = finished(0).summary
        other.sensors = used
        XCTAssertNil(StoredRun.completed(plain, from: other))
        let new = try XCTUnwrap(StoredRun.completed(plain, from: other, sameID: true))
        XCTAssertEqual(StoredRun.summary(new)?.sensors, used)
        XCTAssertEqual(StoredRun.runID(new), StoredRun.runID(plain))
        var mine = other
        mine.sensors = [SensorUsed(side: .right)]
        XCTAssertNil(StoredRun.completed(StoredRun.data(mine, id: UUID()), from: other, sameID: true), "what is known stays")
    }

    /// The summary is damaged, but what it still says about its day counts.
    func testADamagedRunKeepsThatItsDayIsUnknown() throws {
        var s = finished(0).summary
        s.dayUnknown = true
        guard case .object(var o) = try s.known() else { return XCTFail() }
        o["turnCount"] = .string("?")
        XCTAssertEqual(StoredRun.summary(try JSONEncoder().encode(JSONValue.object(o)))?.dayUnknown, nil)
        XCTAssertEqual(StoredRun.remains(try JSONEncoder().encode(JSONValue.object(o)), columns: RunSummary()).dayUnknown, true)
    }

    /// The journal was locked at STOP and has the run only as rows, the database has it whole: one run, in the richer version.
    func testARunRebuiltFromTheJournalIsTheWholeOneInTheOtherFile() throws {
        var cut = finished(0)
        cut.summary.interrupted = true; cut.summary.end = 56; cut.summary.turnCount = 1
        let j = try journal { j in
            try j.begin(epoch: day, phone: false)
            try j.flush(run: cut, epoch: day, id: nil, end: true)
            try j.flush(run: finished(600), epoch: day, id: UUID(), end: true)
        }
        let url = file("list.json"), id = UUID()
        try list([(0, 1, nil, nil), (600, 2, nil, nil)]).write(to: url)
        for urls in [[url, j], [j, url]] {
            let t = try DataTransfer(urls)
            XCTAssertEqual([t.runs.count, t.onlyInJournal, t.onlyInList], [2, 0, 0])
        }
        let t = try DataTransfer([j, backup(runs: [run(0, id: id)])])
        XCTAssertEqual([t.runs.count, t.runs.filter { $0.id == id }.count], [2, 1])
        // alone it still comes, and beside a run that only touches it as well
        XCTAssertEqual(try DataTransfer([j]).runs.count, 2)
        XCTAssertEqual(try DataTransfer([j, backup(runs: [run(50)])]).runs.count, 3)
        // two whole runs are only the same with the same times
        let a = RunMark(id: nil, start: day, end: day.addingTimeInterval(60)), b = RunMark(id: nil, start: day, end: day.addingTimeInterval(56))
        XCTAssertFalse(TransferRun.same(a, b))
    }

    /// The sensors of a run come along in every kind of file, and an earlier file stays unknown.
    func testWhatARunWasRecordedWithTravels() throws {
        let left = SensorUsed(side: .left, id: UUID(), firmware: "2.2", rate: 104), right = SensorUsed(side: .right, id: UUID(), firmware: "2.3")
        var known = finished(0)
        known.summary.sensors = [left, right]
        let id = UUID(), old = UUID()
        let j = try journal { j in
            try j.begin(epoch: day, phone: false)
            try j.flush(run: known, epoch: day, id: id, end: true)
            try j.flush(run: finished(600), epoch: day, id: old, end: true)
        }
        var r = run(0, id: id)
        r.summary = StoredRun.data(known.summary, id: id, zone: "Europe/Vienna")
        let l = file("list.json"), row: [String: JSONValue] = ["start": .string("2027-02-13T10:00:00Z"), "end": .string("2027-02-13T10:01:00Z"), "number": .int(1), "summary": try known.summary.known()]
        try JSONEncoder().encode([JSONValue.object(row)]).write(to: l)
        for url in [j, try backup(runs: [r]), l] {
            var reader = try DataTransfer([url]).reader()[0], found = [RunSummary]()
            while let n = try reader.next() { if let d = n.run?.summary, let s = StoredRun.summary(d) { found.append(s) } }
            XCTAssertEqual(found.filter { $0.sensors == [left, right] }.count, 1, url.lastPathComponent)
            XCTAssertTrue(found.allSatisfy { $0.sensors == nil || $0.sensors == [left, right] })
        }
        XCTAssertEqual(known.summary.recordedWith, "Recorded with boot sensors, firmware 2.2 and 2.3, 104 Hz and unknown rate")
        XCTAssertEqual(finished(0).summary.recordedWith, "Recorded with boot sensors, firmware and rate unknown")
        XCTAssertEqual(try finished(0).summary.known()["sensors"], .null)
        // a run of an earlier version has no such value, and nothing is added to it by another file
        let plain = StoredRun.data(finished(0).summary)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("sensors"))
        XCTAssertNil(StoredRun.summary(plain)?.sensors)
        XCTAssertNil(StoredRun.completed(plain, from: known.summary))
    }

    /// Rows before the end of the app hold the sensors too, each run its own, also after the raw data was deleted.
    func testACutOffRunKeepsItsSensors() throws {
        let a = SensorUsed(side: .left, firmware: "2.2", rate: 104), b = SensorUsed(side: .left, firmware: "3.0", rate: 208)
        let url = file("rows")
        do {
            let j = try RunJournal(url)
            try j.begin(epoch: day, phone: false)
            try j.append(.init(sensors: [a]))
            try j.append(.init(turn: turn(1)))
            try j.flush(run: finished(1), epoch: day, id: UUID())
            for t in [100.0, 102] { try j.append(.init(turn: turn(t))) }
            try j.append(.init(sensors: [b]))
            try j.flush()
        }
        let runs = try RunJournal(url).recover().map(\.run.summary)
        XCTAssertEqual(runs.map(\.sensors), [nil, [b]])
        let j = try RunJournal(url)
        try j.flush(end: true)
        try j.removeRawRecords()
        XCTAssertEqual(try j.recover().count, 0)
    }

    /// The journal was copied before Alto was started again. The copy is only read, and with the next one the run is not there twice.
    func testACutOffRunInSingleRowsComesAlong() throws {
        let live = file("journal"), files = ExportFiles(root: file("copies")), id = UUID()
        func copy(_ j: RunJournal, _ name: String) throws -> URL {
            let to = file(name)
            try FileManager.default.copyItem(at: j.snapshot(into: files), to: to)
            return to
        }
        let j = try RunJournal(live)
        try j.begin(epoch: day, phone: false)
        try j.append(.init(side: .left, packet: Data([1, 2])))
        try j.flush(run: finished(0), epoch: day, id: id)
        for p in finished(600).track { try j.append(.init(point: p)) }
        for t in [601.0, 602] { try j.append(.init(turn: turn(t))) }
        try j.flush()
        let early = try copy(j, "early.sqlite"), bytes = try Data(contentsOf: early)
        let a = try DataTransfer([early])
        XCTAssertEqual([a.runs.count, a.complete, a.unreadable], [2, 2, 0])
        XCTAssertEqual(a.runs.map(\.id), [id, nil])
        XCTAssertEqual(try Data(contentsOf: early), bytes)
        // the next start of Alto
        let again = try RunJournal(live)
        XCTAssertEqual(try again.recover().count, 2)
        try again.flush(end: true)
        let late = try copy(again, "late.sqlite")
        XCTAssertEqual(try DataTransfer([late]).runs.count, 2)
        XCTAssertEqual(try DataTransfer([early, late]).runs.count, 2)
        XCTAssertEqual(try DataTransfer([early, backup(runs: [run(0, id: id), run(600)])]).runs.count, 2)
        // deleted before the copy
        try j.forget(a.runs[1])
        XCTAssertEqual(try DataTransfer([copy(j, "gone.sqlite")]).runs.map(\.id), [id])
    }

    func testOnlySensorsThatMeasuredInTheRunCount() {
        let id = UUID(), a = SensorUsed(side: .left, id: id, firmware: "2.2"), full = SensorUsed(side: .left, id: id, firmware: "2.2", rate: 104)
        let other = SensorUsed(side: .left, id: UUID(), firmware: "2.2", rate: 104), right = SensorUsed(side: .right, id: UUID(), firmware: "2.2", rate: 104)
        var list = [SensorUsed]()
        XCTAssertTrue(SensorUsed.note(a, in: &list, running: false))
        XCTAssertFalse(SensorUsed.note(a, in: &list, running: false))
        XCTAssertTrue(SensorUsed.note(full, in: &list, running: true), "the rate came later")
        XCTAssertFalse(SensorUsed.note(a, in: &list, running: true))
        XCTAssertTrue(SensorUsed.note(right, in: &list, running: false))
        XCTAssertEqual(list, [full, right])
        XCTAssertTrue(SensorUsed.note(other, in: &list, running: true))
        XCTAssertEqual(list, [full, right, other], "changed during the run")
        list = [full, right]
        XCTAssertTrue(SensorUsed.note(other, in: &list, running: false))
        XCTAssertEqual(list, [right, other], "changed on the lift")
    }

    /// Only what is damaged for certain is replaced from the backup.
    func testABackupMendsOnlyWhatIsDamaged() throws {
        let good = run(0), whole = good.summary, cut = Data(whole.dropLast(30))
        XCTAssertEqual(StoredRun.mended(cut, from: whole), whole)
        XCTAssertNil(StoredRun.mended(whole, from: run(0).summary), "readable, so it stays")
        XCTAssertNil(StoredRun.mended(cut, from: cut))
        XCTAssertNil(StoredRun.mended(Data(#"{"turnCount":"new"}"#.utf8), from: whole), "perhaps from a newer Alto")
        let answered = try XCTUnwrap(StoredRun.summary(cut, confirmed: false))
        let mended = try XCTUnwrap(StoredRun.mended(answered, from: whole))
        XCTAssertEqual(StoredRun.summary(mended)?.confirmed, false, "the answer given here stays")
        XCTAssertEqual(StoredRun.runID(mended), StoredRun.runID(whole))
        XCTAssertEqual(StoredRun.summary(mended)?.scoreVersion, StoredRun.summary(whole)?.scoreVersion)
        let broken = Data(good.track.dropLast(20))
        XCTAssertEqual(StoredTrack(broken).status, .damaged)
        XCTAssertEqual(StoredRun.mended(track: broken, from: good.track), good.track)
        XCTAssertEqual(StoredRun.mended(track: Data(), from: good.track), good.track)
        XCTAssertNil(StoredRun.mended(track: good.track, from: run(0).track))
        XCTAssertNil(StoredRun.mended(track: broken, from: broken))
    }

    /// Reading writes nothing, and a database of another app does not become an empty journal.
    func testFilesAreOnlyRead() throws {
        func database(_ name: String, _ sql: String) throws -> URL {
            let url = file(name)
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open(url.path, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
            return url
        }
        let good = try journal { j in try j.begin(epoch: day, phone: false); try j.flush(run: finished(0), epoch: day, id: UUID(), end: true) }
        let foreign = [try database("other", "CREATE TABLE pets(name TEXT); INSERT INTO pets VALUES('x');"),
                       try database("view", "CREATE TABLE t(id INTEGER, kind TEXT, payload BLOB); CREATE VIEW log AS SELECT * FROM t;"),
                       try database("columns", "CREATE TABLE log(id INTEGER, text TEXT);")]
        for url in foreign + [good] {
            let before = try Data(contentsOf: url)
            if url == good {
                let t = try DataTransfer([url])
                var reader = t.reader()[0]
                while try reader.next() != nil {}
                XCTAssertFalse(t.isInUse)
            } else {
                XCTAssertEqual(problem(url), .notABackup, url.lastPathComponent)
                XCTAssertEqual(problem(good, url), .notABackup)
            }
            XCTAssertEqual(try Data(contentsOf: url), before, url.lastPathComponent)
        }
        XCTAssertThrowsError(try DataTransfer([file("missing.sqlite")]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("missing.sqlite").path))
    }

    /// Copied out of the app instead of exported: what was still in the file beside it is missing, and the rider hears that.
    func testAJournalInUseIsNamed() throws {
        let live = file("live"), j = try RunJournal(live)
        try j.begin(epoch: day, phone: false)
        try j.flush(run: finished(0), epoch: day, id: UUID(), end: true)
        XCTAssertTrue(RunJournal.isInUse(live))
        XCTAssertFalse(RunJournal.isInUse(try j.snapshot(into: ExportFiles(root: file("copies")))))
    }

    func testOnlyOpenAnswersAreCompleted() throws {
        var mine = finished(0).summary, other = mine
        other.confirmed = false; other.baselineIQ = 99
        let added = try XCTUnwrap(StoredRun.completed(StoredRun.data(mine, id: UUID()), from: other))
        XCTAssertEqual(StoredRun.summary(added)?.confirmed, false)
        XCTAssertEqual(StoredRun.summary(added)?.baselineIQ, 99)
        XCTAssertNotNil(StoredRun.runID(added))
        mine.confirmed = true; mine.baselineIQ = 100
        XCTAssertNil(StoredRun.completed(StoredRun.data(mine, id: UUID()), from: other), "what the rider has said stays")
    }

    // MARK: settings

    func testSettingsOfAnIPhoneInUseStay() throws {
        let friend = CrewEntry(id: UUID(), name: "F", msi: 1, edge: 1, moguls: 1, updated: day), old = CrewEntry(id: UUID(), name: "Me", msi: 1, edge: 1, moguls: 1, updated: day)
        let here: [String: Any] = ["name": "New", "longest": 5, "symBest": 90, "awards29": ["a"], "runMarkers": [day], "crew": try CrewEntry.encode([])]
        let file: [String: Any] = ["name": "Old", "longest": 9, "symBest": 80, "awards29": ["a", "b"], "runMarkers": [day.addingTimeInterval(-5), day], "muted": true,
                                   "userID": old.id.uuidString, "crew": try CrewEntry.encode([friend, old])]
        let new = SettingsTransfer.changes(from: file, to: here, replacing: false)
        XCTAssertNil(new["name"])
        XCTAssertEqual(new["longest"] as? Int, 9)
        XCTAssertNil(new["symBest"])
        XCTAssertEqual(new["awards29"] as? [String], ["a", "b"])
        XCTAssertEqual((new["runMarkers"] as? [Date])?.count, 2)
        XCTAssertEqual(new["muted"] as? Bool, true)
        XCTAssertEqual(try CrewEntry.decode(XCTUnwrap(new["crew"] as? Data)).map(\.id), [friend.id], "the rider is no friend")
        XCTAssertEqual(SettingsTransfer.changes(from: file, to: here, replacing: true)["name"] as? String, "Old")
    }

    func testSettingsWaitForTheNextStart() throws {
        let suite = "DataTransferTests", d = try XCTUnwrap(UserDefaults(suiteName: suite)), waiting = SettingsTransfer.Waiting(dir)
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        waiting.apply(to: d)
        d.set("New", forKey: "name")
        try waiting.put(SettingsTransfer.data(["name": "Old", "longest": 3]), replacing: true)
        XCTAssertTrue(waiting.isWaiting)
        XCTAssertEqual(d.string(forKey: "name"), "New")
        waiting.apply(to: d)
        XCTAssertEqual(d.string(forKey: "name"), "Old")
        XCTAssertEqual(d.integer(forKey: "longest"), 3)
        XCTAssertFalse(waiting.isWaiting)
    }

    func testSettingsWaitUntilTheyAreSaved() throws {
        let suite = "DataTransferTests2", d = try XCTUnwrap(UserDefaults(suiteName: suite)), waiting = SettingsTransfer.Waiting(dir), file = dir.appendingPathComponent("restore.pending")
        d.removePersistentDomain(forName: suite)
        defer { d.removePersistentDomain(forName: suite) }
        XCTAssertEqual(waiting.apply(to: d), .done)
        try waiting.put(SettingsTransfer.data(["name": "Old"]), replacing: true, defaults: d)
        XCTAssertEqual(waiting.apply(to: d) { _ in false }, .again)
        XCTAssertTrue(waiting.isWaiting)
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(waiting.apply(to: d), .done)
        XCTAssertFalse(waiting.isWaiting)
        // ended between saving and removing the file: what the rider changes afterwards stays
        try bytes.write(to: file)
        d.set(true, forKey: "restoreDone"); d.set("New", forKey: "name")
        XCTAssertEqual(waiting.apply(to: d), .done)
        XCTAssertEqual(d.string(forKey: "name"), "New")
        XCTAssertFalse(waiting.isWaiting)
        // chosen once more, it counts again
        try waiting.put(bytes.dropFirst(), replacing: true, defaults: d)
        XCTAssertEqual(waiting.apply(to: d), .done)
        XCTAssertEqual(d.string(forKey: "name"), "Old")
        // nobody can read it: said once, kept beside, and START does not wait for ever
        for damaged in [Data(), Data([1, 2, 3]), bytes.prefix(bytes.count / 2), Data([7]) + bytes.dropFirst()] {
            try damaged.write(to: file)
            XCTAssertEqual(waiting.apply(to: d), .damaged)
            XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("restore.damaged")), damaged)
            XCTAssertEqual(waiting.apply(to: d), .done)
        }
        XCTAssertEqual(d.string(forKey: "name"), "Old")
    }

    /// A new setting has to say whether it goes to another iPhone.
    func testEverySettingOfTheAppIsKnown() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
        let pattern = try NSRegularExpression(pattern: #"(?:@AppStorage\(|\.(?:set|object|data|string|bool|integer|double|array|dictionary|stringArray|removeObject)\([^\n"]*?forKey: ?)"([^"\\]+)""#)
        let named = try NSRegularExpression(pattern: #"static let \w*[kK]ey ?(?:: String )?= "([^"\\]+)""#)
        var found = Set<String>()
        for folder in ["Mos", "Packages/MosKit/Sources"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: ios.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let url as URL in files where url.pathExtension == "swift" {
                let text = try String(contentsOf: url, encoding: .utf8), all = NSRange(text.startIndex..., in: text)
                guard text.contains("UserDefaults") || text.contains("@AppStorage") || text.contains("static let key") else { continue }
                for p in [pattern, named] { for m in p.matches(in: text, range: all) { found.insert(String(text[Range(m.range(at: 1), in: text)!])) } }
            }
        }
        try XCTSkipIf(found.isEmpty, "the sources of the app are not here")
        XCTAssertTrue(found.isSuperset(of: ["voiceID", "skillLevels.v1", "mos.rider.binary.v2", "healthLedger", "riderPhoto", "coachSettings.v1"]), "\(found)")
        let unknown = found.filter { k in !SettingsTransfer.travels(k) && !SettingsTransfer.staying.contains(k) && !SettingsTransfer.stayingPrefixes.contains { k.hasPrefix($0) } }
        XCTAssertEqual(unknown.subtracting(["opacity", "contents", "AltoSession"]), [], "say in SettingsTransfer whether they travel")
    }

    // MARK: notes and photos

    func testNotesOfBothIPhonesAreKept() throws {
        var a = SkiDayBook(file("a.json")), b = SkiDayBook(file("b.json")), n = SkiDayNote()
        let next = day.addingTimeInterval(86400), mark = RunMark(id: UUID(), start: day, end: next)
        n.text = "here"; try a.set(n, on: day)
        n.text = "old"; try b.set(n, on: day); try b.set(n, on: next); try b.set(n, recording: day)
        let old = try Data(contentsOf: file("b.json"))
        try a.add(old)
        for book in [a, SkiDayBook(file("a.json"))] {
            XCTAssertEqual(book.note(on: day).text, "here")
            XCTAssertEqual(book.note(on: next).text, "old")
            XCTAssertEqual(book.note(recording: day).text, "old")
            XCTAssertEqual(book.segmentNotes(of: mark).count, 0)
        }
        XCTAssertThrowsError(try a.add(Data("{".utf8)))
        XCTAssertThrowsError(try a.add(Data("{\"version\":9}".utf8)))
        XCTAssertEqual(a.note(on: day).text, "here")
    }

    func testFilesOnlyGoWhereTheyBelong() throws {
        let photos = [("2027-02-13", "1-A.photo"), ("..", "x.photo"), ("2027-02-13", "../../x.photo"), ("2027-02-13", "x.sqlite")]
        let track = ImportedTrack(name: "T", date: nil, segments: [[.init(lat: 47, lon: 12), .init(lat: 47.1, lon: 12)]])
        let url = try backup(runs: [run(0)]) { w in
            for (d, n) in photos { try w.add(.photo, PropertyListEncoder().encode(DataTransfer.Photo(day: d, name: n, data: Data([7])))) }
            try w.add(.track, JSONEncoder().encode(track))
        }
        let t = try DataTransfer([url]), root = file("DayPhotos"), tracks = ImportedTracks(folder: file("Tracks"))
        XCTAssertEqual(try t.addFiles(photos: root, tracks: tracks), 3)
        let one = root.appendingPathComponent("2027-02-13/1-A.photo")
        var found = [String]()
        XCTAssertTrue(try DataTransfer.Photo.all(root) { found.append($0.name) })
        XCTAssertEqual(found, ["1-A.photo"])
        XCTAssertTrue(try DataTransfer.Photo.all(file("none")) { _ in XCTFail("there is none") })
        // one that cannot be read is said, and the others still go along
        let broken = root.appendingPathComponent("2027-02-14/2.photo")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        found = []
        XCTAssertFalse(try DataTransfer.Photo.all(root) { found.append($0.name) })
        XCTAssertEqual(found, ["1-A.photo"])
        try FileManager.default.removeItem(at: broken)
        try Data([9]).write(to: one)
        XCTAssertEqual(try t.addFiles(photos: root, tracks: tracks), 3)
        XCTAssertEqual(try Data(contentsOf: one), Data([9]), "a photo that is here stays")
        XCTAssertEqual(tracks.all(), [track])
    }
}
#endif
