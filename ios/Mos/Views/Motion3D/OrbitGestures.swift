import SwiftUI
import UIKit

/// Gestures of all 3D views. One finger to the side turns the view, up and down still scrolls the page behind it.
/// Two fingers turn and tilt, pinch zooms.
@MainActor final class OrbitGestures: NSObject, UIGestureRecognizerDelegate {
    /// Movement in points, sideways and down.
    var onTurn: (Double, Double) -> Void = { _, _ in }
    var onZoom: (Double) -> Void = { _ in }
    var onTap: (CGPoint) -> Void = { _ in }
    private weak var sideways: UIPanGestureRecognizer?

    func attach(to view: UIView) {
        let one = UIPanGestureRecognizer(target: self, action: #selector(turn))
        one.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(turn))
        two.minimumNumberOfTouches = 2
        for g in [one, two, UIPinchGestureRecognizer(target: self, action: #selector(pinch))] {
            g.delegate = self
            view.addGestureRecognizer(g)
        }
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        sideways = one
    }

    @objc private func turn(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: g.view)
        onTurn(Double(d.x), g === sideways ? 0 : Double(d.y))
        g.setTranslation(.zero, in: g.view)
    }

    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        onZoom(Double(g.scale))
        g.scale = 1
    }

    @objc private func tap(_ g: UITapGestureRecognizer) { onTap(g.location(in: g.view)) }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === sideways, let v = sideways?.velocity(in: g.view) else { return true }
        return abs(v.x) > abs(v.y)
    }

    /// Tilt and zoom work together, but never together with the page.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { g.view === other.view }
}

/// Clear layer with these gestures for views that are drawn in SwiftUI.
struct OrbitPad: UIViewRepresentable {
    let onTurn: (Double, Double) -> Void
    let onZoom: (Double) -> Void
    let onTap: (CGPoint) -> Void

    func makeCoordinator() -> OrbitGestures { OrbitGestures() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        context.coordinator.attach(to: view)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onTurn = onTurn
        context.coordinator.onZoom = onZoom
        context.coordinator.onTap = onTap
    }
}
