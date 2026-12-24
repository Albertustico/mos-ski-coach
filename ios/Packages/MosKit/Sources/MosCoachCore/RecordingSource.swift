/// What measures a recording. The two are never mixed and never swapped while a recording runs or is paused.
public enum RecordingSource: String, Equatable, Sendable { case bootSensors, iPhone }

/// The source the rider has chosen, and the one that is recording. Missing sensors never turn into the iPhone by themselves.
public struct SourceChoice: Equatable, Sendable {
    /// For the next recording.
    public private(set) var preferred: RecordingSource
    /// Fixed from START to STOP, also in a pause. nil: nothing is recorded.
    public private(set) var recording: RecordingSource?
    public init(preferred: RecordingSource) { self.preferred = preferred }

    /// What the screens describe: the running source, otherwise the chosen one.
    public var current: RecordingSource { recording ?? preferred }

    public enum Start: Equatable, Sendable {
        case record(RecordingSource)
        /// Boot sensors are chosen, but not both are there. The rider decides.
        case ask
    }
    /// What START may do now. `connected`: boot sensors with a connection.
    public func start(connected: Int) -> Start {
        preferred == .bootSensors && connected < 2 ? .ask : .record(preferred)
    }

    /// false: a recording runs or is paused, nothing has changed.
    public mutating func prefer(_ source: RecordingSource) -> Bool {
        guard recording == nil else { return false }
        preferred = source
        return true
    }
    /// START. A source for this recording only leaves the choice for the next one alone.
    /// false: something is recorded already, and that keeps its source.
    public mutating func begin(_ source: RecordingSource) -> Bool {
        guard recording == nil else { return false }
        recording = source
        return true
    }
    /// STOP.
    public mutating func end() { recording = nil }

    /// The iPhone is chosen although both boot sensors are connected. Worth a question before START, never a change by itself.
    public func offersSensors(connected: Int) -> Bool { recording == nil && preferred == .iPhone && connected == 2 }
}
