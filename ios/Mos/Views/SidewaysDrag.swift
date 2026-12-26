import SwiftUI
import UIKit

extension View {
    /// Gives the horizontal position of a finger that moves sideways. A finger that moves up or down still scrolls the page: from iOS 18
    /// on a SwiftUI drag on a chart keeps the page from scrolling, even if it does nothing with it.
    @ViewBuilder func sidewaysDrag(_ enabled: Bool = true, _ action: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            gesture(SidewaysPan(enabled: enabled, action: action))
        } else {
            simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
                if enabled, abs(drag.translation.width) > abs(drag.translation.height) { action(drag.location.x) }
            })
        }
    }
}

@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let action: (CGFloat) -> Void

    /// Decides at the first movement: sideways belongs to the chart, everything else to the page.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let v = (gesture as? UIPanGestureRecognizer)?.velocity(in: gesture.view) else { return false }
            return abs(v.x) > abs(v.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { pan.isEnabled = enabled }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.state == .began || pan.state == .changed { action(context.converter.localLocation.x) }
    }
}
