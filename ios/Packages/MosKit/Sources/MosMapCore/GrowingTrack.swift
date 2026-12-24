import MosFusion

/// The line on the map. A recording gets a new position every second for hours, and every time the map is told to draw it again.
/// Only the new rows are read then, and only the short open end has to be drawn again.
/// `closed` and `open` together are always the steps of `TrackReplay(track)`.
public struct GrowingTrack: Sendable {
    /// From one GPS fix to the next.
    public struct Step: Equatable, Sendable {
        public struct Place: Equatable, Sendable { public let t, lat, lon: Double }
        public let from, to: Place
        /// At the end of the step: angle of the stronger boot in degrees and speed in m/s, nil where unknown.
        public let edge, speed: Double?
        init(_ a: TrackPoint, _ b: TrackPoint) {
            from = Place(t: a.t, lat: a.lat, lon: a.lon)
            to = Place(t: b.t, lat: b.lat, lon: b.lon)
            edge = b.strongestEdge()
            speed = b.knownSpeed
        }
    }
    public enum Change: Equatable, Sendable {
        case none
        /// Only `open` is new.
        case open
        case all
    }
    /// Steps in `open` before they are closed, 4 minutes of skiing.
    static let block = 240

    public private(set) var closed: [Step] = [], open: [Step] = []
    private var reader = TrackReader(rated: true, noSpeed: true)
    private var fix: TrackPoint?
    private var count = 0
    private var first, last: TrackPoint?

    public init() {}

    /// Another track, or one that did not just grow, is read from its beginning.
    public mutating func update(_ track: [TrackPoint]) -> Change {
        let same = count > 0 && track.count >= count && track[0] == first && track[count - 1] == last
        if same && track.count == count || count == 0 && track.isEmpty { return .none }
        // the meaning of the speeds before can change with the first one that is not 0
        let grown = same && (!reader.noSpeed || TrackReader.hasNoSpeed(track[count...]))
        if !grown {
            self = GrowingTrack()
            reader = TrackReader(rated: true, noSpeed: TrackReader.hasNoSpeed(track[...]))
        }
        for raw in track[count...] {
            guard let new = reader.read(raw)?.fix else { continue }
            if let fix, TrackReplay.connected(fix, new) { open.append(Step(fix, new)) }
            fix = new
        }
        count = track.count
        first = track.first
        last = track.last
        guard open.count >= Self.block else { return grown ? .open : .all }
        closed += open
        open = []
        return .all
    }

    /// As `TrackReplay.steps(in:)`: only what lies completely inside.
    public func steps(in range: ClosedRange<Double>) -> [Step] {
        [closed, open].flatMap { $0.filter { $0.from.t >= range.lowerBound && $0.to.t <= range.upperBound } }
    }
}
