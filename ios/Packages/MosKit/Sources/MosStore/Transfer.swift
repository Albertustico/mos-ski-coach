#if os(iOS)
import Foundation
import MosCoachCore
import MosFusion
import MosMapCore
import SwiftData

/// The move to another iPhone, see `DataTransfer`.
extension MosStore {
    public struct TransferStopped: LocalizedError {
        public let added: Int
        public var errorDescription: String? {
            "This iPhone could not save everything. \(added) \(added == 1 ? "run was" : "runs were") added. Check the free storage and choose the file again. Nothing is added twice."
        }
    }

    /// There are runs that this database does not show, so a file made from it would look complete and would not be.
    public enum Incomplete: LocalizedError {
        case closed, restoring
        public var errorDescription: String? {
            switch self {
            case .closed: "Alto cannot open your runs right now, so they cannot be written into a file. Close Alto, open it again and try once more."
            case .restoring: "Alto is still bringing your runs back from the journal. Try again in a moment."
            }
        }
    }
    var incomplete: Incomplete? { isTemporary ? .closed : isRebuilt ? .restoring : nil }

    public struct Taken {
        public var added = [Run]()
        /// Runs that were here and got what they lacked: track and turns, or an answer.
        public var completed = 0
        /// Runs of the file that the rider has deleted on this iPhone. They stay deleted.
        public var deleted = 0
        /// Runs that may be another one by their times. Nothing of them was used, see `TransferPlan`.
        public var unclear = [RunMark]()
        public var betterThanHere = 0
        /// Everything else that did not work, for the rider.
        public var problems = [String]()
        /// Settings are waiting for the next start.
        public var restart = false
    }

    private func sessions() throws -> [Session] { try context.fetch(FetchDescriptor<Session>(sortBy: [SortDescriptor(\.start)])) }

    /// Runs, notes, day photos, imported tracks, the coach's targets and the settings in one file. The raw data, maps, videos and voice recordings are not in it.
    /// Checked after writing, so what is handed out can be read. `missing`: what is here but cannot be read, for the rider.
    public func backup(settings: [String: Any] = UserDefaults.standard.dictionaryRepresentation(), at date: Date = Date()) async throws -> (file: URL, missing: [String]) {
        if let incomplete { throw incomplete }
        // the runs are read from the file of the database, a few at a time and beside the screen: a season is too much for the memory
        if context.hasChanges { try context.save() }
        let container = context.container
        let url = try ExportFiles.shared.reserve("alto-backup", extension: "altobackup", kind: .export, at: date)
        do {
            let out = try BackupFile.Writer(url), e = PropertyListEncoder(), oldZone = SkiClock.zoneOfOldRuns().identifier
            e.outputFormat = .binary
            try out.add(.header, e.encode(DataTransfer.Header(created: date)))
            for (n, id) in try sessions().map(\.persistentModelID).enumerated() {
                try await Task.detached {
                    let context = ModelContext(container)
                    guard let session = try context.fetch(FetchDescriptor<Session>(predicate: #Predicate { $0.persistentModelID == id })).first else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    for run in session.sortedRuns where run.phoneParent == nil { try autoreleasepool { try out.add(.run, e.encode(Self.transferred(run, of: session, group: n, zone: oldZone))) } }
                }.value
            }
            try out.add(.settings, SettingsTransfer.data(settings))
            var missing = [String]()
            let known = memory()
            if storedMemory.problem != nil { missing.append("The coach's targets cannot be read and are not in it.") }
            if case .usable = storedMemory, let data = StoredMemory.data(known) { try out.add(.coach, data) }
            if FileManager.default.fileExists(atPath: SkiDayBook.url.path) { try out.add(.notes, Data(contentsOf: SkiDayBook.url)) }
            let photos = try await Task.detached {
                let photos = try DataTransfer.Photo.all { try out.add(.photo, e.encode($0)) }
                for track in ImportedTracks.app.all() { try out.add(.track, JSONEncoder().encode(track)) }
                try out.finish()
                _ = try DataTransfer([url])
                return photos
            }.value
            if !photos { missing.append("Some day photos cannot be read and are not in it.") }
            return (url, missing)
        } catch {
            try? ExportFiles.shared.remove(url)
            throw error
        }
    }

    nonisolated private static func transferred(_ run: Run, of session: Session, group: Int, zone: String) -> TransferRun {
        let turns = run.turns.sorted { $0.start < $1.start }.map {
            TransferRun.Turn(start: $0.start, isRight: $0.isRight, maxEdge: $0.maxEdge, duration: $0.duration, metrics: $0.metricsData)
        }
        var r = TransferRun(session: String(group), sessionStart: session.start, sessionEnd: session.end, number: run.number, start: run.start, end: run.end,
                            summary: run.summary, stored: StoredRun.placed(run.summaryData, zone: zone), track: run.trackData, turns: turns)
        // the columns as they are, also of a damaged run
        r.msi = run.msi; r.turnCount = run.turnCount; r.medianEdge = run.medianEdge; r.maxEdge = run.maxEdge
        r.topSpeed = run.topSpeed; r.distance = run.distance; r.descent = run.descent; r.rough = run.rough
        return r
    }

    public func missing(_ t: DataTransfer) throws -> [RunMark] { try plan(t).new }

    /// The files next to the runs of this iPhone, without those the rider has deleted on it. The settings of the file replace those here if `coversHere`.
    public func plan(_ t: DataTransfer) throws -> TransferPlan { try plan(t, here: context.fetch(FetchDescriptor<Run>()).filter { $0.phoneParent == nil }) }
    private func plan(_ t: DataTransfer, here: [Run]) throws -> TransferPlan {
        t.plan(here: here.map { .init($0.mark, turns: $0.turnCount) }, deletedHere: try RunJournal().deletedRuns())
    }

    /// Adds what is missing. A run that is already here keeps every value that can be read. Interrupted, it goes on when the same file is chosen again.
    public func take(_ t: DataTransfer, waiting: SettingsTransfer.Waiting = .init(), progress: (Int) -> Void = { _ in }) async throws -> Taken {
        guard !isTemporary, !isRebuilt else { throw CocoaError(.fileWriteNoPermission) }
        var taken = Taken(), fresh = [Run](), done = 0
        let here = try context.fetch(FetchDescriptor<Run>()).filter { $0.phoneParent == nil }, plan = try plan(t, here: here), replacing = plan.coversHere
        taken.deleted = plan.deleted
        taken.unclear = plan.unclear
        taken.betterThanHere = plan.betterThanHere
        /// The run of each group of the plan, as soon as there is one.
        var runs = [Int: Run](), entry = -1
        var sources = Set(here.compactMap(\.mark.id))
        var projected = [UUID:UUID]()
        var open = [String: Session]()
        func save() throws {
            do { try context.save() } catch {
                context.rollback()
                throw TransferStopped(added: taken.added.count)
            }
            taken.added += fresh
            fresh = []
        }
        try save()          // what was pending before must not be lost by the rollback
        for (n, source) in t.reader().enumerated() {
            var reader = source, equipment = [(note: SkiDayNote, session: Session)](), notes = [(note: SegmentNote, run: Run)]()
            while let next = try reader.next() {
                guard var r = next.run else { continue }
                if PhoneRevision.parent(r.summary) != nil { throw CocoaError(.fileReadCorruptFile) }
                if let json = try? JSONDecoder().decode(JSONValue.self,from:r.summary),
                   json["phoneRevisionV1"] != nil, !r.validPhoneSource { throw CocoaError(.fileReadCorruptFile) }
                entry += 1
                guard let place = plan.places[entry] else { continue }
                if let sourceID = r.listSource {
                    // The richest input (backup, journal, then list) wins as an entire family.
                    guard let version = r.listRevision, !sources.contains(sourceID) else { continue }
                    if let seen = projected[sourceID], seen != version {
                        if !taken.problems.contains("Kept the first complete timeline version.") {
                            taken.problems.append("Kept the first complete timeline version.")
                        }
                        continue
                    }
                    projected[sourceID] = version
                } else if let id = r.mark.id { sources.insert(id) }
                let group = r.session.hasPrefix("journal ") ? r.session : "\(n) \(r.session)", run: Run
                if case .here(let n) = plan.groups[place].status { runs[place] = here[n] }
                if let have = runs[place] {
                    if let revision = PhoneRevision.read(r.summary), have.phoneRevision?.revisionID != revision.revisionID,
                       StoredRun.summary(have.summaryData) != nil {
                        taken.problems.append("A duplicate recording has a different timeline correction. Kept the local decision.")
                    }
                    if try complete(have, from: r, { try save() }), !taken.added.contains(where: { $0 === have }) { taken.completed += 1 }
                    run = have
                    if open[group] == nil { open[group] = have.session }
                } else if plan.groups[place].status != .new { continue } else {
                    if let id = plan.groups[place].mark.id { r.summary = StoredRun.identified(r.summary, id) }
                    let s = open[group] ?? Session(start: r.sessionStart)
                    if open[group] == nil { s.end = r.sessionEnd ?? r.end; context.insert(s); open[group] = s }
                    if r.sessionEnd == nil { s.end = max(s.end ?? r.end, r.end) }
                    run = insert(r, into: s)
                    if PhoneRevision.read(r.summary) != nil {
                        do {
                            try materialize(run, data:r.summary)
                            try RunJournal().saveTimeline(r)
                        } catch {
                            context.rollback()
                            throw error
                        }
                    }
                    runs[place] = run
                    fresh.append(run)
                }
                if let note = next.said.equipment, let s = open[group] { equipment.append((note, s)) }
                notes += next.said.notes.map { ($0, run) }
                done += 1
                if fresh.count >= 25 { try save() }
                if done % 5 == 0 { progress(done); await Task.yield() }     // a season takes a while, and the app has to stay usable
            }
            try save()
            var book = SkiDayBook()         // only now, the rider may have written something in the meantime
            do {
                for (note, s) in equipment where book.note(recording: s.start).isEmpty { try book.set(note, recording: s.start) }
                for (note, run) in notes where book.segmentNote(of: run.mark, range: note.range) == nil { try book.set(note, of: run.mark) }
            } catch { taken.problems.append("The notes could not be added.") }
        }
        if let data = t.notes { var book = SkiDayBook(); do { try book.add(data) } catch { taken.problems.append("The notes could not be added.") } }
        // from here on the runs are saved: what does not work is said beside them, it must not look as if nothing had been added
        let failed = try? await Task.detached { try t.addFiles() }.value
        if failed == nil { taken.problems.append("Not all photos and imported tracks could be added. Check the free storage and choose the file again.") }
        if let failed, failed > 0 { taken.problems.append("\(failed) \(failed == 1 ? "photo or imported track" : "photos or imported tracks") could not be added.") }
        if let data = t.coach {
            _ = memory()
            let theirs = try? JSONDecoder().decode(CoachMemory.self, from: data)
            if replacing || storedMemory == .absent, theirs.map({ self.save(memory: $0) }) != true { taken.problems.append("The coach's targets could not be added.") }
        }
        if let data = t.settings {
            do { try waiting.put(data, replacing: replacing); taken.restart = true } catch {
                taken.problems.append("The settings could not be added. Check the free storage and choose the file again.")
            }
        }
        return taken
    }

    /// Only what the run does not have, or what is damaged here. A run from the list of the first version has neither track nor turns.
    private func complete(_ run: Run, from r: TransferRun, _ save: () throws -> Void) throws -> Bool {
        // Never patch individual columns into a partition. Even a missing
        // optional confirmation belongs to the revision that produced it.
        guard run.phoneRevision == nil else { return false }
        let before = (run.trackData, run.summaryData), lacksTurns = run.turns.isEmpty && !r.turns.isEmpty
        let track = StoredRun.mended(track: before.0, from: r.track)
        // An imported edit is a unit. Copying just its confirmation would silently
        // change local totals without the cut, its provenance or an undo operation.
        let incoming = PhoneRevision.read(r.summary)
        let summary = StoredRun.mended(before.1, from: r.summary) ?? (incoming == nil
            ? StoredRun.summary(r.summary).flatMap { StoredRun.completed(before.1, from: $0, sameID: run.mark.id != nil && run.mark.id == r.mark.id) }
            : nil)
        guard lacksTurns || track != nil || summary != nil else { return false }
        if let track { run.trackData = track }
        if let summary { run.summaryData = summary }
        if lacksTurns { add(r.turns, to: run) }
        do { try save() } catch {
            (run.trackData, run.summaryData) = before
            throw error
        }
        CompletedRuns.shared.add()
        return true
    }

    private func add(_ turns: [TransferRun.Turn], to run: Run) {
        for t in turns {
            let rec = TurnRecord(TurnMetrics())
            rec.start = t.start; rec.isRight = t.isRight; rec.maxEdge = t.maxEdge; rec.duration = t.duration; rec.metricsData = t.metrics
            context.insert(rec)
            rec.run = run
        }
    }

    private func insert(_ r: TransferRun, into session: Session) -> Run {
        let run = Run(number: r.number, start: r.start, end: r.end, finished: FinishedRun(summary: RunSummary(), turns: [], jumps: [], track: []))
        run.msi = r.msi; run.turnCount = r.turnCount; run.medianEdge = r.medianEdge; run.maxEdge = r.maxEdge
        run.topSpeed = r.topSpeed; run.distance = r.distance; run.descent = r.descent; run.rough = r.rough
        run.summaryData = r.summary; run.trackData = r.track
        context.insert(run)
        run.session = session
        add(r.turns, to: run)
        return run
    }

    func validPhoneChange(_ run: Run, before: Data, after: Data) -> Bool {
        guard run.phoneParent == nil, let id = run.mark.id, StoredRun.runID(after) == id else { return false }
        let old = run.phoneRevision
        if let edit = PhoneRevision.read(after) {
            return edit.original == (old?.original ?? before) && edit.parentRevision == old?.revisionID
        }
        return old?.original == after
    }

    /// Keep a full source for rebuilding. The journal write precedes SwiftData, so a process
    /// interruption at either boundary can be replayed idempotently by source ID.
    func stagePhoneChange(_ run: Run, after: Data) throws -> () -> Void {
        guard !isRebuilt, let session = run.session, let next = StoredRun.summary(after) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if context.hasChanges { try context.save() }
        let journal = try RunJournal()
        let old = Self.transferred(run,of:session,group:0,zone:SkiClock.zoneOfOldRuns().identifier)
        var new = old
        new.summary = after
        new.turnCount = next.turnCount
        new.distance = next.distance
        new.topSpeed = next.topSpeed
        new.descent = next.descent
        do {
            try materialize(run,data:after)
            try journal.saveTimeline(new)
        } catch { context.rollback(); throw error }
        return { [self] in
            context.rollback()
            do { try journal.saveTimeline(old) }
            catch { timelineNeedsRecovery = true }
        }
    }

    /// Only the root is backed up. These derived rows let all existing day and season
    /// queries consume exactly the same partition without counting the original twice.
    private func materialize(_ root: Run, data: Data) throws {
        guard let id = root.mark.id, let session = root.session, root.phoneParent == nil,
              root.summary.phone != nil, StoredRun.runID(data) == id else { throw CocoaError(.fileReadCorruptFile) }
        let children = session.runs.filter { $0.phoneParent == id }
        let edit = PhoneRevision.read(data)
        let parts = edit?.sections ?? []
        let needed = Set(parts.dropFirst().map(\.id))
        if !needed.isEmpty {
            let all = try context.fetch(FetchDescriptor<Run>())
            guard !all.contains(where: { item in
                guard let key = item.mark.id, needed.contains(key) else { return false }
                return !children.contains(where: { $0 === item })
            }) else { throw CocoaError(.fileReadCorruptFile) }
        }
        for item in children where item.mark.id.map(needed.contains) != true {
            item.session = nil
            context.delete(item)
        }
        guard parts.count > 1, let first = parts.first else { return }
        let points = StoredTrack(root.trackData).points
        let turns = root.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }.sorted { $0.start < $1.start }
        let zone = StoredRun.timeZone(data)
        for part in parts.dropFirst() {
            let s = part.summary
            let rows = PhoneSection.rows(points,from:s.start,through:s.end,sourceEnd:parts.last?.summary.end ?? s.end)
            let kept = turns.filter { $0.start >= s.start && $0.end <= s.end }
            guard kept.count == s.turnCount, !rows.isEmpty || s.distance == 0 else { throw CocoaError(.fileReadCorruptFile) }
            let f = FinishedRun(summary:s,turns:kept,jumps:[],track:rows)
            let start = root.start.addingTimeInterval(s.start-first.summary.start)
            let end = start.addingTimeInterval(s.end-s.start)
            let child: Run
            if let existing = children.first(where: { $0.mark.id == part.id }) {
                child = existing
                for record in child.turns { record.run = nil; context.delete(record) }
                child.start = start
                child.end = end
                child.turnCount = s.turnCount
                child.topSpeed = s.topSpeed
                child.distance = s.distance
                child.descent = s.descent
                child.trackData = StoredRun.data(rows)
            } else {
                child = Run(number:root.number,start:start,end:end,finished:f,id:part.id,zone:zone)
                context.insert(child)
                child.session = session
            }
            child.summaryData = try PhoneRevision.childData(part,parent:id,zone:zone)
            for turn in kept {
                let record = TurnRecord(turn)
                context.insert(record)
                record.run = child
            }
        }
    }

    public func recoverTimelines(_ journal: RunJournal) throws {
        let ids = try journal.timelineIDs()
        guard !ids.isEmpty else { return }
        let deleted = try journal.deletedRuns()
        let existing = try context.fetch(FetchDescriptor<Run>())
        var groups = try sessions()
        if context.hasChanges { try context.save() }
        for id in ids {
            guard let saved = try journal.timeline(id) else { throw CocoaError(.fileReadCorruptFile) }
            if deleted.contains(where: { $0.covers(saved.mark,cutOff:false) }) { continue }
            do {
                let root: Run
                if let local = existing.first(where: { $0.mark.id == id }) {
                    guard local.phoneParent == nil, local.summary.phone != nil,
                          local.start == saved.start, local.end == saved.end else { throw CocoaError(.fileReadCorruptFile) }
                    let needed = Set(PhoneRevision.read(saved.summary)?.sections?.dropFirst().map(\.id) ?? [])
                    let have = Set((local.session?.runs ?? []).filter { $0.phoneParent == id }.compactMap(\.mark.id))
                    if local.summaryData == saved.summary && have == needed { continue }
                    root = local
                    root.summaryData = saved.summary
                    root.turnCount = saved.turnCount
                    root.topSpeed = saved.topSpeed
                    root.distance = saved.distance
                    root.descent = saved.descent
                } else {
                    let group: Session
                    if let s = groups.first(where: { $0.start == saved.sessionStart }) { group = s }
                    else {
                        group = Session(start:saved.sessionStart)
                        group.end = saved.sessionEnd ?? saved.end
                        context.insert(group)
                        groups.append(group)
                    }
                    root = insert(saved,into:group)
                }
                try materialize(root,data:saved.summary)
                try context.save()
            } catch { context.rollback(); throw error }
        }
        timelineNeedsRecovery = false
    }
}
#endif
