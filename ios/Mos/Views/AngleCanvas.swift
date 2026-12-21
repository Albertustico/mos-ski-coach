#if os(iOS)
import SwiftUI

struct AngleCanvas: View {
    let left, right: AnglePlot.Snapshot
    let rangeT: ClosedRange<Double>
    let summary: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Kantenwinkel · links / rechts").font(.headline)
            Canvas(opaque:true, colorMode:.nonLinear, rendersAsynchronously:true) { context,size in
                context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.black))
                let span=rangeT.upperBound-rangeT.lowerBound
                guard span.isFinite, span>0, size.width>0, size.height>0 else { return }
                func draw(_ snapshot:AnglePlot.Snapshot, _ style:StrokeStyle, _ color:Color) {
                    for segment in snapshot.paths {
                        guard let point = segment.first else { continue }
                        func project(_ s:AnglePlot.Sample)->CGPoint {
                            let x=(s.t-rangeT.lowerBound)/span
                            let y=(90.0-max(-90,min(90,s.degrees)))/180.0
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
                draw(left,StrokeStyle(lineWidth:2),Color(red:0.54,green:0.85,blue:1))
                draw(right,StrokeStyle(lineWidth:2,dash:[5,4]),.white)
            }
            .frame(height:136)
            .clipShape(RoundedRectangle(cornerRadius:12))
            .accessibilityHidden(true)
            Text(summary).font(.footnote).foregroundStyle(.white)
            if left.status != .ready || right.status != .ready {
                Text("Mindestens eine Spur ist nicht vollständig darstellbar.").font(.footnote)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.black, in:RoundedRectangle(cornerRadius:18))
    }

    @ViewBuilder func controlChrome<Content:View>(_ control:Content) -> some View {
        if #available(iOS 26.0,*), !reduceTransparency {
            control.padding(10).glassEffect(.regular,in:Capsule())
        } else {
            control.padding(10).background(Color(white:0.15),in:Capsule())
        }
    }
}
#endif
