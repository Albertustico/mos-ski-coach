import MosCoachCore
import SwiftUI

/// Moving drawing of one teaching card. It never shows the rider's own data.
struct TeachingDrawing: View {
    let card: TeachingCard
    var height: CGFloat = 235
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduce)) { clock in
            Canvas { context, size in draw(&context, size, TurnStory.phase(clock.date, reduce)) }
        }
        .frame(height: height).background(MosColor.tile)
        .overlay(alignment: .topLeading) { Caps("Teaching animation", size: 9).padding(18).allowsHitTesting(false) }
        .accessibilityElement().accessibilityLabel("Teaching animation: \(card.rawValue)")
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height), left = 20.0, span = w - 40, middle = h / 2 + 8, reach = h * 0.3
        func point(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: left + u * span, y: middle - v * reach) }
        func line(_ color: Color, dash: [CGFloat] = [], _ value: (Double) -> Double) {
            var path = Path()
            for i in 0...120 {
                let u = Double(i) / 120, p = point(u, value(u))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: dash))
        }
        func dot(_ p: CGPoint, _ radius: Double, _ color: Color) {
            context.fill(Path(ellipseIn: CGRect(x: Double(p.x) - radius, y: Double(p.y) - radius, width: 2 * radius, height: 2 * radius)), with: .color(color))
        }
        func label(_ text: String, _ x: Double, _ y: Double) {
            context.draw(Text(text).font(MosFont.of(11)).foregroundColor(MosColor.secondary), at: CGPoint(x: x, y: y))
        }
        func flatLine() {
            var path = Path(); path.move(to: point(0, 0)); path.addLine(to: point(1, 0))
            context.stroke(path, with: .color(MosColor.secondary.opacity(0.4)), lineWidth: 1)
        }
        switch card {
        case .progressiveEdging:
            flatLine()
            // grey: the edge comes in one jerk
            line(MosColor.secondary.opacity(0.5), dash: [6, 6]) { max(-1, min(1, TeachingCard.tilt($0) * 4)) }
            line(MosColor.navy) { TeachingCard.tilt($0) }
            dot(point(t, TeachingCard.tilt(t)), 7, MosColor.teal)
            label("Boot tilt: gradual, not in one jerk", w / 2, h - 16)
        case .edgeChange:
            flatLine()
            line(MosColor.navy) { TeachingCard.tilt($0) }
            line(MosColor.teal, dash: [8, 6]) { TeachingCard.tilt($0) * 0.85 }
            var change = Path(); change.move(to: point(0.5, 1.15)); change.addLine(to: point(0.5, -1.15))
            context.stroke(change, with: .color(MosColor.navy.opacity(0.35)), style: StrokeStyle(lineWidth: 2, dash: [3, 4]))
            dot(point(t, TeachingCard.tilt(t)), 7, MosColor.navy)
            dot(point(t, TeachingCard.tilt(t) * 0.85), 5, MosColor.teal)
            label("Both boots pass flat at the same moment", w / 2, h - 16)
        case .shortRhythm:
            line(MosColor.navy) { sin($0 * 6 * .pi) }
            for i in 0..<6 {
                let u = (Double(i) + 0.5) / 6, on = Int(t * 6) == i
                dot(point(u, sin(u * 6 * .pi)), on ? 9 : 5, on ? MosColor.teal : MosColor.secondary)
            }
            label("One turn on every beat", w / 2, h - 16)
        case .bumps:
            func ground(_ u: Double) -> Double { 0.45 * abs(sin(u * 3 * .pi)) - 0.5 }
            line(MosColor.secondary.opacity(0.6), ground)
            let u = 0.04 + 0.92 * t, a = point(u - 0.035, ground(u - 0.035) + 0.09), b = point(u + 0.035, ground(u + 0.035) + 0.09)
            var ski = Path(); ski.move(to: a); ski.addLine(to: b)
            context.stroke(ski, with: .color(MosColor.navy), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            label("The ski follows the bump", w / 2, h - 16)
        case .cutUpSnow:
            // small piles without any order, so that nobody takes them for moguls
            func ground(_ u: Double) -> Double { 0.1 * sin(u * 9 * .pi) + 0.07 * sin(u * 23 * .pi + 1) - 0.35 }
            line(MosColor.secondary.opacity(0.6), ground)
            line(MosColor.navy.opacity(0.35), dash: [3, 6]) { 0.35 + 0.3 * sin($0 * 4 * .pi) }
            dot(point(t, 0.35 + 0.3 * sin(t * 4 * .pi)), 7, MosColor.teal)
            label("Uneven snow, steady beat", w / 2, h - 16)
        case .slush:
            line(MosColor.navy) { 0.75 * TeachingCard.tilt($0) + 0.13 }
            line(MosColor.teal) { 0.75 * TeachingCard.tilt($0) - 0.13 }
            dot(point(t, 0.75 * TeachingCard.tilt(t) + 0.13), 6, MosColor.navy)
            dot(point(t, 0.75 * TeachingCard.tilt(t) - 0.13), 6, MosColor.teal)
            label("Both skis go the same way", w / 2, h - 16)
        case .smallerWedge:
            // seen from above, tips up; the tails come closer and open again
            let open = 0.16 - 0.1 * sin(t * .pi)
            for side in [-1.0, 1.0] {
                var ski = Path()
                ski.move(to: CGPoint(x: w / 2 + side * w * 0.03, y: h * 0.14))
                ski.addLine(to: CGPoint(x: w / 2 + side * w * (0.03 + open), y: h * 0.78))
                context.stroke(ski, with: .color(MosColor.navy), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
            label("The tails come closer, step by step", w / 2, h - 16)
        case .roundFinish:
            func arc(_ u: Double) -> CGPoint {
                CGPoint(x: w * 0.3 + sin(u * .pi) * w * 0.4, y: h * 0.14 + (1 - cos(u * .pi)) * h * 0.32)
            }
            var path = Path(); path.move(to: arc(0))
            for i in 1...60 { path.addLine(to: arc(Double(i) / 60)) }
            context.stroke(path, with: .color(MosColor.navy), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            dot(arc(t), 7, MosColor.teal)
            label("Round to the end, then change", w / 2, h - 16)
        case .softSnow:
            line(MosColor.secondary.opacity(0.5), dash: [2, 5]) { _ in 0 }
            line(MosColor.navy) { 0.5 * sin($0 * 4 * .pi) }
            dot(point(t, 0.5 * sin(t * 4 * .pi)), 7, MosColor.teal)
            label("Down into the snow and up again", w / 2, h - 16)
        }
    }
}

/// One card with its steps and what Alto can compare with it.
struct TeachingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let card: TeachingCard
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TeachingDrawing(card: card, height: 320)
                Text(card.rawValue).font(MosFont.of(18, .medium)).padding(.horizontal, 22)
                ForEach(card.steps, id: \.self) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 11) { Circle().frame(width: 5, height: 5); Text(step).font(MosFont.of(15)) }
                        .padding(.horizontal, 26)
                }
                if let check = card.selfCheck {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notice for yourself").font(MosFont.of(15, .medium))
                        Text(check).font(MosFont.of(15))
                        Text("Alto does not measure this.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    }.padding(.horizontal, 22)
                }
                Text(card.measured + " The drawing is an example, not your skiing.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 22)
                Button("Done") { dismiss() }.buttonStyle(BigButtonStyle(filled: true)).padding(.horizontal, 16)
            }.padding(.bottom, 30)
        }.background(MosColor.card).foregroundStyle(MosColor.text)
    }
}
