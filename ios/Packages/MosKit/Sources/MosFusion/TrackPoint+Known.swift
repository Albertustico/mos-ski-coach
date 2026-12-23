/// Height above sea level for a track point, 0 if unknown. The barometer alone knows only changes, so it needs a base.
/// Without a barometer the height of the location counts, but only if it is accurate enough.
public func trackHeight(base: Double?, relative: Double?, gps: Double? = nil, gpsAccuracy: Double = -1) -> Double {
    if let base, let relative { return base + relative }
    if relative == nil, let gps, gps.isFinite, gpsAccuracy > 0, gpsAccuracy <= 20 { return gps }
    return 0
}

/// A track point has plain numbers only. Where the boots sent nothing current, both angles and g are 0, so that the
/// position is kept and nobody takes an old angle for a measurement.
public extension TrackPoint {
    /// The position together with the live values that are current at this moment.
    init(t: Double, fix: LocationFix, speed: Double, alt: Double, live: LiveState) {
        self.init(t: t, lat: fix.lat, lon: fix.lon, speed: speed, alt: alt,
                  edgeLeft: live.stale ? 0 : live.edgeLeft, edgeRight: live.stale ? 0 : live.edgeRight,
                  g: live.stale ? 0 : live.g, fixTime: fix.t, accuracy: fix.accuracy,
                  boots: abs(t - live.bootsTime) <= 0.15 ? live.boots : nil)       // a boot moves too fast for an older one
    }

    /// Edge angles, nil if they were not measured. Pass `RunSummary.measured`: without a reliable turn no angle of the
    /// run may be shown. Exactly 0 for both boots means that nothing was known, for example with the phone alone.
    func edges(measured: Bool = true) -> (left: Double?, right: Double?) {
        guard measured, edgeLeft != 0 || edgeRight != 0 else { return (nil, nil) }
        func known(_ v: Double) -> Double? { v.isFinite ? abs(v) : nil }
        return (known(edgeLeft), known(edgeRight))
    }

    func strongestEdge(measured: Bool = true) -> Double? {
        let e = edges(measured: measured)
        return [e.left, e.right].compactMap { $0 }.max()
    }

    /// nil if the load was not measured.
    var knownG: Double? { g.isFinite && g > 0 ? g : nil }
}

/// The one check for coordinates, used by the map, the replay and every export. 0, 0 is how an unknown position is stored.
public func isPosition(lat: Double, lon: Double) -> Bool {
    lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 && !(lat == 0 && lon == 0)
}

public extension TrackPoint {
    /// False if the position is unknown or impossible. Such a point must not be drawn, exported or bridged.
    var hasPosition: Bool { isPosition(lat: lat, lon: lon) }
}

/// An unknown speed is stored as a negative number, like in Core Location. The files stay readable for older versions.
public extension TrackPoint {
    /// m/s, nil if it was not measured or too old at this point.
    var knownSpeed: Double? { speed.isFinite && speed >= 0 ? speed : nil }
}

public extension TurnMetrics {
    /// m/s, nil if unknown. Turns saved by older versions have 0 without GPS, and nobody turns at 0.
    var knownSpeed: Double? { speed.isFinite && speed > 0 ? speed : nil }
    /// True during the first second after the turn, the only time to talk about it. An end in the future is a wrong clock;
    /// 0.1 s are allowed because the boots and the caller do not read the clock at the same moment.
    func justEnded(at now: Double) -> Bool { end.isFinite && now - end < 1 && end <= now + 0.1 }
}
