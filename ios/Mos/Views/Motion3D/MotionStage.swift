import MosFusion
import MosMapCore
import SceneKit
import SwiftUI

/// The dark stage with the 3D scene, moved with `OrbitGestures`.
struct MotionStage: UIViewRepresentable {
    let replay: MotionReplay
    let player: MotionPlayer
    var mode = MotionMode.skier
    var angle = MotionAngle.front
    /// Changes with every tap on an angle button, so that the same angle can be chosen again after turning.
    var resets = 0
    /// Chosen turn. Inside it the boots also show how far they turned.
    var turning: Int?
    var onPick: (Double) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let c = context.coordinator
        let view = MotionStage.view(c.stage)
        c.attach(to: view)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.onPick = onPick
        c.still = reduceMotion
        if c.stage.mode != mode { c.stage.set(mode); c.stage.look(angle) }
        if c.angle != angle || c.resets != resets {
            c.angle = angle
            c.resets = resets
            SCNTransaction.begin()
            SCNTransaction.animationDuration = reduceMotion ? 0 : 0.35
            c.stage.look(angle)
            SCNTransaction.commit()
        }
        c.replay = replay
        c.turning = turning
        if c.player !== player {
            c.player?.onFrame(c, nil)
            c.player = player
            player.onFrame(c) { [weak c] in c?.show($0) }
        }
        c.show(player.exact)
    }

    static func dismantleUIView(_ view: SCNView, coordinator c: Coordinator) {
        c.player?.onFrame(c, nil)
        view.scene = nil
    }

    static func view(_ stage: MotionScene) -> SCNView {
        let view = SCNView()
        view.scene = stage.scene
        view.pointOfView = stage.camera
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 60
        view.rendersContinuously = false        // a still picture costs no battery
        view.isJitteringEnabled = false
        return view
    }

    @MainActor final class Coordinator {
        let stage = MotionScene()
        private let gestures = OrbitGestures()
        var replay: MotionReplay?
        var turning: Int?
        weak var player: MotionPlayer?
        var onPick: (Double) -> Void = { _ in }
        var angle = MotionAngle.front
        var resets = 0
        var still = false

        func show(_ t: Double) {
            guard let replay else { return }
            stage.apply(replay.pose(at: t, turning: turning), trail: replay.trail(until: t, seconds: MotionScene.trailSeconds), still: still)
        }

        func attach(to view: SCNView) {
            gestures.onTurn = { [weak self] in self?.stage.orbit($0, $1) }
            gestures.onZoom = { [weak self] in self?.stage.scale(by: $0) }
            gestures.onTap = { [weak self, weak view] p in if let view { self?.tap(p, in: view) } }
            gestures.attach(to: view)
        }

        private func tap(_ p: CGPoint, in view: SCNView) {
            let a = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0)), b = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
            guard a.y > 0, b.y < 0 else { return }          // above the horizon
            let f = a.y / (a.y - b.y)
            if let t = stage.time(nearX: Double(a.x + (b.x - a.x) * f), z: Double(a.z + (b.z - a.z) * f)) { onPick(t) }
        }
    }
}

/// Current boots for the live screen. Without current boot data the figure stays neutral and says why.
struct MotionLive: UIViewRepresentable {
    let pose: MotionPose
    var mode = MotionMode.boots

    func makeCoordinator() -> MotionScene { MotionScene() }

    func makeUIView(context: Context) -> SCNView {
        let view = MotionStage.view(context.coordinator)
        view.preferredFramesPerSecond = 30
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let stage = context.coordinator
        if stage.mode != mode { stage.set(mode); stage.look(.front) }
        stage.apply(pose)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: MotionScene) { view.scene = nil }
}

struct MotionLiveCard: View {
    let live: LiveState
    let phone: Bool
    /// A reported sensor problem. Then no angle is shown.
    var problem: String?

    var body: some View {
        let pose = problem == nil ? MotionPose(live: live, phone: phone) : MotionPose()
        MotionLive(pose: pose).frame(height: 200)
            .overlay(alignment: .bottom) {
                if let text = note(pose) {
                    Text(text).font(MosFont.of(13, .medium)).foregroundStyle(.white).multilineTextAlignment(.center).padding(12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(note(pose) ?? "Boots. Left \(Show.degrees(pose.left.tilt)), right \(Show.degrees(pose.right.tilt))")
    }

    private func note(_ pose: MotionPose) -> String? {
        if let problem { return problem }
        if phone { return "The iPhone alone does not know your edge angles" }
        if pose.left.tilt == nil || pose.right.tilt == nil { return "No current sensor data" }
        return pose.doubtful ? "Calibrate again, the angles may be wrong" : nil
    }
}
