import Foundation
import MosFusion

/// Triangles for the 3D view. Built here and not in the app so that the shapes can be checked without a device.
/// Scene axes: y up, z toward the start camera and down the hill, x to the skier's left. Metres.
public struct MotionMesh: Sendable {
    public var positions: [Vec3] = []
    public var normals: [Vec3] = []
    public var triangles: [UInt32] = []
    public init() {}

    /// Closed loops of equal length, joined one after the other. The ends are closed with flat caps.
    mutating func loft(_ rings: [[Vec3]]) {
        guard let n = rings.first?.count, n > 2, rings.count > 1, rings.allSatisfy({ $0.count == n }) else { return }
        let base = positions.count, start = triangles.count, all = rings.flatMap { $0 }
        var sum = [Vec3](repeating: Vec3(), count: all.count), faces: [Int] = []
        for r in 0..<rings.count - 1 {
            for i in 0..<n {
                let a = r * n + i, b = r * n + (i + 1) % n, c = a + n, d = b + n
                faces += [a, b, c, b, d, c]
            }
        }
        for k in stride(from: 0, to: faces.count, by: 3) {
            let (a, b, c) = (faces[k], faces[k + 1], faces[k + 2])
            let normal = (all[b] - all[a]).cross(all[c] - all[a])
            for i in [a, b, c] { sum[i] = sum[i] + normal }
        }
        positions += all
        normals += sum.map(\.unit)
        triangles += faces.map { UInt32(base + $0) }
        cap(rings[0], reversed: true)
        cap(rings[rings.count - 1], reversed: false)
        // Depending on the direction of the loops everything points inward. Then the volume is negative.
        if Self.volume(positions, triangles[start...]) < 0 {
            for k in stride(from: start, to: triangles.count, by: 3) { triangles.swapAt(k + 1, k + 2) }
            for i in base..<normals.count { normals[i] = normals[i] * -1 }
        }
    }

    static func volume(_ p: [Vec3], _ t: ArraySlice<UInt32>) -> Double {
        // Written out, because Xcode gives up on type-checking this as a single expression in the release build.
        var sum = 0.0
        for k in stride(from: t.startIndex, to: t.endIndex, by: 3) {
            let a: Vec3 = p[Int(t[k])], b: Vec3 = p[Int(t[k + 1])], c: Vec3 = p[Int(t[k + 2])]
            sum += a.dot(b.cross(c)) / 6
        }
        return sum
    }

    private mutating func cap(_ ring: [Vec3], reversed: Bool) {
        let base = positions.count, center = ring.reduce(Vec3(), +) * (1 / Double(ring.count))
        var normal = Vec3()
        for i in ring.indices { normal = normal + (ring[i] - center).cross(ring[(i + 1) % ring.count] - center) }
        normal = normal.unit * (reversed ? -1 : 1)
        positions += [center] + ring
        normals += [Vec3](repeating: normal, count: ring.count + 1)
        for i in ring.indices {
            let a = UInt32(base + 1 + i), b = UInt32(base + 1 + (i + 1) % ring.count)
            triangles += reversed ? [UInt32(base), b, a] : [UInt32(base), a, b]
        }
    }

    /// Rounded limb along a line, `radii` has one value per point.
    mutating func tube(_ line: [Vec3], _ radii: [Double], sides: Int = 14) {
        guard line.count > 1, line.count == radii.count else { return }
        var centers: [Vec3] = [], sizes: [Double] = []
        // half spheres at both ends
        let first = (line[1] - line[0]).unit, last = (line[line.count - 1] - line[line.count - 2]).unit
        for k in 0..<4 {
            let a = Double(k) / 4 * .pi / 2
            centers.append(line[0] - first * (radii[0] * cos(a)))
            sizes.append(max(radii[0] * sin(a), 0.001))
        }
        centers += line; sizes += radii
        for k in (0..<4).reversed() {
            let a = Double(k) / 4 * .pi / 2
            centers.append(line[line.count - 1] + last * (radii[radii.count - 1] * cos(a)))
            sizes.append(max(radii[radii.count - 1] * sin(a), 0.001))
        }
        loft(centers.indices.map { i in
            let along = i < 4 ? first : i >= centers.count - 4 ? last : (centers[min(i + 1, centers.count - 1)] - centers[i - 1]).unit
            let side = along.cross(abs(along.z) < 0.9 ? Vec3(0, 0, 1) : Vec3(1, 0, 0)).unit, up = along.cross(side)
            return (0..<sides).map { s in
                let a = 2 * .pi * Double(s) / Double(sides)
                return centers[i] + side * (sizes[i] * cos(a)) + up * (sizes[i] * sin(a))
            }
        })
    }

    mutating func box(_ c: Vec3, _ size: Vec3) {
        let x = size.x / 2, y = size.y / 2, z = size.z / 2, bevel = min(x, y, z) * 0.35
        func ring(_ py: Double, _ inset: Double) -> [Vec3] {
            let a = x - inset, b = z - inset
            return [(-a, b - bevel), (-a + bevel, b), (a - bevel, b), (a, b - bevel), (a, -b + bevel), (a - bevel, -b), (-a + bevel, -b), (-a, -b + bevel)]
                .map { c + Vec3($0.0, py, $0.1) }
        }
        loft([ring(-y, bevel), ring(-y + bevel, 0), ring(y - bevel, 0), ring(y, bevel)])
    }

    /// Rounded rectangle around a center in the plane of `u` and `v`.
    static func ring(_ c: Vec3, _ u: Vec3, _ v: Vec3, _ power: Double = 2.6, sides: Int = 28) -> [Vec3] {
        (0..<sides).map { i in
            let a = 2 * .pi * Double(i) / Double(sides), x = cos(a), y = sin(a)
            return c + u * (copysign(pow(abs(x), 2 / power), x)) + v * (copysign(pow(abs(y), 2 / power), y))
        }
    }
}

/// Own shapes for boot, ski and figure. No model file and nothing taken from another app.
public enum MotionModel {
    /// Height of the boot sole above the snow with ski and binding.
    static let sole = 0.052
    /// Half the width of the ski under the boot. The ski tips over this edge.
    public static let halfWaist = 0.041
    /// Half the distance between the skis. Drawn, not measured.
    public static let halfStance = 0.17

    public static let bootShell: MotionMesh = {
        var m = MotionMesh()
        // lower shell from heel to toe: z, half width, height
        let shell: [(Double, Double, Double)] = [(-0.150, 0.026, 0.07), (-0.142, 0.040, 0.12), (-0.115, 0.046, 0.165), (-0.06, 0.049, 0.185),
                                                 (0.0, 0.051, 0.175), (0.045, 0.053, 0.135), (0.09, 0.054, 0.105), (0.13, 0.051, 0.085),
                                                 (0.158, 0.042, 0.068), (0.172, 0.026, 0.05)]
        m.loft(shell.map { z, w, h in MotionMesh.ring(Vec3(0, sole + 0.012 + h / 2, z), Vec3(w, 0, 0), Vec3(0, h / 2, 0), 3) })
        // cuff, leaning forward like a real boot
        let cuff: [(Double, Double, Double, Double)] = [(0.125, -0.030, 0.052, 0.082), (0.18, -0.022, 0.056, 0.084), (0.24, -0.008, 0.058, 0.080),
                                                        (0.30, 0.008, 0.060, 0.078), (0.335, 0.018, 0.058, 0.074)]
        m.loft(cuff.map { y, z, w, d in MotionMesh.ring(Vec3(0, sole + y, z), Vec3(0, 0, d), Vec3(w, 0, 0)) })
        return m
    }()

    public static let bootTrim: MotionMesh = {
        var m = MotionMesh()
        m.box(Vec3(0, sole + 0.008, 0.012), Vec3(0.074, 0.018, 0.325))      // sole
        // liner, strap and buckles
        m.loft([(0.33, 0.049, 0.064), (0.362, 0.047, 0.060)].map { y, w, d in MotionMesh.ring(Vec3(0, sole + y, 0.02), Vec3(0, 0, d), Vec3(w, 0, 0)) })
        m.loft([(0.285, 0.0615), (0.315, 0.0625)].map { y, w in MotionMesh.ring(Vec3(0, sole + y, (y - 0.27) * 0.27 + 0.0), Vec3(0, 0, 0.082), Vec3(w, 0, 0)) })
        for (y, z, w) in [(0.105, 0.105, 0.07), (0.145, 0.055, 0.075), (0.20, 0.064, 0.07), (0.25, 0.076, 0.07)] {
            m.box(Vec3(0, sole + y, z), Vec3(w, 0.014, 0.022))
        }
        return m
    }()

    /// The sensor sits outside on the cuff. `outward` is 1 for the skier's left boot and -1 for the right one.
    public static func sensor(outward: Double) -> MotionMesh {
        var m = MotionMesh()
        m.box(Vec3(outward * 0.066, sole + 0.245, -0.012), Vec3(0.020, 0.062, 0.034))
        return m
    }

    public static let ski: MotionMesh = {
        var m = MotionMesh()
        // z, half width, height of the base
        let shape: [(Double, Double, Double)] = [(-0.76, 0.030, 0.012), (-0.74, 0.050, 0.006), (-0.62, 0.054, 0), (-0.3, 0.046, 0), (0, halfWaist, 0),
                                                 (0.3, 0.046, 0), (0.62, 0.059, 0), (0.72, 0.060, 0.010), (0.80, 0.053, 0.035), (0.86, 0.036, 0.066), (0.885, 0.014, 0.082)]
        m.loft(shape.map { z, w, y in [Vec3(-w, y, z), Vec3(w, y, z), Vec3(w * 0.92, y + 0.014, z), Vec3(-w * 0.92, y + 0.014, z)] })
        m.box(Vec3(0, 0.030, 0.17), Vec3(0.064, 0.034, 0.075))              // binding
        m.box(Vec3(0, 0.030, -0.15), Vec3(0.064, 0.034, 0.085))
        return m
    }()

    /// Standing figure in one fixed pose. No sensor sees it, so nothing in it may move with a value.
    public static let figure: MotionMesh = {
        var m = MotionMesh()
        for s in [1.0, -1.0] {
            let hip = Vec3(s * 0.095, 0.93, -0.12), knee = Vec3(s * 0.15, 0.62, 0.13)
            m.tube([hip, (hip + knee) * 0.5, knee], [0.098, 0.088, 0.068])
            m.tube([knee, Vec3(s * 0.165, 0.50, 0.075)], [0.066, 0.060])
            let shoulder = Vec3(s * 0.195, 1.42, 0.06), elbow = Vec3(s * 0.31, 1.17, 0.10), hand = Vec3(s * 0.33, 1.05, 0.37)
            m.tube([shoulder, elbow], [0.062, 0.050])
            m.tube([elbow, hand], [0.050, 0.038])
            m.tube([hand, hand + Vec3(0, -0.01, 0.045)], [0.048, 0.042])
        }
        let torso: [(Double, Double, Double, Double)] = [(0.86, -0.12, 0.150, 0.105), (0.98, -0.09, 0.158, 0.115), (1.10, -0.05, 0.150, 0.110),
                                                         (1.28, 0.01, 0.182, 0.125), (1.42, 0.055, 0.190, 0.110), (1.50, 0.075, 0.10, 0.075), (1.54, 0.085, 0.055, 0.055)]
        m.loft(torso.map { y, z, w, d in MotionMesh.ring(Vec3(0, y, z), Vec3(0, 0, d), Vec3(w, 0, 0), 2.3) })
        m.tube([Vec3(0, 1.62, 0.115), Vec3(0, 1.70, 0.105)], [0.098, 0.118], sides: 20)
        return m
    }()

    public static let poles: MotionMesh = {
        var m = MotionMesh()
        for s in [1.0, -1.0] {
            let top = Vec3(s * 0.335, 1.12, 0.41), tip = Vec3(s * 0.46, 0.16, -0.32)
            m.tube([top, tip], [0.010, 0.007], sides: 8)
            m.tube([top, top + (tip - top).unit * 0.11], [0.017, 0.016], sides: 10)
        }
        return m
    }()
}

/// One short piece of the drawn track of one ski, flat on the snow. Dashes, because the shape is an estimate.
public struct MotionDash: Sendable {
    /// Four corners relative to the skier in scene axes, in the order left/right at the start, left/right at the end.
    public let corners: [Vec3]
    public let edge: Double?
    /// 1 at the skier, 0 at the far end, lower for a turn that is not reliable.
    public let strength: Double
    public let t: Double

    public static func make(_ trail: [MotionTrailPoint], seconds: Double, width: Double) -> [MotionDash] {
        guard let head = trail.last, seconds > 0 else { return [] }
        var out: [MotionDash] = []
        for (a, b) in zip(trail, trail.dropFirst()) {
            // a gap after every second row, fixed to the time so that the pattern does not run along the track
            if Int((a.t * 10).rounded()) % 3 == 2 { continue }
            for side in [1.0, -1.0] {       // scene x points to the skier's left
                func edge(_ p: MotionTrailPoint, _ offset: Double) -> Vec3 {
                    let h = p.heading * .pi / 180, across = side * MotionModel.halfStance + offset
                    return Vec3(-(p.x - head.x) + across * cos(h), 0.004, p.z - head.z + across * sin(h))
                }
                out.append(MotionDash(corners: [edge(a, width / 2), edge(a, -width / 2), edge(b, width / 2), edge(b, -width / 2)],
                                      edge: side > 0 ? a.left : a.right, strength: clamp(1 - (head.t - a.t) / seconds) * (a.doubtful ? 0.35 : 1), t: a.t))
            }
        }
        return out
    }
}
