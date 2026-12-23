import MosFusion
import MosMapCore
import SceneKit
import UIKit

enum MotionMode: String, CaseIterable { case skier = "Skier", boots = "Boots" }

/// Fixed angles for the start and for comparing pictures.
enum MotionAngle: String, CaseIterable {
    case front = "Front", side = "Side", top = "Top"
    func degrees(_ mode: MotionMode) -> (azimuth: Double, elevation: Double) {
        switch self {
        case .front: mode == .skier ? (18, 24) : (10, 12)
        case .side: (90, 8)
        case .top: (0, 86)
        }
    }
}

/// Boots, skis, still figure and drawn track. Moves only what `MotionPose` knows.
@MainActor final class MotionScene {
    static let trailSeconds = 3.5
    private static let night: UInt32 = 0x04071C
    private static let cell = 0.5

    let scene = SCNScene()
    let camera = SCNNode()
    private let rider = SCNNode(), figure = SCNNode(), floor = SCNNode()
    private let track = SCNNode()
    private var boots: [Boot] = []
    private(set) var dashes: [MotionDash] = []
    private(set) var mode = MotionMode.skier
    private var azimuth = 0.0, elevation = 0.0, zoom = 1.0

    init() {
        scene.background.contents = UIColor(rgb: Self.night)
        scene.fogColor = UIColor(rgb: Self.night)
        let lens = SCNCamera()
        lens.fieldOfView = 38
        lens.zNear = 0.05
        lens.zFar = 60
        camera.camera = lens
        scene.rootNode.addChildNode(camera)

        let ambient = SCNNode(), sun = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = UIColor(rgb: 0x8FA3C4)
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 900
        sun.position = SCNVector3(2, 4, 3)
        sun.look(at: SCNVector3Zero)
        for node in [ambient, sun, floor, track, rider] { scene.rootNode.addChildNode(node) }

        floor.geometry = Self.grid()
        // nobody measures the body: grey, see-through and always in the same pose
        let ghost = Self.material(0x9AA5B1)
        ghost.transparency = 0.35
        ghost.writesToDepthBuffer = false
        for mesh in [MotionModel.figure, MotionModel.poles] {
            let part = SCNNode(geometry: SCNGeometry(mesh, ghost))
            part.renderingOrder = 10
            figure.addChildNode(part)
        }
        rider.addChildNode(figure)
        boots = [Boot(left: true), Boot(left: false)]
        for boot in boots { rider.addChildNode(boot.place) }
        set(.skier)
        look(.front)
    }

    func set(_ mode: MotionMode) {
        self.mode = mode
        figure.isHidden = mode == .boots
        track.isHidden = mode == .boots
        for boot in boots { boot.set(mode) }
        aim()
    }

    // MARK: Camera. It circles at a fixed distance, so turning never changes the scale.

    func look(_ angle: MotionAngle) {
        (azimuth, elevation) = angle.degrees(mode)
        zoom = 1
        aim()
    }

    func orbit(_ dx: Double, _ dy: Double) {
        azimuth = (azimuth - dx * 0.4).truncatingRemainder(dividingBy: 360)
        elevation = clamp(elevation + dy * 0.3, 2, 88)
        aim()
    }

    func scale(by factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        zoom = clamp(zoom * factor, 0.6, 2.5)
        aim()
    }

    private func aim() {
        let target = mode == .skier ? Vec3(0, 0.75, -0.4) : Vec3(0, 0.2, 0)
        let distance = (mode == .skier ? 5.6 : 2.4) / zoom
        let a = azimuth * .pi / 180, e = elevation * .pi / 180
        let eye = target + Vec3(cos(e) * sin(a), sin(e), cos(e) * cos(a)) * distance
        camera.position = SCNVector3(eye)
        camera.eulerAngles = SCNVector3(Float(-e), Float(a), 0)
        scene.fogStartDistance = CGFloat(distance + 1)
        scene.fogEndDistance = CGFloat(distance + 15)
    }

    // MARK: Values

    func apply(_ pose: MotionPose, trail: [MotionTrailPoint] = [], still: Bool = false) {
        boots[0].apply(pose.left, doubtful: pose.doubtful)
        boots[1].apply(pose.right, doubtful: pose.doubtful)
        guard mode == .skier else { return }
        // Without a known track the figure looks straight down and the floor rests.
        let head = trail.last
        rider.eulerAngles.y = Float(-(head?.heading ?? 0) * .pi / 180)
        if let head, !still {
            floor.position = SCNVector3(Float(head.x.truncatingRemainder(dividingBy: Self.cell)), 0,
                                        Float(-head.z.truncatingRemainder(dividingBy: Self.cell)))
        }
        dashes = MotionDash.make(trail, seconds: Self.trailSeconds, width: 0.09)
        track.geometry = Self.ribbon(dashes)
    }

    /// Time of the drawn track next to a point on the snow.
    func time(nearX x: Double, z: Double) -> Double? {
        guard mode == .skier else { return nil }
        let near = dashes.map { dash -> (t: Double, d: Double) in
            let c = dash.corners.reduce(Vec3(), +) * 0.25
            return (dash.t, hypot(c.x - x, c.z - z))
        }.min { $0.d < $1.d }
        return near.flatMap { $0.d <= 0.8 ? $0.t : nil }
    }

    // MARK: Geometry

    private static func material(_ rgb: UInt32) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = UIColor(rgb: rgb)
        m.specular.contents = UIColor(white: 0.25, alpha: 1)
        return m
    }

    private static func glowing(_ rgb: UInt32) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(rgb: rgb)
        return m
    }

    private static func grid() -> SCNGeometry {
        var points: [SCNVector3] = []
        for i in -24...24 {
            let k = Float(i) * Float(cell)
            points += [SCNVector3(k, 0, -18), SCNVector3(k, 0, 8), SCNVector3(-12, 0, k - 5), SCNVector3(12, 0, k - 5)]
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points)],
                            elements: [SCNGeometryElement(indices: points.indices.map { UInt32($0) }, primitiveType: .line)])
        g.materials = [glowing(0x24335A)]
        return g
    }

    /// Core and glow of all dashes in one geometry. The fading is mixed into the colour, so no blending is needed.
    private static func ribbon(_ dashes: [MotionDash]) -> SCNGeometry? {
        guard !dashes.isEmpty else { return nil }
        var points: [SCNVector3] = [], colours: [Float] = [], indices: [UInt32] = []
        for (grow, part, height) in [(3.2, 0.22, 0.002), (1.0, 1.0, 0.006)] {
            for dash in dashes {
                let base = UInt32(points.count), c = dash.corners
                for (a, b) in [(c[0], c[1]), (c[2], c[3])] {
                    let middle = (a + b) * 0.5, half = (a - b) * 0.5 * grow
                    for p in [middle + half, middle - half] { points.append(SCNVector3(p.x, height, p.z)) }
                }
                let colour = linear(TrackScale.colour(dash.edge, daylight: false)), dark = linear(night), f = Float(dash.strength * part)
                for _ in 0..<4 { for k in 0..<3 { colours.append(dark[k] + (colour[k] - dark[k]) * f) }; colours.append(1) }
                indices += [base, base + 1, base + 2, base + 1, base + 3, base + 2]
            }
        }
        let data = colours.withUnsafeBufferPointer { Data(buffer: $0) }
        let source = SCNGeometrySource(data: data, semantic: .color, vectorCount: points.count, usesFloatComponents: true,
                                       componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points), source],
                            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let m = glowing(0xFFFFFF)
        m.isDoubleSided = true
        g.materials = [m]
        return g
    }

    /// Colours of vertices are taken as linear light, unlike those of a material.
    private static func linear(_ rgb: UInt32) -> [Float] {
        [16, 8, 0].map { shift in
            let c = Float(rgb >> UInt32(shift) & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
    }

    // MARK: Boot

    /// One boot with ski, a scale for the angle and its letter.
    @MainActor private final class Boot {
        let place = SCNNode()
        private let edge = SCNNode(), body = SCNNode(), ski = SCNNode(), scale = SCNNode(), letter = SCNNode()
        private let side: Double
        private var ticks: [(angle: Double, node: SCNNode)] = []
        private static let lit = MotionScene.glowing(0x74C4E1), dim = MotionScene.glowing(0x24335A)

        init(left: Bool) {
            side = left ? 1 : -1        // the skier comes toward the camera
            for (mesh, rgb) in [(MotionModel.bootShell, UInt32(0xEDF2F7)), (MotionModel.bootTrim, 0x3B495E)] {
                body.addChildNode(SCNNode(geometry: SCNGeometry(mesh, MotionScene.material(rgb))))
            }
            body.addChildNode(SCNNode(geometry: SCNGeometry(MotionModel.sensor(outward: side), MotionScene.glowing(0x3BE6CD))))
            ski.geometry = SCNGeometry(MotionModel.ski, MotionScene.material(0x74C4E1))
            body.addChildNode(ski)
            edge.addChildNode(body)
            place.addChildNode(edge)

            for angle in stride(from: -70.0, through: 70, by: 5) {
                let node = SCNNode(geometry: SCNBox(width: 0.004, height: angle.truncatingRemainder(dividingBy: 10) == 0 ? 0.026 : 0.014, length: 0.002, chamferRadius: 0))
                node.geometry?.materials = [Self.dim]
                let a = angle * .pi / 180
                node.position = SCNVector3(-sin(a) * 0.46, cos(a) * 0.46, 0)
                node.eulerAngles.z = Float(a)
                scale.addChildNode(node)
                ticks.append((angle, node))
            }
            place.addChildNode(scale)

            let text = SCNText(string: left ? "L" : "R", extrusionDepth: 0)
            text.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
            text.flatness = 0.2
            text.materials = [MotionScene.glowing(0xB8C7DA)]
            letter.geometry = text
            let (low, high) = text.boundingBox
            letter.pivot = SCNMatrix4MakeTranslation((low.x + high.x) / 2, (low.y + high.y) / 2, 0)
            letter.scale = SCNVector3(0.009, 0.009, 0.009)
            letter.constraints = [SCNBillboardConstraint()]
            place.addChildNode(letter)
        }

        func set(_ mode: MotionMode) {
            // drawn distance, no sensor knows it
            place.position.x = Float(side * (mode == .skier ? MotionModel.halfStance : 0.27))
            ski.isHidden = mode == .boots
            scale.isHidden = mode == .skier
            letter.position = mode == .skier ? SCNVector3(0, 0.05, 1.05) : SCNVector3(0, 0.02, 0.34)
        }

        func apply(_ pose: MotionBoot, doubtful: Bool) {
            let tilt = pose.tilt ?? 0
            // the ski tips over the edge that is in the snow
            let hinge = tilt == 0 ? 0 : (tilt > 0 ? -1.0 : 1.0) * MotionModel.halfWaist
            edge.position.x = Float(hinge)
            body.position.x = Float(-hinge)
            edge.eulerAngles.z = Float(tilt * .pi / 180)
            // In the Boots view the boot also leans fore/aft and turns, if the run stored it. On skis it would leave the snow.
            let free = ski.isHidden && pose.tilt != nil
            let lean = free ? (pose.pitch ?? 0) * .pi / 180 : 0
            body.eulerAngles.x = Float(lean)
            body.position.y = Float(abs(sin(lean)) * 0.17)
            place.eulerAngles.y = free ? Float(-(pose.turned ?? 0) * .pi / 180) : 0
            // a value that is unknown or not trusted looks different from a measured one
            edge.opacity = pose.tilt == nil ? 0.3 : doubtful ? 0.5 : 1
            guard !scale.isHidden else { return }
            for tick in ticks {
                let on = pose.tilt.map { $0 >= 0 ? (0...$0 + 0.01).contains(tick.angle) : ($0 - 0.01...0).contains(tick.angle) } ?? false
                let m = on ? Self.lit : Self.dim
                if tick.node.geometry?.firstMaterial !== m { tick.node.geometry?.materials = [m] }
            }
            scale.opacity = doubtful ? 0.5 : 1
        }
    }
}

private extension SCNGeometry {
    convenience init(_ mesh: MotionMesh, _ material: SCNMaterial) {
        self.init(sources: [SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0) }),
                            SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0) })],
                  elements: [SCNGeometryElement(indices: mesh.triangles, primitiveType: .triangles)])
        materials = [material]
    }
}

private extension SCNVector3 {
    init(_ v: Vec3) { self.init(Float(v.x), Float(v.y), Float(v.z)) }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
