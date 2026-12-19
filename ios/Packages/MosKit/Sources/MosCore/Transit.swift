import Foundation

/// Decides when the bus stop alarm goes off. One alarm per activation.
public struct TransitAlarmLogic: Sendable {
    public struct Stop: Codable, Equatable, Sendable {
        public var name: String, lat: Double, lon: Double, radius: Double
        public init(name: String, lat: Double, lon: Double, radius: Double = 300) { self.name = name; self.lat = lat; self.lon = lon; self.radius = radius }
    }
    public enum Outcome: Equatable, Sendable {
        case far(Double), poorSignal, alarm(distance: Double, reason: Reason), alreadyFired
        public enum Reason: String, Codable, Sendable { case radius, predicted, passed, region }
    }
    public let stop: Stop
    public private(set) var fired = false
    public private(set) var closest = Double.infinity
    private var last: (t: Double, d: Double)?

    public init(stop: Stop) { self.stop = stop }
    public mutating func rearm() { fired = false; closest = .infinity; last = nil }

    public mutating func update(_ p: GeoPoint) -> Outcome {
        guard !fired else { return .alreadyFired }
        guard p.accuracy >= 0 else { return .poorSignal }
        let d = GeoMath.distance(p.lat, p.lon, stop.lat, stop.lon)
        defer { last = (p.time, d) }
        // a position that is only good to a kilometre says nothing, unless even the far edge is inside
        if p.accuracy > max(stop.radius, 150) { return d + p.accuracy <= stop.radius ? fire(d, .radius) : .poorSignal }
        closest = min(closest, d)
        if d <= stop.radius { return fire(d, .radius) }
        guard let l = last, p.time > l.t else { return .far(d) }
        let dt = p.time - l.t, closing = (l.d - d) / dt
        // fast bus: would it already be inside before the next position arrives?
        if closing > 3, d - closing * min(max(dt, 2), 8) <= stop.radius { return fire(d, .predicted) }
        // tunnel: the stop was passed between two positions
        if dt > 20, closest == d, l.d < 4 * stop.radius + 1000, d < 2.5 * stop.radius { return fire(d, .passed) }
        return .far(d)
    }

    /// iOS reported that the region was entered. The region is larger than the radius on purpose.
    public mutating func regionEntered(distance: Double?) -> Outcome {
        guard !fired else { return .alreadyFired }
        return fire(distance ?? stop.radius, .region)
    }

    private mutating func fire(_ d: Double, _ r: Outcome.Reason) -> Outcome { fired = true; return .alarm(distance: d, reason: r) }

    public static func message(_ name: String, distance: Double) -> String {
        let rounded = max(Int((distance / 50).rounded()) * 50, 50)
        return "Deine Haltestelle \(name) befindet sich ungefähr \(rounded) Meter voraus."
    }
}
