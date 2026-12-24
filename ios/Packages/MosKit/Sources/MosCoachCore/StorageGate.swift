import Foundation

/// Whether what is recorded now will still be there tomorrow. START only leads to a recording if the database and the journal have just
/// taken something. A fault stays until the same thing has worked again: a connected sensor or a new position does not clear it.
/// Without the database the rider can choose to record into the journal only, see `beginSecured`.
public struct StorageGate: Equatable, Sendable {
    public enum Fault: CaseIterable, Sendable {
        /// The journal does not take what is recorded.
        case journal
        /// The database is not open or did not take the session.
        case database
        /// Runs of the journal are not in the database yet.
        case recovery
    }
    public private(set) var faults = Set<Fault>()
    /// The running recording goes into the journal only.
    public private(set) var isSecuredOnly = false
    public init() {}

    public var isSound: Bool { faults.isEmpty }
    /// False while single turns may get lost or are not in the database: then no level and no best value may come from them.
    public var keepsTurns: Bool { keepsJournal && !isSecuredOnly }
    /// What is recorded is on the disk, at least in the journal.
    public var keepsJournal: Bool { !faults.contains(.journal) }
    /// Whether it makes sense to ask the rider for `beginSecured`: the database is what is missing.
    public var maySecure: Bool { !faults.isDisjoint(with: [.database, .recovery]) }

    public mutating func report(_ fault: Fault) { faults.insert(fault) }
    public mutating func solved(_ fault: Fault) { faults.remove(fault) }

    /// For the ski screen and Siri. The most basic fault, because the others follow from it.
    public func message(recording: Bool) -> String? {
        guard let first = Fault.allCases.first(where: faults.contains) else { return nil }
        if recording, isSecuredOnly, first != .journal {
            return "Backup recording. Your runs are only secured for now, without best values, levels or trophies. Alto adds them to your runs as soon as the database opens again."
        }
        switch first {
        case .database:
            return "Alto cannot open your runs right now, so nothing is recorded. Your earlier runs are not deleted. Check the free storage, then tap START to try again. If it stays, close Alto and open it again."
        case .recovery:
            return recording ? "A run is not in the database yet. Alto tries again at the next START. Check the free storage."
                : "Not every run is saved yet, so nothing new is recorded. Check the free storage, then tap START to try again."
        case .journal:
            return recording ? "Journal not available. Check the free storage."
                : "The journal cannot be written, so nothing is recorded. Check the free storage, then tap START to try again."
        }
    }

    /// Tries again what has failed. Not during a recording. `reopen`: true if the database is open now, and then the journal may have runs
    /// for it. Returns whether both work.
    public mutating func repair(reopen: () -> Bool, recover: () -> Bool) -> Bool {
        if faults.contains(.database) {
            guard reopen() else { return false }
            faults.remove(.database)
            faults.insert(.recovery)
        }
        if faults.contains(.recovery) {
            guard recover() else { return false }
            faults.remove(.recovery)
        }
        return true
    }

    /// Only after the rider has explicitly asked for it. The start is written to the journal, the runs reach the database later with
    /// `repair`. nil: the journal did not take it either, there must be no recording. Ends with `endSecured`.
    public mutating func beginSecured<J>(journal: () throws -> J) -> J? {
        guard maySecure else { return nil }
        guard let j = try? journal() else { faults.insert(.journal); return nil }
        faults.remove(.journal)
        isSecuredOnly = true
        return j
    }
    /// After STOP, as soon as the last run is in the journal.
    public mutating func endSecured() { isSecuredOnly = false }

    /// The proof at START: the start of the recording is written to the journal and to the database. nil: there must be no recording.
    public mutating func begin<J, S>(journal: () throws -> J, session: () -> S?) -> (journal: J, session: S)? {
        guard faults.isDisjoint(with: [.database, .recovery]) else { return nil }
        guard let j = try? journal() else { faults.insert(.journal); return nil }
        faults.remove(.journal)
        guard let s = session() else { faults.insert(.database); return nil }
        return (j, s)
    }
}
