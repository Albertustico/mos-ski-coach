import MosFusion
import MosMapCore
import SceneKit
import SwiftUI

/// The dark stage with the 3D scene. One finger to the side turns it, up and down still scrolls the page,
/// two fingers tilt and pinch zooms.
struct MotionStage: UIViewRepresentable {
    let replay: MotionReplay
    let player: MotionPlayer
    var mode = MotionMode.skier
    var angle = MotionAngle.front
    /// Changes with every tap on an angle button, so that the same angle can be chosen again after turning.
    var resets = 0
    var onPick: (Double) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let c = context.coordinator
        let view = MotionStage.view(c.stage)
        let turn = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.turn))
        turn.maximumNumberOfTouches = 1
        turn.delegate = c
        let tilt = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.turn))
        tilt.minimumNumberOfTouches = 2
        tilt.delegate = c
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch))
        pinch.delegate = c
        for g in [turn, tilt, pinch, UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap))] { view.addGestureRecognizer(g) }
        c.sideways = turn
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

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let stage = MotionScene()
        var replay: MotionReplay?
        weak var player: MotionPlayer?
        weak var sideways: UIPanGestureRecognizer?
        var onPick: (Double) -> Void = { _ in }
        var angle = MotionAngle.front
        var resets = 0
        var still = false

        func show(_ t: Double) {
            guard let replay else { return }
            stage.apply(replay.pose(at: t), trail: replay.trail(until: t, seconds: MotionScene.trailSeconds), still: still)
        }

        @objc func turn(_ g: UIPanGestureRecognizer) {
            let d = g.translation(in: g.view)
            stage.orbit(Double(d.x), g === sideways ? 0 : Double(d.y))
            g.setTranslation(.zero, in: g.view)
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            stage.scale(by: Double(g.scale))
            g.scale = 1
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView else { return }
            let p = g.location(in: view)
            let a = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0)), b = view.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
            guard a.y > 0, b.y < 0 else { return }          // above the horizon
            let f = a.y / (a.y - b.y)
            if let t = stage.time(nearX: Double(a.x + (b.x - a.x) * f), z: Double(a.z + (b.z - a.z) * f)) { onPick(t) }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === sideways, let v = sideways?.velocity(in: g.view) else { return true }
            return abs(v.x) > abs(v.y)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // tilt and zoom together, but never together with the page
            g.view === other.view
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

    var body: some View {
        let pose = MotionPose(live: live, phone: phone)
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
        if phone { return "The iPhone alone does not know your edge angles" }
        if pose.left.tilt == nil || pose.right.tilt == nil { return "No current sensor data" }
        return pose.doubtful ? "Calibrate again, the angles may be wrong" : nil
    }
}
