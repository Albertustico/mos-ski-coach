import Foundation
import MosFusion

/// Turns a recorded track into a flat picture seen from any side. The scale depends on the track only and not on the
/// direction of view, so a track neither grows nor shrinks while it is turned. Heights are not exaggerated.
public struct TrackProjection: Sendable {
    /// Metres east, north and up from the middle of the track, one entry per point. nil without a position, or without a
    /// height in a track that has heights.
    public let places: [Vec3?]
    /// Largest distance from the middle, at least 1 m. Everything stays inside a circle with this radius.
    public let radius: Double
    public let hasHeight: Bool
    /// Lowest point, for the lines to the ground.
    public let ground: Double
    /// The stretch without a gap or a GPS jump each point lies on. A line may only be drawn between two points of the same one.
    /// nil without a position, or with one so old that nobody knows where the rider really was.
    public let stretches: [Int?]

    public init(_ points: [TrackPoint]) {
        let origin = points.first(where: \.hasPosition)
        let high = points.contains { $0.hasPosition && $0.height != nil }
        let scale = cos((origin?.lat ?? 0) * .pi / 180)
        let raw: [Vec3?] = points.map { p in
            guard let origin, p.hasPosition, !high || p.height != nil else { return nil }
            return Vec3((p.lon - origin.lon) * 111_195 * scale, (p.lat - origin.lat) * 111_195, p.height ?? 0)
        }
        let known = raw.compactMap { $0 }
        func middle(_ v: (Vec3) -> Double) -> Double { ((known.map(v).min() ?? 0) + (known.map(v).max() ?? 0)) / 2 }
        let center = Vec3(middle(\.x), middle(\.y), middle(\.z))
        places = raw.map { $0.map { $0 - center } }
        radius = max(places.compactMap { $0?.norm }.max() ?? 0, 1)
        ground = places.compactMap { $0?.z }.min() ?? 0
        hasHeight = high
        stretches = Self.stretches(points)
    }

    /// The same rules as on the map and in the exported file: the rows repeat the last fix, so their times say nothing about a gap.
    private static func stretches(_ points: [TrackPoint]) -> [Int?] {
        var reader = TrackReader(rated: false, noSpeed: false), last: TrackPoint?, number = 0, hole = false
        return points.map { p in
            guard let row = reader.read(p) else { return nil }
            if !p.hasPosition { hole = true; return nil }
            if let fix = row.fix {
                if last != nil, hole || !reader.joined { number += 1 }
                last = fix
                hole = reader.firstHole != nil
            }
            guard let last, !hole, p.t - last.t < TrackReplay.maxGap else { return nil }
            return number
        }
    }

    /// Metres to the right and up in the picture. `azimuth` turns around the vertical, `elevation` is 0 from the side
    /// and pi/2 from above.
    public static func project(_ p: Vec3, azimuth: Double, elevation: Double) -> (x: Double, y: Double) {
        (cos(azimuth) * p.x - sin(azimuth) * p.y,
         (sin(azimuth) * p.x + cos(azimuth) * p.y) * sin(elevation) + p.z * cos(elevation))
    }

    /// Point of the track next to a place in the picture, nil if none is within `limit` metres. Where the track crosses
    /// itself in the picture, the pass closest to `current` wins.
    public func nearest(x: Double, y: Double, azimuth: Double, elevation: Double, within limit: Double, current: Int) -> Int? {
        let near = places.indices.compactMap { i -> (i: Int, d: Double)? in
            guard stretches[i] != nil, let p = places[i].map({ Self.project($0, azimuth: azimuth, elevation: elevation) }) else { return nil }
            let d = hypot(p.x - x, p.y - y)
            return d <= limit ? (i, d) : nil
        }
        guard let best = near.map(\.d).min() else { return nil }
        return near.filter { $0.d <= best + limit * 0.2 }.min { abs($0.i - current) < abs($1.i - current) }?.i
    }
}
