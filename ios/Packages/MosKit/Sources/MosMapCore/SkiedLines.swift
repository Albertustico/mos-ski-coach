import MosFusion

/// The lines of the "Where you skied" map. Each is drawn thin and see-through, so that ground skied often gets darker.
/// It shows where positions were recorded, not how often a piste was skied.
public enum SkiedLines {
    /// Lines of one recorded run: broken where the replay would not connect two fixes.
    public static func of(_ track: [TrackPoint]) -> [[ImportedTrack.Point]] {
        var lines = [[ImportedTrack.Point]](), open = [ImportedTrack.Point]()
        var reader = TrackReader(rated: false, noSpeed: true)
        for row in track {
            guard let p = reader.read(row)?.fix else { continue }
            if !reader.joined {
                if open.count > 1 { lines.append(open) }
                open = []
            }
            open.append(.init(lat: p.lat, lon: p.lon))
        }
        if open.count > 1 { lines.append(open) }
        return lines
    }

    /// At most `most` points in all, so that a season does not stall the map. Ends of lines stay.
    public static func thinned(_ lines: [[ImportedTrack.Point]], most: Int = 40_000) -> [[ImportedTrack.Point]] {
        let total = lines.reduce(0) { $0 + $1.count }
        guard total > most, most > 0 else { return lines }
        let step = (total + most - 1) / most
        return lines.map { line in
            line.count <= 2 ? line : line.indices.filter { $0 % step == 0 || $0 == line.count - 1 }.map { line[$0] }
        }
    }
}
