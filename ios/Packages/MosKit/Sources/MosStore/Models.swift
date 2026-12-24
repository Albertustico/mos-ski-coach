#if os(iOS)
import Foundation
import MosCoachCore
import MosFusion
import SwiftData

@Model
public final class Session {
    public var start: Date
    public var end: Date?
    @Relationship(deleteRule: .cascade, inverse: \Run.session) public var runs: [Run] = []
    public init(start: Date) { self.start = start }
    public var sortedRuns: [Run] { runs.sorted { $0.start < $1.start } }
}

@Model
public final class Run {
    public var number: Int
    public var start: Date
    public var end: Date
    public var msi: Int?
    public var turnCount: Int
    public var medianEdge: Double
    public var maxEdge: Double
    public var topSpeed: Double     // m/s
    public var distance: Double     // m
    public var descent: Double      // m
    public var rough: Bool
    public var summaryData: Data
    /// TrackCodec data, LZFSE compressed, 10 Hz. Also holds the orientation of the boots, so the schema stays the same.
    @Attribute(.externalStorage) public var trackData: Data
    @Relationship(deleteRule: .cascade, inverse: \TurnRecord.run) public var turns: [TurnRecord] = []
    public var session: Session?

    public init(number: Int, start: Date, end: Date, finished f: FinishedRun, id: UUID = UUID()) {
        let s = f.summary
        self.number = number
        self.start = start
        self.end = end
        msi = s.msi
        turnCount = s.turnCount
        medianEdge = s.medianEdge
        maxEdge = s.maxEdge
        topSpeed = s.topSpeed
        distance = s.distance
        descent = s.descent
        rough = s.rough
        summaryData = StoredRun.data(s, id: id)
        trackData = StoredRun.data(f.track)
    }

    public var summary: RunSummary {
        if let s = try? JSONDecoder().decode(RunSummary.self, from: summaryData) { return s }
        // the columns are what is left of a damaged summary
        var s = RunSummary()
        s.msi = msi; s.turnCount = turnCount; s.medianEdge = medianEdge; s.maxEdge = maxEdge
        s.topSpeed = topSpeed; s.distance = distance; s.descent = descent; s.rough = rough
        s.end = end.timeIntervalSince(start)
        s.hasGap = true
        return s
    }
    public var track: [TrackPoint] { StoredRun.track(trackData) ?? [] }
    public var mark: RunMark { RunMark(id: StoredRun.runID(summaryData), start: start, end: end) }
}

@Model
public final class TurnRecord {
    public var start: Double        // seconds on the session clock
    public var isRight: Bool
    public var maxEdge: Double
    public var duration: Double
    public var metricsData: Data
    public var run: Run?
    public init(_ m: TurnMetrics) {
        start = m.start
        isRight = m.isRight
        maxEdge = m.maxEdge
        duration = m.duration
        metricsData = StoredRun.data(m)
    }
}

/// Targets, focus and averages of the coach.
@Model
public final class CoachProfile {
    public var memoryData: Data
    public init(_ m: CoachMemory) { memoryData = (try? JSONEncoder().encode(m)) ?? Data() }
    public var memory: CoachMemory {
        get { (try? JSONDecoder().decode(CoachMemory.self, from: memoryData)) ?? CoachMemory() }
        set { memoryData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

@Model
public final class DeviceInfo {
    public var side: String
    public var firmware: String
    public var battery: Int
    public var lastSeen: Date
    public init(side: Side, firmware: String, battery: Int, lastSeen: Date) {
        self.side = side.rawValue; self.firmware = firmware; self.battery = battery; self.lastSeen = lastSeen
    }
}

@MainActor
public final class MosStore {
    public let container: ModelContainer
    public var context: ModelContext { container.mainContext }
    /// True if the database could not be opened and nothing is kept after closing the app.
    public let isTemporary: Bool

    public init() {
        let schema = Schema([Session.self, Run.self, TurnRecord.self, CoachProfile.self, DeviceInfo.self])
        if let c = try? ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema)]) {
            container = c
            isTemporary = false
        } else {
            // swiftlint:disable:next force_try
            container = try! ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
            isTemporary = true
        }
        _ = ExportFiles.problemAtLaunch       // once per start: nothing of an earlier start is still open
        closeInterruptedSessions()
    }

    /// A crash or an empty battery leaves the session open. Its saved runs are complete, only its end is missing.
    private func closeInterruptedSessions() {
        let open = (try? context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.end == nil }))) ?? []
        guard !open.isEmpty else { return }
        for s in open {
            if let last = s.runs.map(\.end).max() { s.end = last } else { context.delete(s) }
        }
        try? context.save()
    }

    public func memory() -> CoachMemory {
        (try? context.fetch(FetchDescriptor<CoachProfile>()))?.first?.memory ?? CoachMemory()
    }

    public func save(memory: CoachMemory) {
        if let p = (try? context.fetch(FetchDescriptor<CoachProfile>()))?.first {
            p.memory = memory
        } else {
            context.insert(CoachProfile(memory))
        }
        try? context.save()
    }

    public func beginSession(at date: Date) -> Session {
        let s = Session(start: date)
        context.insert(s)
        try? context.save()
        return s
    }

    @discardableResult public func add(_ f: FinishedRun, number: Int, start: Date, end: Date, to session: Session, id: UUID = UUID()) -> Bool {
        let r = insert(f, number: number, start: start, end: end, to: session, id: id)
        do { try context.save(); return !isTemporary } catch {
            // Left in memory, the run would look saved and the recovery from the journal would pass over it.
            context.delete(r)
            return false
        }
    }

    /// A finished run together with a session of its own, in one step: either both are on disk or neither is.
    /// false: nothing was saved, the caller keeps its copy and can try again.
    public func keep(_ f: FinishedRun, id: UUID = UUID(), start: Date, end: Date, sessionStart: Date) -> Bool {
        guard !isTemporary else { return false }
        try? context.save()         // what was pending before must not be lost by the rollback
        let s = Session(start: sessionStart)
        s.end = end
        context.insert(s)
        _ = insert(f, number: 1, start: start, end: end, to: s, id: id)
        do { try context.save(); return true } catch {
            context.rollback()
            return false
        }
    }

    private func insert(_ f: FinishedRun, number: Int, start: Date, end: Date, to session: Session, id: UUID) -> Run {
        let r = Run(number: number, start: start, end: end, finished: f, id: id)
        context.insert(r)
        r.session = session
        for t in f.turns {
            let rec = TurnRecord(t)
            context.insert(rec)
            rec.run = r
        }
        return r
    }

    /// Keeps the rider's answer whether this was a ski run: true counts, false does not, nil is undecided again.
    /// `RunSummary.countsInTotals` follows it. If this returns false, nothing has changed.
    @discardableResult public func setConfirmed(_ confirmed: Bool?, for run: Run) -> Bool {
        let before = run.summaryData
        guard !isTemporary, let data = StoredRun.summary(before, confirmed: confirmed) else { return false }
        run.summaryData = data
        do { try context.save(); return true } catch {
            run.summaryData = before
            return false
        }
    }

    /// Closes the session. A session without runs is removed again.
    public func finish(_ s: Session, at date: Date) {
        if s.runs.isEmpty { context.delete(s) } else { s.end = date }
        try? context.save()
    }

    public func update(side: Side, firmware: String, battery: Int) {
        let name = side.rawValue
        let all = (try? context.fetch(FetchDescriptor<DeviceInfo>())) ?? []
        if let d = all.first(where: { $0.side == name }) {
            d.firmware = firmware
            d.battery = battery
            d.lastSeen = Date()
        } else {
            context.insert(DeviceInfo(side: side, firmware: firmware, battery: battery, lastSeen: Date()))
        }
        try? context.save()
    }

    /// Only what is known about the sensor. Runs do not refer to it.
    public func forgetSensor(_ side: Side) {
        for d in (try? context.fetch(FetchDescriptor<DeviceInfo>())) ?? [] where d.side == side.rawValue { context.delete(d) }
        try? context.save()
    }

    /// All runs as readable JSON, without the track. Values that were not measured are null.
    public func export() throws -> URL {
        struct Recording: Encodable { var start: Date; var skis: String?; var boots: String?; var note: String? }
        struct Row: Encodable { var start: Date; var end: Date; var number: Int; var summary: JSONValue; var riderNotes: [SegmentNote]?; var recording: Recording? }
        let book = SkiDayBook()
        let runs = try context.fetch(FetchDescriptor<Run>(sortBy: [SortDescriptor(\.start)]))
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try e.encode(runs.map { run -> Row in
            let said = book.segmentNotes(of: run.mark)
            // equipment the rider entered for the recording this run belongs to, not measured per run
            let recording = run.session.flatMap { session -> Recording? in
                let n = book.note(recording: session.start)
                guard !n.isEmpty else { return nil }
                return Recording(start: session.start, skis: n.skis.isEmpty ? nil : n.skis, boots: n.boots.isEmpty ? nil : n.boots, note: n.text.isEmpty ? nil : n.text)
            }
            return Row(start: run.start, end: run.end, number: run.number, summary: try run.summary.known(), riderNotes: said.isEmpty ? nil : said, recording: recording)
        })
        return try ExportFiles.shared.write([("alto-runs", "json", data)])[0]
    }
}
#endif
