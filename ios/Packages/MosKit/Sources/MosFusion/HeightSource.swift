import Foundation

/// Which height counts: the barometer, set to sea level once with GPS, or GPS alone. That a phone has a barometer does not mean that
/// it sends anything. The two are never mixed within a recording: between them lie metres that nobody has skied. If the barometer falls
/// silent later, the height is unknown until it comes back.
public struct HeightSource: Sendable {
    /// s without any value after the start, until GPS has to do.
    public static let patience = 20.0
    /// s, an older value of the barometer belongs to another place. It sends about once a second, also while standing.
    public static let maxAge = 5.0
    /// m, a rougher GPS height is no height.
    public static let maxError = 20.0

    private let hasBarometer: Bool, start: Double
    /// Height at which the barometer has its zero.
    private var base: Double?
    private var barometer: (relative: Double, t: Double)?
    private var gps: (altitude: Double, accuracy: Double)?
    /// The last height that came from GPS because the barometer had not sent anything.
    private var instead: (altitude: Double, t: Double)?

    public init(hasBarometer: Bool, start: Double, base: Double? = nil) { self.hasBarometer = hasBarometer; self.start = start; self.base = base }

    public var barometerWorks: Bool { barometer != nil }
    private func isSilent(at t: Double) -> Bool { barometer.map { abs(t - $0.t) > Self.maxAge } ?? true }

    /// Returns the height to go on with, nil while it is unknown.
    public mutating func barometer(_ relative: Double, t: Double) -> Double? {
        guard relative.isFinite else { return nil }
        // it begins late: from the height where GPS has got to, so that the change is no descent
        if base == nil, let instead, t - instead.t <= Self.maxAge { base = instead.altitude - relative }
        barometer = (relative, t)
        return base.map { $0 + relative }
    }

    /// The height of a position. Returns it if GPS is what counts.
    public mutating func location(altitude: Double, accuracy: Double, t: Double) -> Double? {
        gps = (altitude, accuracy)
        guard altitude.isFinite, accuracy > 0 else { return nil }
        // without a base there is no height and no descent, so after a while a rough one has to do
        if base == nil, let b = barometer, abs(t - b.t) <= Self.maxAge, accuracy < Self.maxError || t - start > Self.patience {
            base = altitude - b.relative
        }
        guard base == nil, isSilent(at: t), !hasBarometer || t - start > Self.patience, accuracy <= Self.maxError else { return nil }
        instead = (altitude, t)
        return altitude
    }

    /// For the track, 0 if unknown.
    public func height(at t: Double) -> Double {
        let silent = isSilent(at: t)
        if silent, base != nil { return 0 }
        return trackHeight(base: base, relative: silent ? nil : barometer?.relative, gps: gps?.altitude, gpsAccuracy: gps?.accuracy ?? -1)
    }
}
