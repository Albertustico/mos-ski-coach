import Foundation

public struct LocationFix: Codable, Equatable, Sendable {
    public var t, lat, lon, speed, course: Double   // m/s, deg clockwise from north; course < 0 = unknown
    public var accuracy: Double?                    // horizontal, m
    public init(t: Double, lat: Double, lon: Double, speed: Double, course: Double, accuracy: Double? = nil) {
        self.t = t; self.lat = lat; self.lon = lon; self.speed = speed; self.course = course
        self.accuracy = accuracy
    }
    /// As the system reports it. A good position says nothing about the other two: a negative accuracy means that the speed or the
    /// course beside it is no measurement, whatever number stands there. Both are -1 then.
    public init(t: Double, lat: Double, lon: Double, speed: Double, speedAccuracy: Double, course: Double, courseAccuracy: Double, accuracy: Double) {
        self.init(t: t, lat: lat, lon: lon, speed: speedAccuracy >= 0 && speed >= 0 ? speed : -1,
                  course: courseAccuracy >= 0 && course >= 0 ? course : -1, accuracy: accuracy)
    }
}

public enum Geo {
    public static let metersPerDegree = 111_320.0
    /// Local east/north offset in metres.
    public static func offset(_ lat0: Double, _ lon0: Double, _ lat: Double, _ lon: Double) -> (e: Double, n: Double) {
        ((lon - lon0) * metersPerDegree * cos(lat0 * .pi / 180), (lat - lat0) * metersPerDegree)
    }
    public static func distance(_ a: LocationFix, _ b: LocationFix) -> Double {
        let d = offset(a.lat, a.lon, b.lat, b.lon)
        return hypot(d.e, d.n)
    }
    /// Wraps to -180...180.
    public static func wrap(_ a: Double) -> Double {
        let r = (a + 180).truncatingRemainder(dividingBy: 360)
        return (r < 0 ? r + 360 : r) - 180
    }
}

/// Centre lines of pistes and lifts from ski_lines_at.json, with a simple grid index.
public final class PisteIndex: @unchecked Sendable {   // immutable after init
    struct Line { var lat: [Double]; var lon: [Double]; var ele: [Double]; var station: [Double] }
    struct File: Decodable { var runs: [[Double]]; var lifts: [[Double]] }
    struct Ref { var line: Int; var segment: Int }
    public struct Hit: Sendable {
        public var line: Int
        public var distance: Double     // m
        public var station: Double      // m from the top
        public var bearing: Double      // direction of the line, runs point downhill
        public var mapSlope: Double     // deg, from the map elevation
    }

    private let runs: [Line], lifts: [Line]
    private let runGrid: [Int: [Ref]], liftGrid: [Int: [Ref]]
    private static let cell = 0.004

    public init(json: Data) throws {
        let f = try JSONDecoder().decode(File.self, from: json)
        var budget = 4000000
        for line in f.runs + f.lifts {
            guard line.count >= 6, line.count % 3 == 0 else { throw CocoaError(.fileReadCorruptFile) }
            for i in stride(from:0,to:line.count,by:3) {
                guard (-180...180).contains(line[i]),(-90...90).contains(line[i+1]),
                      (-500...9000).contains(line[i+2]) else { throw CocoaError(.fileReadCorruptFile) }
                if i > 0 {
                    let x = abs(Int(line[i]/Self.cell)-Int(line[i-3]/Self.cell))+1
                    let y = abs(Int(line[i+1]/Self.cell)-Int(line[i-2]/Self.cell))+1
                    budget -= x*y
                    guard budget >= 0 else { throw CocoaError(.fileReadCorruptFile) }
                }
            }
        }
        runs = f.runs.compactMap { Self.line($0, downhill: true) }
        lifts = f.lifts.compactMap { Self.line($0, downhill: false) }
        runGrid = Self.grid(runs)
        liftGrid = Self.grid(lifts)
    }

    public var counts: (runs: Int, lifts: Int) { (runs.count, lifts.count) }

    public func nearestRun(lat: Double, lon: Double, within d: Double, window: Double) -> Hit? {
        nearest(lat, lon, runs, runGrid, d, window)
    }

    /// On a lift: close to the line and travelling along it, in either direction.
    public func isOnLift(_ p: LocationFix, distance: Double, course: Double) -> Bool {
        guard p.course >= 0, let h = nearest(p.lat, p.lon, lifts, liftGrid, distance, 100) else { return false }
        let a = abs(Geo.wrap(h.bearing - p.course))
        return min(a, 180 - a) <= course
    }

    private static func line(_ v: [Double], downhill: Bool) -> Line? {
        guard v.count >= 6, v.count % 3 == 0 else { return nil }
        var idx = Array(stride(from: 0, to: v.count, by: 3))
        if downhill && v[2] < v[v.count - 1] { idx.reverse() }
        let lon = idx.map { v[$0] }, lat = idx.map { v[$0 + 1] }, ele = idx.map { v[$0 + 2] }
        var st = [0.0]
        for i in 1..<idx.count {
            let d = Geo.offset(lat[i - 1], lon[i - 1], lat[i], lon[i])
            st.append(st[i - 1] + hypot(d.e, d.n))
        }
        return Line(lat: lat, lon: lon, ele: ele, station: st)
    }

    private static func key(_ i: Int, _ j: Int) -> Int { i * 1_000_003 + j }

    private static func grid(_ lines: [Line]) -> [Int: [Ref]] {
        var g: [Int: [Ref]] = [:]
        for (l, line) in lines.enumerated() {
            for s in 0..<(line.lat.count - 1) {
                let i0 = Int(min(line.lat[s], line.lat[s + 1]) / cell), i1 = Int(max(line.lat[s], line.lat[s + 1]) / cell)
                let j0 = Int(min(line.lon[s], line.lon[s + 1]) / cell), j1 = Int(max(line.lon[s], line.lon[s + 1]) / cell)
                for i in i0...i1 {
                    for j in j0...j1 { g[key(i, j), default: []].append(Ref(line: l, segment: s)) }
                }
            }
        }
        return g
    }

    private func nearest(_ lat: Double, _ lon: Double, _ lines: [Line], _ grid: [Int: [Ref]],
                         _ maxD: Double, _ window: Double) -> Hit? {
        let ci = Int(lat / Self.cell), cj = Int(lon / Self.cell)
        var bestD = maxD, best: (ref: Ref, station: Double, bearing: Double)?
        for i in (ci - 1)...(ci + 1) {
            for j in (cj - 1)...(cj + 1) {
                for r in grid[Self.key(i, j)] ?? [] {
                    let l = lines[r.line]
                    let a = Geo.offset(lat, lon, l.lat[r.segment], l.lon[r.segment])
                    let b = Geo.offset(lat, lon, l.lat[r.segment + 1], l.lon[r.segment + 1])
                    let dx = b.e - a.e, dy = b.n - a.n
                    let len2 = dx * dx + dy * dy
                    let u = len2 > 0 ? clamp(-(a.e * dx + a.n * dy) / len2) : 0
                    let d = hypot(a.e + u * dx, a.n + u * dy)
                    if d <= bestD {
                        bestD = d
                        best = (r, l.station[r.segment] + u * len2.squareRoot(), atan2(dx, dy) * deg)
                    }
                }
            }
        }
        guard let b = best else { return nil }
        return Hit(line: b.ref.line, distance: bestD, station: b.station,
                   bearing: b.bearing < 0 ? b.bearing + 360 : b.bearing,
                   mapSlope: slope(lines[b.ref.line], b.station, window))
    }

    private func elevation(_ l: Line, _ s: Double) -> Double {
        let i = max(l.station.firstIndex { $0 >= s } ?? l.station.count - 1, 1)
        let d = l.station[i] - l.station[i - 1]
        let u = d > 0 ? clamp((s - l.station[i - 1]) / d) : 0
        return l.ele[i - 1] + u * (l.ele[i] - l.ele[i - 1])
    }

    private func slope(_ l: Line, _ s: Double, _ window: Double) -> Double {
        let a = max(0, s - window / 2), b = min(l.station[l.station.count - 1], s + window / 2)
        return b - a > 10 ? atan((elevation(l, a) - elevation(l, b)) / (b - a)) * deg : 0
    }
}

/// Slope from piste direction, course and barometer. It describes the piste and not the edges: the direction of the map line is not the fall
/// line under the ski, and the course comes about a second late, which in short turns is on the wrong side. In tools/bench/turns subtracting
/// `beta` from the roll of the boots made the edge angles worse even with a perfect map, so edge angles are measured against gravity.
public struct SlopeEstimator: Sendable {
    public struct Result: Equatable, Sendable {
        public var beta = 0.0          // cross slope, deg, positive = terrain drops to the right
        public var pitch = 0.0         // slope along the course, deg, positive = downhill
    }
    private struct Row: Sendable { var t: Double; var line: Int; var station: Double; var alt: Double }
    private let cfg: FusionConfig
    private let index: PisteIndex?
    private var history: [Row] = []
    private static let memory = 60.0        // s

    public init(index: PisteIndex?, config: FusionConfig = FusionConfig()) { self.index = index; cfg = config }

    public static func crossSlope(alpha: Double, psi: Double) -> Double { atan(tan(alpha * rad) * sin(psi * rad)) * deg }

    public mutating func update(_ p: LocationFix, altitude: Double?) -> Result {
        guard p.speed >= cfg.slopeMinSpeed, p.course >= 0,
              let h = index?.nearestRun(lat: p.lat, lon: p.lon, within: cfg.pisteMaxDistance, window: cfg.slopeWindow)
        else { return Result() }
        var alpha = h.mapSlope          // until 100 m of barometer track exist on this piste
        if let alt = altitude {
            // only this descent: the barometer drifts, and whoever comes back to a place must not be compared with an earlier time
            if history.last?.line != h.line { history = [] }
            history.removeAll { p.t - $0.t > Self.memory || $0.t >= p.t || $0.station >= h.station }
            history.append(Row(t: p.t, line: h.line, station: h.station, alt: alt))
            if let i = history.lastIndex(where: { h.station - $0.station >= cfg.slopeWindow }) {
                alpha = atan((history[i].alt - alt) / (h.station - history[i].station)) * deg
                history.removeFirst(i)
            }
        }
        // fall line to the right of the course -> terrain drops to the right
        let psi = Geo.wrap(h.bearing - p.course)
        return Result(beta: Self.crossSlope(alpha: alpha, psi: psi),
                      pitch: atan(tan(alpha * rad) * cos(psi * rad)) * deg)
    }
}
