/// The small dots of the turns have the same size at every zoom. Zoomed out they run into each other and hide the track,
/// so they are shown only while there is room between them.
public enum DotRoom {
    /// Points between two dots below which they are left out. A dot is 8 points wide.
    public static let spacing = 10.0

    /// `places`: the dots in the order of the turns.
    public static func fits(_ places: [(lat: Double, lon: Double)], metresPerPoint: Double) -> Bool {
        let steps = zip(places, places.dropFirst()).map { metres($0.lat, $0.lon, $1.lat, $1.lon) }.sorted()
        guard !steps.isEmpty, metresPerPoint > 0 else { return true }
        return steps[steps.count / 2] / metresPerPoint >= spacing
    }
}
