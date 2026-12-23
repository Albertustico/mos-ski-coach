import Foundation

public struct Vec3: Equatable, Codable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double = 0, _ y: Double = 0, _ z: Double = 0) { self.x = x; self.y = y; self.z = z }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Vec3) -> Vec3 { Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x) }
    public var norm: Double { dot(self).squareRoot() }
    public var unit: Vec3 { let n = norm; return n > 0 ? self * (1 / n) : self }
    public func angle(to b: Vec3) -> Double { acos(clamp(unit.dot(b.unit), -1, 1)) * 180 / .pi }
}

/// Row-major 3 x 3 matrix.
public struct Mat3: Equatable, Codable, Sendable {
    public var r0, r1, r2: Vec3
    public init(_ r0: Vec3, _ r1: Vec3, _ r2: Vec3) { self.r0 = r0; self.r1 = r1; self.r2 = r2 }
    public static let identity = Mat3(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1))
    public var transposed: Mat3 {
        Mat3(Vec3(r0.x, r1.x, r2.x), Vec3(r0.y, r1.y, r2.y), Vec3(r0.z, r1.z, r2.z))
    }
    public static func * (m: Mat3, v: Vec3) -> Vec3 { Vec3(m.r0.dot(v), m.r1.dot(v), m.r2.dot(v)) }
    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        let t = b.transposed
        return Mat3(t * a.r0, t * a.r1, t * a.r2)
    }
    public var array: [Double] { [r0.x, r0.y, r0.z, r1.x, r1.y, r1.z, r2.x, r2.y, r2.z] }
    public init?(array a: [Double]) {
        guard a.count == 9 else { return nil }
        self.init(Vec3(a[0], a[1], a[2]), Vec3(a[3], a[4], a[5]), Vec3(a[6], a[7], a[8]))
    }
}

public struct Quat: Equatable, Codable, Sendable {
    public var w, x, y, z: Double
    public init(_ w: Double = 1, _ x: Double = 0, _ y: Double = 0, _ z: Double = 0) {
        self.w = w; self.x = x; self.y = y; self.z = z
    }
    /// Rotation matrix sensor -> world.
    public var matrix: Mat3 {
        let n = (w * w + x * x + y * y + z * z).squareRoot()
        guard n > 0 else { return .identity }
        let (w, x, y, z) = (self.w / n, self.x / n, self.y / n, self.z / n)
        return Mat3(
            Vec3(1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)),
            Vec3(2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)),
            Vec3(2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)))
    }
    /// A sensor that lost its orientation sends zeros or full scale. `matrix` would turn that into a plausible attitude.
    public var isUnit: Bool { abs((w * w + x * x + y * y + z * z).squareRoot() - 1) < 0.02 }
    /// Inverse of `matrix`, used by tests and simulation.
    public init(matrix m: Mat3) {
        let t = m.r0.x + m.r1.y + m.r2.z
        if t > 0 {
            let s = (t + 1).squareRoot() * 2
            self.init(s / 4, (m.r2.y - m.r1.z) / s, (m.r0.z - m.r2.x) / s, (m.r1.x - m.r0.y) / s)
        } else if m.r0.x > m.r1.y && m.r0.x > m.r2.z {
            let s = (1 + m.r0.x - m.r1.y - m.r2.z).squareRoot() * 2
            self.init((m.r2.y - m.r1.z) / s, s / 4, (m.r0.y + m.r1.x) / s, (m.r0.z + m.r2.x) / s)
        } else if m.r1.y > m.r2.z {
            let s = (1 + m.r1.y - m.r0.x - m.r2.z).squareRoot() * 2
            self.init((m.r0.z - m.r2.x) / s, (m.r0.y + m.r1.x) / s, s / 4, (m.r1.z + m.r2.y) / s)
        } else {
            let s = (1 + m.r2.z - m.r0.x - m.r1.y).squareRoot() * 2
            self.init((m.r1.x - m.r0.y) / s, (m.r0.z + m.r2.x) / s, (m.r1.z + m.r2.y) / s, s / 4)
        }
    }
}

public func clamp(_ x: Double, _ lo: Double = 0, _ hi: Double = 1) -> Double { min(max(x, lo), hi) }

public func median(_ v: [Double]) -> Double {
    guard !v.isEmpty else { return 0 }
    let s = v.sorted(), n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
}

public func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

public func standardDeviation(_ v: [Double]) -> Double {
    let m = mean(v)
    return v.isEmpty ? 0 : (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot()
}

let rad = Double.pi / 180
let deg = 180 / Double.pi
