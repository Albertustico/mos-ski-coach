import Foundation

/// What Apple Health should hold for one ski day, copied from the database before any asynchronous work.
public struct HealthDay: Equatable, Sendable {
    public struct Descent: Equatable, Sendable {
        public let start: Date, end: Date, distance: Double
        /// s without the pauses. Calories only count for this time.
        public let active: Double
        /// `active` nil: there was no pause.
        public init(start: Date, end: Date, distance: Double, active: Double? = nil) {
            self.start = start; self.end = end; self.distance = distance
            self.active = active ?? end.timeIntervalSince(start)
        }
        /// Names the run inside its ski day.
        public var key: String { HealthDay.key(start) }
    }
    public let start: Date, end: Date, height: Double, runs: [Descent]
    public init(start: Date, end: Date, height: Double, runs: [Descent]) {
        self.start = start; self.end = end; self.height = height; self.runs = runs
    }
    public static func key(_ date: Date) -> String { String(Int64((date.timeIntervalSinceReferenceDate * 1_000_000).rounded())) }
    public var key: String { Self.key(start) }
    fileprivate var content: String {
        ([Self.key(end), String(height)] + runs.sorted { $0.start < $1.start }.map { r in
            // Without a pause the text stays as it was, otherwise every day of the past would be written to Health again.
            "\(r.key)-\(Self.key(r.end))-\(r.distance)" + (r.active == r.end.timeIntervalSince(r.start) ? "" : "-\(r.active)")
        })
            .joined(separator: ";")
    }
}

/// One object of the app in Health, as far as deciding about it needs.
public struct HealthObject: Equatable, Sendable {
    public let id: UUID
    /// nil for objects written without a ski day ID. They are never deleted by Alto.
    public let session: UUID?
    public let revision: Int?
    public let isWorkout: Bool
    public init(id: UUID, session: UUID?, revision: Int?, isWorkout: Bool) {
        self.id = id; self.session = session; self.revision = revision; self.isWorkout = isWorkout
    }
}

/// Which objects of one ski day may go. Only the ski day ID decides, never a time.
public struct HealthCleanup: Equatable, Sendable {
    /// The wanted revision is stored completely, so nothing has to be saved.
    public let stored: Bool
    /// Left over from a save of the wanted revision that did not finish. Goes before saving again.
    public let leftovers: [UUID]
    /// Earlier revisions. They go only after the wanted one is stored, or when the day has nothing left to hold.
    public let outdated: [UUID]

    public init(_ found: [HealthObject], session: UUID, revision: Int) {
        let own = found.filter { $0.session == session }
        let complete = own.contains { $0.isWorkout && $0.revision == revision }
        stored = complete
        leftovers = complete ? [] : own.filter { $0.revision == revision }.map(\.id)
        outdated = own.filter { $0.revision != revision }.map(\.id)
    }
}

/// The ski days handed to Health: their IDs, their revision and what is still to be done. Written to disk before the first
/// operation in Health, so that a repeat after a crash finds the same objects and adds no copy.
public struct HealthLedger: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// Stays with the ski day for good and marks every object of it in Health.
        public let session: UUID
        public let day: String
        /// Grows with every change of what Health should hold.
        public private(set) var revision = 0
        public fileprivate(set) var pending = false
        /// Health has held the day. Until then it is only created under the consent it was asked for.
        public fileprivate(set) var saved = false
        fileprivate var consent: Int
        fileprivate var content = ""

        fileprivate init(day: String, consent: Int) { session = UUID(); self.day = day; self.consent = consent }

        fileprivate mutating func change(to new: String) {
            content = new
            revision += 1
            pending = true
        }
    }

    /// What one queued write was started for.
    public struct Ticket: Equatable, Sendable {
        public let day: String, session: UUID, revision: Int, consent: Int
    }

    public enum Step: Equatable, Sendable {
        /// Store the revision, then delete what is older.
        case save(Ticket)
        /// The day has nothing left to hold: delete its objects, write nothing.
        case remove(Ticket)
        /// It would need a new entry and the export is off. It waits.
        case hold
    }

    public private(set) var entries = [String: Entry]()
    private var consent = 0
    public init() {}

    public func entry(_ day: String) -> Entry? { entries[day] }
    public var pending: [String] { entries.values.filter(\.pending).map(\.day).sorted() }

    /// The rider switched the export off. What is queued saves nothing any more, also if it is switched on again later.
    public mutating func optOut() { consent += 1 }

    /// A ski day ended. false: there is nothing to do.
    @discardableResult public mutating func finish(_ day: HealthDay, enabled: Bool) -> Bool {
        guard enabled, entries[day.key] != nil || !day.runs.isEmpty else { return false }
        var e = entries[day.key] ?? Entry(day: day.key, consent: consent)
        e.consent = consent
        if e.content != day.content { e.change(to: day.content) }
        entries[day.key] = e
        return e.pending
    }

    /// The rider counted, rejected or deleted a run. Only days that went through the export are touched.
    @discardableResult public mutating func changed(_ day: HealthDay, enabled: Bool) -> Bool {
        guard var e = entries[day.key] else { return false }
        if enabled { e.consent = consent }
        if e.content != day.content { e.change(to: day.content) }
        entries[day.key] = e
        return e.pending
    }

    /// What to do now for a pending day. A day that cannot be found in the database is not a reason to delete anything,
    /// so the caller does not ask then.
    public func step(_ day: HealthDay, enabled: Bool) -> Step? {
        guard let e = entries[day.key], e.pending else { return nil }
        let ticket = Ticket(day: day.key, session: e.session, revision: e.revision, consent: consent)
        guard !day.runs.isEmpty else { return .remove(ticket) }
        return enabled && (e.saved || e.consent == consent) ? .save(ticket) : .hold
    }

    /// Asked again after every wait: no newer answer for this day has arrived.
    public func isCurrent(_ t: Ticket) -> Bool { entries[t.day]?.revision == t.revision && entries[t.day]?.session == t.session }

    /// Asked again after every wait and before every write: saving is still wanted.
    public func maySave(_ t: Ticket, enabled: Bool) -> Bool { enabled && consent == t.consent && isCurrent(t) }

    /// Health holds the day, in this revision or an earlier one.
    public mutating func stored(_ t: Ticket) {
        guard entries[t.day]?.session == t.session else { return }
        entries[t.day]?.saved = true
    }

    /// Everything of this ticket is done: saved and cleaned up, or removed.
    public mutating func done(_ t: Ticket, holdsDay: Bool) {
        guard isCurrent(t) else { return }
        entries[t.day]?.pending = false
        entries[t.day]?.saved = holdsDay
    }
}
