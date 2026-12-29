#if canImport(SQLite3)
import Foundation
import MosFusion
import MosMapCore

/// A run on its way to another iPhone, as the database holds it.
public struct TransferRun: Codable, Sendable {
    public struct Turn: Codable, Sendable {
        public var start: Double, isRight: Bool, maxEdge: Double, duration: Double, metrics: Data
        public init(start: Double, isRight: Bool, maxEdge: Double, duration: Double, metrics: Data) {
            self.start = start; self.isRight = isRight; self.maxEdge = maxEdge; self.duration = duration; self.metrics = metrics
        }
        init(_ m: TurnMetrics) { self.init(start: m.start, isRight: m.isRight, maxEdge: m.maxEdge, duration: m.duration, metrics: StoredRun.data(m)) }
    }
    /// The same for all runs between START and STOP. That of a journal is the same in all parts of it.
    /// Readable list rows have no raw source and must never be merged into another revision.
    public var listSource: UUID?
    public var listRevision: UUID?
    public var session: String
    public var sessionStart: Date
    /// nil if it is not known. Then the end of the last run is taken.
    public var sessionEnd: Date?
    public var number: Int
    public var start, end: Date
    public var msi: Int?
    public var turnCount: Int
    public var medianEdge, maxEdge, topSpeed, distance, descent: Double
    public var rough: Bool
    public var summary: Data
    /// Empty if the file does not have it.
    public var track: Data
    public var turns: [Turn]

    public init(session: String, sessionStart: Date, sessionEnd: Date?, number: Int, start: Date, end: Date, summary s: RunSummary, stored: Data, track: Data, turns: [Turn]) {
        self.session = session; self.sessionStart = sessionStart; self.sessionEnd = sessionEnd
        self.number = number; self.start = start; self.end = end
        msi = s.msi; turnCount = s.turnCount; medianEdge = s.medianEdge; maxEdge = s.maxEdge
        topSpeed = s.topSpeed; distance = s.distance; descent = s.descent; rough = s.rough
        summary = stored; self.track = track; self.turns = turns
    }

    public var mark: RunMark { RunMark(summary, start: start, end: end) }
    public var validPhoneSource: Bool {
        guard let s = StoredRun.summary(summary), s.phone != nil, s.sensors == nil, mark.id != nil,
              PhoneRevision.parent(summary) == nil,
              let object = try? JSONDecoder().decode(JSONValue.self,from:summary) else { return false }
        return object["phoneRevisionV1"] == nil || PhoneRevision.read(summary) != nil
    }

    /// Whether both are the same run. The export of the first versions has neither the ID nor parts of a second.
    public static func same(_ a: RunMark, _ b: RunMark) -> Bool {
        if let x = a.id, let y = b.id { return x == y }
        guard a.isTimed(with: b) else { return false }
        return abs(a.start.timeIntervalSince(b.start)) < 1.001 && abs(a.end.timeIntervalSince(b.end)) < 1.001
            // the database can have a run whole that the journal has only as single rows, see `RunMark.covers`
            || (a.cutOff || b.cutOff) && a.isMostly(b)
    }
}

/// Runs of a transfer whose best values and marks are still to be counted. Written down before the first one is saved, because a transfer
/// can stop or be ended at any time, and the next one finds its runs already here.
public struct TransferCredit {
    static let key = "transferCredit"
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private var waiting: [RunMark] { defaults.data(forKey: Self.key).flatMap { try? PropertyListDecoder().decode([RunMark].self, from: $0) } ?? [] }
    public var isWaiting: Bool { defaults.object(forKey: Self.key) != nil }

    public func add(_ runs: [RunMark]) {
        let old = waiting, all = old + runs.filter { r in !old.contains { TransferRun.same($0, r) } }
        guard !all.isEmpty else { return }
        defaults.set(try? PropertyListEncoder().encode(all), forKey: Self.key)
    }
    /// Those of `runs` that are waiting, in their order.
    public func among(_ runs: [RunMark]) -> [RunMark] {
        let waiting = waiting           // the list is unpacked at every access
        return runs.filter { run in waiting.contains { TransferRun.same($0, run) } }
    }
    public func done() { defaults.removeObject(forKey: Self.key) }
}

extension StoredRun {
    /// The old iPhone read runs without a zone with its own one. It goes along, otherwise their days could move.
    public static func placed(_ summary: Data, zone: String) -> Data {
        guard timeZone(summary) == nil, var o = try? JSONDecoder().decode(JSONValue.self, from: summary), case .object = o else { return summary }
        o["timeZone"] = .string(zone)
        return (try? JSONEncoder().encode(o)) ?? summary
    }

    /// The summary of a run without an ID together with the one another file knows.
    public static func identified(_ summary: Data, _ id: UUID) -> Data {
        guard runID(summary) == nil, var o = try? JSONDecoder().decode(JSONValue.self, from: summary), case .object = o else { return summary }
        o["runID"] = .string(id.uuidString)
        return (try? JSONEncoder().encode(o)) ?? summary
    }

    /// Adds only what `summary` leaves open: the rider's answer and the score the run was compared with. nil if there is nothing to add.
    /// `sameID`: then also the sensors, which were noted when the run was recorded.
    public static func completed(_ summary: Data, from other: RunSummary, sameID: Bool = false) -> Data? {
        guard let s = self.summary(summary), var o = try? JSONDecoder().decode(JSONValue.self, from: summary) else { return nil }
        var changed = false
        if s.confirmed == nil, let answer = other.confirmed { o["confirmed"] = .bool(answer); changed = true }
        if s.baselineIQ == nil, let base = other.baselineIQ { o["baselineIQ"] = .int(base); changed = true }
        if sameID, s.sensors == nil, s.phone == nil, other.phone == nil, let used = other.sensors, !used.isEmpty, let value = try? JSONValue(used) { o["sensors"] = value; changed = true }
        return changed ? try? JSONEncoder().encode(o) : nil
    }
}

/// Everything that can be taken over from another iPhone: the backup of this version, or what the first versions could already hand out,
/// which is the journal ("Export journal") and the list of runs ("Data export"). Checked completely before the rider is asked.
public struct DataTransfer: Sendable {
    /// What the list of runs says beyond the run itself.
    public struct Said: Sendable {
        public var notes: [SegmentNote] = []
        public var equipment: SkiDayNote?
    }
    enum Source: Sendable {
        case backup(URL), list([(run: TransferRun, said: Said)])
        /// `cutOff`: only the runs that were rebuilt after an interruption, or only the others.
        case journal(URL, cutOff: Bool)
    }

    let sources: [Source]
    /// The runs of all files in the order of `reader`.
    private var entries = [TransferPlan.Entry]()
    /// Every run once.
    public private(set) var runs = [RunMark]()
    /// Runs that come with their track or turns.
    public private(set) var complete = 0
    /// Runs the rider has deleted on the other iPhone. An older file may still have them, they are not taken from it.
    public private(set) var deleted = [RunMark]()
    /// Runs that would have come back that way.
    public private(set) var leftOut = 0
    /// With a journal and a list of runs: how many are only in one of them. That does not mean that they were deleted.
    public private(set) var onlyInJournal = 0, onlyInList = 0
    /// Runs that may be another one of the files by their times, see `TransferPlan`.
    public private(set) var unclear = 0
    /// A journal was taken from an app at work.
    public private(set) var isInUse = false
    public private(set) var photos = 0, tracks = 0
    /// Records of a journal that nobody can read. They are left out.
    public private(set) var unreadable = 0
    public private(set) var settings: Data?
    public private(set) var coach: Data?
    public private(set) var notes: Data?
    public var hasSettings: Bool { settings != nil }

    public struct Header: Codable, Sendable {
        public static let current = 1
        public var version = Header.current, created: Date
        public init(created: Date) { self.created = created }
    }

    /// `urls`: copies that belong to the app. Reads them completely, so do not call it on the main thread. If this throws, one of them cannot be used.
    public init(_ urls: [URL]) throws {
        var backups = [Source](), journals = [URL](), lists = [Source]()
        for url in Self.sorted(urls) {
            if BackupFile.isBackup(url) { backups.append(.backup(url)) }
            else if RunJournal.isDatabase(url) {
                try RunJournal.check(url)
                journals.append(url)
            } else { lists.append(.list(try Self.list(Data(contentsOf: url)))) }
        }
        // the richest first: what comes later only completes it. A rebuilt run has no score, so a whole one goes before it
        sources = backups + journals.map { .journal($0, cutOff: false) } + lists + journals.map { .journal($0, cutOff: true) }
        guard !sources.isEmpty else { throw BackupFile.Problem.notABackup }
        for url in journals {
            deleted += try RunJournal(reading: url).deletedRuns()
            isInUse = isInUse || RunJournal.isInUse(url)
        }
        for (n, source) in sources.enumerated() { try look(source, n) }
        let plan = plan(here: [], deletedHere: [])
        runs = plan.new
        complete = plan.groups.filter { $0.status == .new && $0.isComplete }.count
        leftOut = plan.groups.filter { $0.status == .leftOut }.count
        unclear = plan.unclear.count
        if !journals.isEmpty, !lists.isEmpty {
            func numbers(_ f: (Source) -> Bool) -> Set<Int> { Set(sources.indices.filter { f(sources[$0]) }) }
            let j = numbers { if case .journal = $0 { true } else { false } }, l = numbers { if case .list = $0 { true } else { false } }
            for g in plan.groups where g.status == .new {
                if !g.sources.isDisjoint(with: j), g.sources.isDisjoint(with: l) { onlyInJournal += 1 }
                if !g.sources.isDisjoint(with: l), g.sources.isDisjoint(with: j) { onlyInList += 1 }
            }
        }
        guard !runs.isEmpty || settings != nil else { throw BackupFile.Problem.notABackup }
    }

    /// The same order however they were chosen: a run gets its values from the first file that has it. The newest backup, then the largest file.
    private static func sorted(_ urls: [URL]) -> [URL] {
        func made(_ url: URL) -> Double {
            guard BackupFile.isBackup(url), let first = try? BackupFile.Reader(url).next(), let h = try? PropertyListDecoder().decode(Header.self, from: first.1) else { return 0 }
            return h.created.timeIntervalSince1970
        }
        let all = urls.map { (url: $0, made: made($0), size: (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int) ?? 0) }
        return all.sorted { a, b in
            if a.made != b.made { return a.made > b.made }
            if a.size != b.size { return a.size > b.size }
            guard let x = try? Data(contentsOf: a.url, options: .mappedIfSafe), let y = try? Data(contentsOf: b.url, options: .mappedIfSafe) else { return false }
            return x.lexicographicallyPrecedes(y)
        }.map(\.url)
    }

    /// Compares the files with the runs of this iPhone. `deletedHere`: those the rider has deleted on it.
    public func plan(here: [TransferPlan.Known], deletedHere: [RunMark]) -> TransferPlan {
        TransferPlan(entries, here: here, deletedHere: deletedHere, deletedThere: deleted)
    }

    private mutating func look(_ source: Source, _ number: Int) throws {
        func add(_ r: TransferRun) { entries.append(.init(source: number, run: .init(r.mark, turns: r.turnCount), isComplete: !r.track.isEmpty || !r.turns.isEmpty)) }
        if case .backup(let url) = source {
            var first = true, header = false
            var sourceSettings: Data?, sourceCoach: Data?, sourceNotes: Data?
            let decoder = PropertyListDecoder()
            try BackupFile.read(url) { kind, data in
                if first {
                    guard kind == .header, let h = try? decoder.decode(Header.self, from: data) else { throw BackupFile.Problem.damaged }
                    guard h.version <= Header.current else { throw BackupFile.Problem.newerVersion }
                    first = false; header = true
                    return
                }
                switch kind {
                case .run:
                    guard let r = try? decoder.decode(TransferRun.self, from: data) else { throw BackupFile.Problem.damaged }
                    add(r)
                case .settings: guard SettingsTransfer.read(data) != nil else { throw BackupFile.Problem.damaged }; sourceSettings = data
                case .coach: sourceCoach = data
                case .notes: sourceNotes = data
                case .photo: photos += 1
                case .track: tracks += 1
                case .header, .end: break
                }
            }
            guard header else { throw BackupFile.Problem.damaged }
            // Sources are newest first. Keep last-record semantics within a single file.
            settings = settings ?? sourceSettings
            coach = coach ?? sourceCoach
            notes = notes ?? sourceNotes
        } else {
            unreadable += try each(source) { r, _ in add(r) }
        }
    }

    // MARK: reading

    /// Returns the number of records that could not be read.
    @discardableResult private func each(_ source: Source, _ use: (TransferRun, Said) throws -> Void) throws -> Int {
        var bad = 0, reader = RunReader(source)
        while let next = try reader.next() { if let r = next.run { try use(r, next.said) } else { bad += 1 } }
        return bad
    }

    /// The runs of all files one after the other.
    public func reader() -> [RunReader] { sources.map(RunReader.init) }

    public struct RunReader {
        private var backup: BackupFile.Reader?, url: URL?, name = ""
        private var journal: RunJournal?, records = [(recording: Int64, record: Int64)](), first = [Int64: Date](), numbers = [Int64: Int]()
        private var list = [(run: TransferRun, said: Said)]()
        private var cutOff: Bool?
        private var edits = Set<UUID>()
        private var deleted = [RunMark]()
        /// Cut off, and only in single rows of the journal.
        private var unfinished = [(recording: Int64, entry: RunJournal.Entry)]()

        init(_ source: Source) {
            switch source {
            case .backup(let u): url = u
            case .journal(let u, let c): url = u; cutOff = c
            case .list(let l): list = l.reversed()
            }
        }

        /// nil at the end. `run` is nil for a record of a journal that cannot be read.
        public mutating func next() throws -> (run: TransferRun?, said: Said)? {
            if let u = url {
                url = nil
                name = u.path
                if cutOff != nil { let j = try RunJournal(reading: u); journal = j; records = try j.finishedRuns().reversed()
                    edits = Set(try j.timelineIDs())
                    deleted = try j.deletedRuns()
                     if cutOff == true { unfinished = try j.unfinishedRuns().reversed() } } else { backup = try BackupFile.Reader(u) }
            }
            if let backup {
                while let (kind, data) = try backup.next() {
                    if kind == .run { return (try PropertyListDecoder().decode(TransferRun.self, from: data), Said()) }
                }
                return nil
            }
            if let journal {
                while let r = records.popLast() {
                    guard let e = try journal.finishedRun(r.record) else {
                        if try journal.isReadable(r.record) { continue }       // the rider has deleted it
                        if cutOff == true { continue }      // counted among the others
                        return (nil, Said())
                    }
                    if let id = e.id, edits.remove(id) != nil {
                        if cutOff == true { continue }
                        guard var saved = try journal.timeline(id) else { throw CocoaError(.fileReadCorruptFile) }
                        saved.session = "journal \(name) \(r.recording)"
                        return (saved, Said())
                    }
                    let run = transferred(e, of: r.recording)
                    if e.cutOff == cutOff { return (run, Said()) }
                }
                if cutOff == false {
                    while let id = edits.min(by: { $0.uuidString < $1.uuidString }) {
                        edits.remove(id)
                        guard var saved = try journal.timeline(id) else { throw CocoaError(.fileReadCorruptFile) }
                        if deleted.contains(where: { $0.covers(saved.mark,cutOff:false) }) { continue }
                        saved.session = "journal \(name) edited \(saved.sessionStart.timeIntervalSinceReferenceDate)"
                        return (saved,Said())
                    }
                }
                return unfinished.popLast().map { (transferred($0.entry, of: $0.recording), Said()) }
            }
            return list.popLast().map { ($0.run, $0.said) }
        }

        private mutating func transferred(_ e: RunJournal.Entry, of recording: Int64) -> TransferRun {
            let m = e.mark, begun = first[recording] ?? m.start, n = (numbers[recording] ?? 0) + 1
            first[recording] = begun; numbers[recording] = n
            return TransferRun(session: "journal \(name) \(recording)", sessionStart: begun, sessionEnd: nil, number: n, start: m.start, end: m.end, summary: e.run.summary,
                               // a new ID at every reading would make another run of it each time
                               stored: StoredRun.data(e.run.summary, id: e.id, zone: e.zone), track: StoredRun.data(e.run.track), turns: e.run.turns.map(TransferRun.Turn.init))
        }
    }

    /// Photos and imported tracks. What is already there stays, and nothing is ever written outside of the two folders.
    /// Returns how many could not be added.
    public func addFiles(photos: URL = DayPhotos.standard, tracks: ImportedTracks = .app) throws -> Int {
        var failed = 0
        for case .backup(let url) in sources {
            try BackupFile.read(url) { kind, data in
                switch kind {
                case .photo:
                    guard let f = try? PropertyListDecoder().decode(Photo.self, from: data), f.isSound else { failed += 1; return }
                    let folder = photos.appendingPathComponent(f.day, isDirectory: true), target = folder.appendingPathComponent(f.name)
                    guard !FileManager.default.fileExists(atPath: target.path) else { return }
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        try f.data.write(to: target, options: .atomic)
                    } catch { failed += 1 }
                case .track:
                    guard let t = try? JSONDecoder().decode(ImportedTrack.self, from: data) else { failed += 1; return }
                    do { try tracks.add(t) } catch ImportedTracks.Refusal.known {} catch { failed += 1 }
                default: break
                }
            }
        }
        return failed
    }

    public struct Photo: Codable, Sendable {
        public var day: String, name: String, data: Data
        public init(day: String, name: String, data: Data) { self.day = day; self.name = name; self.data = data }
        /// The names `DayPhotos` gives. Nothing else may choose a path.
        public var isSound: Bool {
            let parts = day.split(separator: "-", omittingEmptySubsequences: false)
            return parts.map(\.count) == [4, 2, 2] && parts.allSatisfy { $0.allSatisfy { ("0"..."9").contains($0) } }
                && name.hasSuffix(".photo") && name.dropLast(6).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && name.count > 6 && name.count < 100
        }
        /// Hands out every photo of the app. false: some of them cannot be read.
        public static func all(_ root: URL = DayPhotos.standard, _ use: (Photo) throws -> Void) throws -> Bool {
            let fm = FileManager.default
            func names(_ folder: URL) -> [String]? { fm.fileExists(atPath: folder.path) ? (try? fm.contentsOfDirectory(atPath: folder.path))?.sorted() : [] }
            guard let days = names(root) else { return false }
            var whole = true
            for day in days where Photo(day: day, name: "1.photo", data: Data()).isSound {
                let folder = root.appendingPathComponent(day, isDirectory: true)
                guard let files = names(folder) else { whole = false; continue }
                for name in files where Photo(day: day, name: name, data: Data()).isSound {
                    if let photo = try? Photo(folder.appendingPathComponent(name)) { try use(photo) } else { whole = false }
                }
            }
            return whole
        }
        public init(_ url: URL) throws { self.init(day: url.deletingLastPathComponent().lastPathComponent, name: url.lastPathComponent, data: try Data(contentsOf: url)) }
    }

    // MARK: the list of runs

    /// `MosStore.export()`, also that of the first version. It has the values of each run, but neither its track nor its turns.
    static func list(_ data: Data) throws -> [(run: TransferRun, said: Said)] {
        struct Recording: Decodable { var start: Date; var skis: String?; var boots: String?; var note: String? }
        struct Row: Decodable { var runID: UUID?; var phoneSource: UUID?; var revisionID: UUID?; var start: Date; var end: Date; var timeZone: String?; var number: Int; var summary: JSONValue; var riderNotes: [SegmentNote]?; var recording: Recording? }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            // a list that was cut off begins like one
            throw data.first(where: { !" \n\r\t".utf8.contains($0) }) == UInt8(ascii: "[") ? BackupFile.Problem.damaged : .notABackup
        }
        guard case .array = root else { throw BackupFile.Problem.notABackup }
        guard let rows = try? d.decode([Row].self, from: data) else { throw BackupFile.Problem.damaged }
        var result = [(run: TransferRun, said: Said)](), session = 0, sessionStart = Date.distantPast, last: Row?
        for row in rows.sorted(by: { $0.start < $1.start }) {
            guard row.end >= row.start, let s = try? StoredRun.filled(row.summary, blank: RunSummary()) else { throw BackupFile.Problem.damaged }
            // which runs belong together is only said for recordings with equipment
            if last == nil || row.number <= last!.number || row.recording?.start != last!.recording?.start || row.start.timeIntervalSince(last!.end) > 6 * 3600 {
                session += 1
                sessionStart = row.recording?.start ?? row.start
            }
            last = row
            var said = Said(notes: row.riderNotes ?? [])
            if let r = row.recording {
                var n = SkiDayNote()
                n.skis = r.skis ?? ""; n.boots = r.boots ?? ""; n.text = r.note ?? ""
                said.equipment = n.isEmpty ? nil : n
            }
            var item = TransferRun(session: "list \(session)", sessionStart: sessionStart, sessionEnd: nil, number: row.number, start: row.start, end: row.end, summary: s,
                                       stored: StoredRun.data(s, id: row.runID, zone: row.timeZone), track: Data(), turns: [])
            item.listSource = row.phoneSource
            item.listRevision = row.revisionID
            result.append((item,said))
        }
        return result
    }
}
#endif
