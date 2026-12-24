import Foundation

/// Whether what is recorded now will still be there tomorrow. START only leads to a recording if the database and the journal have just
/// taken something. A fault stays until the same thing has worked again: a connected sensor or a new position does not clear it.
public struct StorageGate: Equatable, Sendable {
    public enum Fault: CaseIterable, Sendable {
        /// The database is not open or did not take the session.
        case database
        /// Runs of the journal are not in the database yet.
        case recovery
        /// The journal does not take what is recorded.
        case journal
    }
    public private(set) var faults = Set<Fault>()
    public init() {}

    public var isSound: Bool { faults.isEmpty }
    /// False while single turns may get lost: then no level and no best value may come from them.
    public var keepsTurns: Bool { !faults.contains(.journal) }

    public mutating func report(_ fault: Fault) { faults.insert(fault) }
    public mutating func solved(_ fault: Fault) { faults.remove(fault) }

    /// For the ski screen and Siri. The most basic fault, because the others follow from it.
    public func message(recording: Bool) -> String? {
        guard let first = Fault.allCases.first(where: faults.contains) else { return nil }
        switch first {
        case .database:
            return "Alto cannot save runs right now, so nothing is recorded. Your earlier runs are not deleted. Check the free storage, then tap START to try again. If it stays, close Alto and open it again."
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

    /// The proof at START: the start of the recording is written to the journal and to the database. nil: there must be no recording.
    public mutating func begin<J, S>(journal: () throws -> J, session: () -> S?) -> (journal: J, session: S)? {
        guard faults.isDisjoint(with: [.database, .recovery]) else { return nil }
        guard let j = try? journal() else { faults.insert(.journal); return nil }
        faults.remove(.journal)
        guard let s = session() else { faults.insert(.database); return nil }
        return (j, s)
    }
}
