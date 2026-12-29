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
    /// See `StoredTrack`, 10 Hz. Also holds the orientation of the boots, so the schema stays the same.
    @Attribute(.externalStorage) public var trackData: Data
    @Relationship(deleteRule: .cascade, inverse: \TurnRecord.run) public var turns: [TurnRecord] = []
    public var session: Session?

    public init(number: Int, start: Date, end: Date, finished f: FinishedRun, id: UUID = UUID(), zone: String? = nil) {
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
        summaryData = StoredRun.data(s, id: id, zone: zone)
        trackData = StoredRun.data(f.track)
    }

    public var summary: RunSummary {
        if let s = StoredRun.summary(summaryData) { return s }
        var s = RunSummary()
        s.msi = msi; s.turnCount = turnCount; s.medianEdge = medianEdge; s.maxEdge = maxEdge
        s.topSpeed = topSpeed; s.distance = distance; s.descent = descent; s.rough = rough
        s.end = end.timeIntervalSince(start)
        return StoredRun.remains(summaryData, columns: s)
    }
    /// Without points it says why: no GPS is something else than a damaged track.
    public var phoneRevision: PhoneRevision? {
        summary.phone == nil ? nil : PhoneRevision.read(summaryData)
    }
    public var phoneParent: UUID? { summary.phone == nil ? nil : PhoneRevision.parent(summaryData) }
    public var timelineSource: Run? {
        guard let parent = phoneParent else { return self }
        return session?.runs.first { $0.mark.id == parent && $0.phoneParent == nil }
    }
    public var sectionKind: PhoneDecision? {
        guard summary.phone != nil else { return nil }
        if summary.phone?.isLift == true { return .lift }
        guard let root = timelineSource, let rev = root.phoneRevision else { return nil }
        return rev.sections?.first(where: { $0.id == mark.id })?.kind ?? rev.decision
    }
    public var activityTitle: String {
        if let kind = sectionKind, kind != .trim { return kind.rawValue }
        return summary.phone?.manual == true ? "Recording" : "Run \(number)"
    }
    public var effectiveEnd: Date {
        guard phoneRevision != nil else { return end }
        return start.addingTimeInterval(summary.end - summary.start)
    }
    public var effectiveTurns: [TurnRecord] {
        guard phoneRevision != nil else { return turns }
        let s = summary
        return turns.filter { $0.start >= s.start && $0.start + $0.duration <= s.end }
    }
    public var storedTrack: StoredTrack {
        let source = StoredTrack(trackData)
        guard let revision = phoneRevision else { return source }
        let s = summary
        let rows = PhoneSection.rows(source.points,from:s.start,through:s.end,sourceEnd:revision.sections?.last?.summary.end ?? s.end)
        switch source {
        case .verified: return .verified(rows)
        case .unverified: return .unverified(rows)
        default: return source
        }
    }
    public var track: [TrackPoint] { storedTrack.points }
    /// `start` as the clock showed it where the run was skied. For the day, month and season of the run and for labels, not for
    /// durations. See `SkiClock`.
    public var shownStart: Date { SkiClock.shown(start, recordedIn: RunZones.of(self)) }
    public var shownEnd: Date { SkiClock.shown(effectiveEnd, recordedIn: RunZones.of(self)) }
    public var mark: RunMark { RunMark(summaryData, start: start, end: end) }
}

/// The zone of a run never changes and lists ask for it all the time, so it is read once.
private enum RunZones {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known = [PersistentIdentifier: TimeZone]()
    static func of(_ run: Run) -> TimeZone {
        let id = run.persistentModelID
        lock.lock()
        defer { lock.unlock() }
        if let zone = known[id] { return zone }
        let zone = StoredRun.timeZone(run.summaryData).flatMap(TimeZone.init(identifier:)) ?? SkiClock.zoneOfOldRuns()
        known[id] = zone
        return zone
    }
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

extension Run {
    /// False once the run is deleted. After every `await` a list of runs has to be filtered by it: reading a deleted run ends the app.
    public var isStored: Bool { modelContext != nil && !isDeleted }
}

/// Targets, focus and averages of the coach.
@Model
public final class CoachProfile {
    public var memoryData: Data
    /// See `StoredMemory`.
    public init(_ data: Data) { memoryData = data }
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
    public private(set) var container: ModelContainer
    public var context: ModelContext { container.mainContext }
    private static let rebuiltKey = "storeRebuilt"
    /// The database was damaged, and an empty one has taken its place. True until every run of the journal is back, see `restore`.
    public var isRebuilt: Bool { UserDefaults.standard.bool(forKey: Self.rebuiltKey) }
    public func restored() { UserDefaults.standard.removeObject(forKey: Self.rebuiltKey) }

    /// True if the database could not be opened and nothing is kept after closing the app.
    public internal(set) var timelineNeedsRecovery = false
    public private(set) var isTemporary: Bool
    /// The container before `reopen`. A screen may still hold objects of it.
    private var replaced: ModelContainer?
    private static let schema = Schema([Session.self, Run.self, TurnRecord.self, CoachProfile.self, DeviceInfo.self])

    /// nil if the database on the disk cannot be used.
    private static func opened() -> ModelContainer? {
        let file = ModelConfiguration(schema: schema)
        var opened = try? ModelContainer(for: schema, configurations: [file])
        let readable = opened.map { (try? $0.mainContext.fetchCount(FetchDescriptor<Run>())) != nil } ?? false
        // A damaged file would never open again, and from then on nothing would be kept. Any other reason, for example a phone that was
        // not unlocked since it was switched on, passes by itself and must not touch the file.
        if !readable, StoreFile.isDamaged(file.url) {
            opened = nil                          // lets go of the file
            let aside = (try? StoreFile.setAside(file.url)) != nil
            opened = try? ModelContainer(for: schema, configurations: [file])
            if aside, opened != nil { UserDefaults.standard.set(true, forKey: Self.rebuiltKey) }
            return opened
        }
        return readable ? opened : nil
    }

    public init() {
        if let c = Self.opened() {
            container = c
            isTemporary = false
        } else {
            // swiftlint:disable:next force_try
            container = try! ModelContainer(for: Self.schema, configurations: [ModelConfiguration(schema: Self.schema, isStoredInMemoryOnly: true)])
            isTemporary = true
        }
        _ = ExportFiles.problemAtLaunch       // once per start: nothing of an earlier start is still open
        closeInterruptedSessions()
    }

    /// Tries the database on the disk again. The temporary one has no runs, because nothing is recorded with it. Not during a recording.
    /// Returns whether everything is kept from now on.
    public func reopen() -> Bool {
        guard isTemporary else { return true }
        guard let c = Self.opened() else { return false }
        replaced = container
        container = c
        isTemporary = false
        closeInterruptedSessions()
        return true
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

    private var profiles: [CoachProfile]? { try? context.fetch(FetchDescriptor<CoachProfile>()) }
    /// What the last `memory()` has found. What began with defaults, because nothing could be read, must not replace anything.
    public private(set) var storedMemory = StoredMemory.inaccessible
    public func memory() -> CoachMemory {
        storedMemory = StoredMemory(profiles?.map(\.memoryData))
        return storedMemory.memory
    }

    /// false: nothing was saved, and what was there before still is.
    @discardableResult public func save(memory: CoachMemory) -> Bool {
        guard !isTemporary, storedMemory.maySave, let data = StoredMemory.data(memory),
              let old = profiles, StoredMemory(old.map(\.memoryData)).maySave else { return false }
        return replace(old, with: data, memory)
    }

    /// The rider has reset the learning profile: the one way to give up a profile that cannot be read.
    @discardableResult public func resetMemory() -> Bool {
        let fresh = CoachMemory()
        guard !isTemporary, let data = StoredMemory.data(fresh), let old = profiles else { return false }
        return replace(old, with: data, fresh)
    }

    private func replace(_ old: [CoachProfile], with data: Data, _ memory: CoachMemory) -> Bool {
        let before = old.map(\.memoryData), added = old.isEmpty ? CoachProfile(data) : nil
        for p in old { p.memoryData = data }
        if let added { context.insert(added) }
        do { try context.save() } catch {
            for (p, d) in zip(old, before) { p.memoryData = d }
            if let added { context.delete(added) }
            return false
        }
        storedMemory = .usable(memory)
        return true
    }

    /// nil if the session did not reach the disk.
    public func beginSession(at date: Date) -> Session? {
        guard !isTemporary else { return nil }
        let s = Session(start: date)
        context.insert(s)
        do { try context.save(); return s } catch {
            context.delete(s)
            return nil
        }
    }

    @discardableResult public func add(_ f: FinishedRun, number: Int, start: Date, end: Date, to session: Session, id: UUID = UUID(), zone: String? = nil) -> Bool {
        let r = insert(f, number: number, start: start, end: end, to: session, id: id, zone: zone)
        do { try context.save(); return !isTemporary } catch {
            // Left in memory, the run would look saved and the recovery from the journal would pass over it.
            r.session = nil         // the session must not count it either
            context.delete(r)
            return false
        }
    }

    /// A finished run together with a session of its own, in one step: either both are on disk or neither is.
    /// false: nothing was saved, the caller keeps its copy and can try again.
    public func keep(_ f: FinishedRun, id: UUID = UUID(), start: Date, end: Date, sessionStart: Date, zone: String? = nil) -> Bool {
        guard !isTemporary else { return false }
        try? context.save()         // what was pending before must not be lost by the rollback
        let s = Session(start: sessionStart)
        s.end = end
        context.insert(s)
        _ = insert(f, number: 1, start: start, end: end, to: s, id: id, zone: zone)
        do { try context.save(); return true } catch {
            context.rollback()
            return false
        }
    }

    /// Puts a finished run of the journal back into a new database. `session`: that of the run before, if both belong to one recording.
    /// Returns the session, nil if nothing was saved.
    public func restore(_ f: FinishedRun, id: UUID, start: Date, end: Date, zone: String? = nil, into session: Session?) -> Session? {
        guard !isTemporary else { return nil }
        try? context.save()
        let s = session ?? Session(start: start)
        if session == nil { context.insert(s) }
        let number = s.runs.count + 1
        s.end = max(s.end ?? end, end)
        _ = insert(f, number: number, start: start, end: end, to: s, id: id, zone: zone)
        do { try context.save(); return s } catch {
            context.rollback()
            return nil
        }
    }

    private func insert(_ f: FinishedRun, number: Int, start: Date, end: Date, to session: Session, id: UUID, zone: String?) -> Run {
        let r = Run(number: number, start: start, end: end, finished: f, id: id, zone: zone)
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
        guard run.phoneParent == nil, run.phoneRevision == nil, !isTemporary, let data = StoredRun.summary(before, confirmed: confirmed) else { return false }
        // An undo leaves a snapshot in the journal. A later manual answer must
        // advance it too, or reopening would silently restore the old answer.
        let undo: (() -> Void)?
        if run.summary.phone != nil, run.mark.id != nil {
            do { undo = try stagePhoneChange(run, after:data) } catch { return false }
        } else { undo = nil }
        run.summaryData = data
        do { try context.save(); return true } catch {
            run.summaryData = before
            undo?()
            return false
        }
    }

    /// Only accept a preview made from this exact revision or its byte-for-byte undo.
    public func revisePhone(_ run: Run, from before: Data, to data: Data) -> Bool {
        guard !isTemporary, before == run.summaryData, run.summary.phone != nil,
              let next = StoredRun.summary(data), next.phone != nil,
              validPhoneChange(run, before:before, after:data) else { return false }
        let undo: () -> Void
        do { undo = try stagePhoneChange(run, after:data) } catch { return false }
        let columns = (run.turnCount, run.topSpeed, run.distance, run.descent)
        run.summaryData = data
        (run.turnCount, run.topSpeed, run.distance, run.descent) = (next.turnCount, next.topSpeed, next.distance, next.descent)
        do { try context.save(); return true } catch {
            run.summaryData = before
            (run.turnCount, run.topSpeed, run.distance, run.descent) = columns
            undo()
            return false
        }
    }

    /// Closes the session. A session without runs is removed again.
    public func finish(_ s: Session, at date: Date) {
        if s.runs.isEmpty { context.delete(s) } else { s.end = date }
        try? context.save()
    }

    private var news = StatusNews()

    /// Called with every status of a sensor, every 5 s. Each save wakes the disk and every list of runs on the screen, so only news are
    /// written. `lastSeen` may be a minute old.
    public func update(side: Side, firmware: String, battery: Int) {
        let now = Date()
        guard news.take(side, firmware: firmware, battery: battery, at: now) else { return }
        let name = side.rawValue
        let all = (try? context.fetch(FetchDescriptor<DeviceInfo>())) ?? []
        if let d = all.first(where: { $0.side == name }) {
            d.firmware = firmware
            d.battery = battery
            d.lastSeen = now
        } else {
            context.insert(DeviceInfo(side: side, firmware: firmware, battery: battery, lastSeen: now))
        }
        try? context.save()
    }

    /// Only what is known about the sensor. Runs do not refer to it.
    public func forgetSensor(_ side: Side) {
        news.forget(side)
        for d in (try? context.fetch(FetchDescriptor<DeviceInfo>())) ?? [] where d.side == side.rawValue { context.delete(d) }
        try? context.save()
    }

    /// All runs as readable JSON, without the track. Values that were not measured are null. `timeZone` is left out where it is not known.
    public func export() throws -> URL {
        if let incomplete { throw incomplete }
        struct Recording: Encodable { var start: Date; var skis: String?; var boots: String?; var note: String? }
        struct Row: Encodable { var runID: UUID?; var start: Date; var end: Date; var timeZone: String?; var number: Int; var summary: JSONValue; var phoneDecision: String?; var revisionID: UUID?; var phoneSource: UUID?; var riderNotes: [SegmentNote]?; var recording: Recording? }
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
            return Row(runID: run.mark.id, start: run.start, end: run.effectiveEnd, timeZone: StoredRun.timeZone(run.summaryData), number: run.number, summary: try run.summary.known(), phoneDecision: run.sectionKind?.rawValue, revisionID: run.timelineSource?.phoneRevision?.revisionID, phoneSource: run.phoneParent ?? run.phoneRevision?.runID, riderNotes: said.isEmpty ? nil : said, recording: recording)
        })
        return try ExportFiles.shared.write([("alto-runs", "json", data)])[0]
    }
}
#endif
