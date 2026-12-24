import MosFusion
import MosMapCore
import SwiftUI

/// Course of the boot roll through one turn, left and right. No goal and no comparison, only the shape.
struct BootRollCard: View {
    let roll: TurnRoll?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Caps("Boot roll through turn (estimate)", size: 12, color: MosColor.text)
            if let roll {
                chart(roll)
                HStack(spacing: 16) {
                    key("Left, solid", MosColor.navy)
                    key("Right, dashed", MosColor.deepTeal)
                }
                Text("From the start to the end of the turn. This is the roll of the boots, not the edge angle of the ski on the snow, and it is no part of any score.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else {
                Text("--").font(MosFont.of(20, .medium))
                Text("Shown only for a reliable turn whose whole course was recorded.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func key(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 3)
            Text(text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }
    }

    private func chart(_ roll: TurnRoll) -> some View {
        let left: Double = roll.left.max() ?? 0
        let right: Double = roll.right.max() ?? 0
        let top: Double = max(10, (max(left, right) / 10).rounded(.up) * 10)
        return VStack(alignment: .leading, spacing: 5) {
            Text(Show.int(top) + "°").font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
            Canvas { context, size in
                func path(_ values: [Double]) -> Path {
                    var line = Path()
                    let step: CGFloat = size.width / CGFloat(max(1, values.count - 1))
                    for (i, v) in values.enumerated() {
                        let y: CGFloat = size.height * CGFloat(1 - v / top)
                        let point = CGPoint(x: CGFloat(i) * step, y: y)
                        if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    return line
                }
                var ground = Path()
                ground.move(to: CGPoint(x: 0, y: size.height))
                ground.addLine(to: CGPoint(x: size.width, y: size.height))
                context.stroke(ground, with: .color(MosColor.grey), lineWidth: 1)
                context.stroke(path(roll.left), with: .color(MosColor.navy), lineWidth: 2)
                context.stroke(path(roll.right), with: .color(MosColor.deepTeal), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
            .frame(height: 110)
            HStack {
                Text("Start")
                Spacer()
                Text("End")
            }.font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Boot roll through the turn, left up to \(Show.int(left)) degrees, right up to \(Show.int(right)) degrees")
    }
}
