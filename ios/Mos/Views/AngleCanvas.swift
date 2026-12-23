#if os(iOS)
import SwiftUI

struct AngleCanvas: View {
    let left, right: AnglePlot.Snapshot
    let rangeT: ClosedRange<Double>
    let summary: String
    /// Selected time and what was measured there.
    var cursor: Double? = nil
    var reading: String? = nil
    var onPick: (Double) -> Void = { _ in }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:16) {
                Caps("Edge angle",size:12,color:MosColor.text)
                Spacer()
                Label("Left",systemImage:"line.diagonal").foregroundStyle(MosColor.deepTeal)
                Label("Right",systemImage:"ellipsis").foregroundStyle(MosColor.navy)
            }.font(MosFont.of(12))
            Canvas(opaque:true, colorMode:.nonLinear, rendersAsynchronously:true) { context,size in
                context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(MosColor.tile))
                let span=rangeT.upperBound-rangeT.lowerBound
                guard span.isFinite, span>0, size.width>0, size.height>0 else { return }
                func draw(_ snapshot:AnglePlot.Snapshot, _ style:StrokeStyle, _ color:Color) {
                    for segment in snapshot.paths {
                        guard let point = segment.first else { continue }
                        func project(_ s:AnglePlot.Sample)->CGPoint {
                            let x=(s.t-rangeT.lowerBound)/span
                            let y=1-max(0,min(90,s.degrees))/90.0
                            return CGPoint(x:x*size.width,y:y*size.height)
                        }
                        if segment.count == 1 {
                            let p=project(point)
                            context.fill(Path(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4)),with:.color(color))
                            continue
                        }
                        var path=Path()
                        path.move(to:project(point))
                        for s in segment.dropFirst() { path.addLine(to:project(s)) }
                        context.stroke(path,with:.color(color),style:style)
                    }
                }
                draw(left,StrokeStyle(lineWidth:2),MosColor.deepTeal)
                draw(right,StrokeStyle(lineWidth:2,dash:[5,4]),MosColor.navy)
            }
            .frame(height:136)
            .overlay {
                if let cursor, rangeT.contains(cursor), rangeT.upperBound > rangeT.lowerBound {
                    GeometryReader { geo in
                        Rectangle().fill(MosColor.iceBlue).frame(width:2)
                            .offset(x:geo.size.width*CGFloat((cursor-rangeT.lowerBound)/(rangeT.upperBound-rangeT.lowerBound))-1)
                    }
                }
            }
            .overlay(alignment:.leading) {
                VStack(alignment:.leading) { Text("90°"); Spacer(); Text("45°"); Spacer(); Text("0°") }
                    .font(MosFont.of(9)).foregroundStyle(MosColor.secondary).padding(8).allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius:22))
            .scrub { onPick(rangeT.lowerBound+$0*(rangeT.upperBound-rangeT.lowerBound)) }
            .accessibilityElement().accessibilityLabel(summary).accessibilityValue(reading ?? "Nothing selected")
            .accessibilityAdjustableAction { direction in
                let step = (rangeT.upperBound-rangeT.lowerBound)/40
                onPick(min(rangeT.upperBound,max(rangeT.lowerBound,(cursor ?? rangeT.lowerBound)+(direction == .increment ? step : -step))))
            }
            Text(reading ?? "Tap or drag to read both angles.").font(MosFont.of(13,.medium)).monospacedDigit()
            Text(summary).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            if left.status != .ready || right.status != .ready {
                Text("At least one line has gaps.").font(.footnote)
            }
        }
        .foregroundStyle(MosColor.text)
        .padding(22)
        .instrumentCard()
    }

    @ViewBuilder func controlChrome<Content:View>(_ control:Content) -> some View {
        if #available(iOS 26.0,*), !reduceTransparency {
            control.padding(10).glassEffect(.regular,in:Capsule())
        } else {
            control.padding(10).background(MosColor.card,in:Capsule())
        }
    }
}
#endif
