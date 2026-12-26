import Foundation

/// The one rule for whether the way between two neighbouring positions is known. The distance of a run, the replay, the map, the
/// exports and a recovered run have to agree on it, otherwise the same run has two lengths.
public enum GPSLink {
    public static let maxGap = 5.0          // s, from here on nobody knows the way in between
    public static let maxSpeed = 55.0       // m/s, a faster step is a GPS jump
    static let maxFixError = 10.0           // m, the most that the error of one position may add to a step

    /// `seconds` from the first position to the second. An unknown accuracy counts as 5 m.
    public static func connected(seconds dt: Double, metres: Double, accuracy a: Double?, _ b: Double?) -> Bool {
        // Positions in quick succession are further apart than the skier went, but only by their own error.
        let error = [a, b].reduce(0.0) { sum, x in sum + min(x.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 5, maxFixError) }
        return dt > 0 && dt < maxGap && metres <= maxSpeed * dt + error
    }

    /// Metres between two neighbouring positions, for the rule above and for the length of a way. Whoever measures otherwise gets another
    /// answer at the limit and another length of the same run.
    public static func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        hypot((lat2 - lat1) * 111_195, (lon2 - lon1) * 111_195 * cos((lat1 + lat2) * .pi / 360))
    }
    static func metres(_ a: LocationFix, _ b: LocationFix) -> Double { metres(a.lat, a.lon, b.lat, b.lon) }

    static func connected(_ a: LocationFix, _ b: LocationFix) -> Bool {
        connected(seconds: b.t - a.t, metres: metres(a, b), accuracy: a.accuracy, b.accuracy)
    }
}
