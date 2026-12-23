import MosFusion
import MosMapCore
import SwiftUI

/// Orthographic 3-D projection of the recorded path, independent of terrain tiles.
struct TrackRelief: View {
    let points: [TrackPoint]
    let shown: Int
    let speed: Bool
    /// Highlighted part of the track, in track time.
    var section: ClosedRange<Double>?
    @State private var azimuth = 0.55
    @State private var elevation = 0.55
    @GestureState private var drag = CGSize.zero

    var body: some View {
        Canvas { context,size in
            guard let first = points.first, points.count > 1 else { return }
            let angle = azimuth + Double(drag.width)/110
            let tilt = clamp(elevation + Double(drag.height)/170,0.08,1.52)
            // Points without an altitude are left out. Without any altitude the track is drawn flat and says so.
            let base = points.lazy.compactMap(\.shownAltitude).first
            let cosLat = cos(first.lat * .pi / 180)
            func project(_ p: TrackPoint,_ ground: Bool = false) -> CGPoint {
                let x = (p.lon-first.lon)*111320*cosLat
                let y = (p.lat-first.lat)*111320
                let z = ground ? 0 : p.shownAltitude.flatMap { h in base.map { h-$0 } } ?? 0
                let u = cos(angle)*x-sin(angle)*y
                let v = (sin(angle)*x+cos(angle)*y)*sin(tilt) + z*cos(tilt)
                return CGPoint(x: u,y: -v)
            }
            let step = max(1,points.count/900)
            let indices = (Array(stride(from: 0,to: points.count-1,by: step)) + [points.count-1])
                .filter { base == nil || points[$0].shownAltitude != nil }
            guard indices.count > 1 else { return }
            let path = indices.map { project(points[$0]) }
            let xs = path.map(\.x), ys = path.map(\.y)
            let left = xs.min() ?? 0, top = ys.min() ?? 0
            let width = max(1,(xs.max() ?? 0)-left)
            let height = max(1,(ys.max() ?? 0)-top)
            let scale = min((size.width-52)/width,(size.height-52)/height)
            func screen(_ p: CGPoint) -> CGPoint {
                CGPoint(x: size.width/2+(p.x-left-width/2)*scale,
                        y: size.height/2+(p.y-top-height/2)*scale)
            }
            var trace = Path()
            trace.move(to: screen(path[0]))
            for i in indices.indices.dropFirst() {
                let a = indices[i-1], b = indices[i]
                let p = points[b]
                let end = screen(path[i])
                if p.t-points[a].t > 5 { trace.move(to: end); continue }
                trace.addLine(to: end)
                if i.isMultiple(of: max(1,indices.count/20)) {
                    var line = Path()
                    line.move(to: end)
                    line.addLine(to: screen(project(p,true)))
                    context.stroke(line,with: .color(MosColor.text.opacity(0.13)),lineWidth: 1)
                }
                guard b < shown else { continue }
                var section = Path()
                section.move(to: screen(path[i-1]))
                section.addLine(to: end)
                if let range = self.section, range.contains(points[a].t), range.contains(p.t) {
                    context.stroke(section,with: .color(Color(hex:0xFFB020)),style: StrokeStyle(lineWidth: 11,lineCap: .round))
                }
                // grey where the value was not measured
                let color = Color(hex:TrackScale.colour(speed ? p.shownSpeed.map { $0*3.6 } : p.strongestEdge(),daylight:true))
                context.stroke(section,with: .color(color),style: StrokeStyle(lineWidth: 4,lineCap: .round))
            }
            context.stroke(trace,with: .color(MosColor.text.opacity(0.25)),lineWidth: 2)
            let now = max(0,min(shown-1,points.count-1))
            let mark = screen(project(points[indices.last { $0 <= now } ?? indices[0]]))
            context.fill(Path(ellipseIn: CGRect(x: mark.x-8,y: mark.y-8,width: 16,height: 16)),with: .color(MosColor.card))
            context.fill(Path(ellipseIn: CGRect(x: mark.x-6,y: mark.y-6,width: 12,height: 12)),with: .color(MosColor.text))
        }
        .background(MosColor.card)
        .contentShape(Rectangle())
        .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
            .onEnded { v in
                azimuth += Double(v.translation.width)/110
                elevation = clamp(elevation+Double(v.translation.height)/170,0.08,1.52)
            })
        .overlay(alignment: .bottom) {
            Text(points.contains { $0.shownAltitude != nil } ? "3D track · Drag to rotate" : "No altitude recorded, flat track").font(MosFont.of(14,.medium)).padding(6).allowsHitTesting(false)
        }
    }
}
