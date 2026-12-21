import SwiftUI
import MosCoachCore
import MosFusion

struct SegmentInspector: View {
    let allRows:[TurnMetrics]
    @State private var selected:Int?
    init(rows:[TurnMetrics],track:[TrackPoint]) {
        self.allRows = rows.sorted { $0.start < $1.start }
        self.track = track.sorted { $0.t < $1.t }
        self.segments = SkillSegment.split(self.allRows)
    }
    private let segments:[SkillSegment]
    private var rows:[TurnMetrics] {
        guard let selected else { return allRows }
        return Array(allRows[segments[selected].turnRange])
    }
    let track:[TrackPoint]
    @Environment(\.dismiss) private var dismiss
    @State private var metric:Metric?
    @State private var pick:Int?
    private let ink = Color(hex:0x263953)
    private let mint = Color(hex:0x00C9AD)
    private let fields:[Metric] = [.duration,.parallel,.early,.similarity,.angle,.transition,.shape,.rhythm,.pressure,.stability,.centered,.separation]
    private var valid:[TurnMetrics] { rows.filter { $0.reliable == true } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:16) {
                    if let metric { detail(metric) } else { overview }
                }.padding().frame(maxWidth:620)
            }
            .background(Color(hex:0xE2EBF2))
            .navigationTitle(metric == nil ? "Segment Details" : "Metric Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.topBarLeading) {
                Button("‹ Back") { if metric != nil { metric = nil; pick = nil } else { dismiss() } }
            } }
        }.foregroundStyle(ink).preferredColorScheme(.light)
    }

    private var overview:some View {
        VStack(spacing:15) {
            if selected != nil { Button("All turns") { selected = nil } }
            ForEach(Array(segments.enumerated()),id:\.offset) { i,s in
                Button { selected = i } label: {
                HStack {
                    Text("\(s.iq)").font(.title.bold())
                    Text("Ski:IQ")
                    Text("· \(s.turnRange.lowerBound+1)–\(s.turnRange.upperBound)").font(.caption)
                    if selected == i { Image(systemName:"checkmark.circle.fill").foregroundStyle(mint) }
                    Spacer()
                    Text(s.discipline.rawValue.uppercased()).font(.caption.bold())
                }.padding().background(.white,in:RoundedRectangle(cornerRadius:20))
                }
            }
            Text("All metrics").font(.headline)
            VStack(spacing:20) {
                if let p = valid.compactMap(\.prediction).last {
                    LabeledContent("Terrain estimate",value:p.terrainLabel ?? "–")
                    if let grade = p.grade { LabeledContent("Slope pitch",value:Show.decimal(grade)+"°") }
                }
                if let release = releaseEstimate(turns:valid,samples:track) {
                    LabeledContent("Weight release · estimate",value:Show.int(release)+"%")
                }
                if let g = valid.map(\.gPeak).max() { LabeledContent("Peak G-force",value:Show.decimal(g)+" g") }
                if !valid.isEmpty {
                    let seconds = valid.map(\.duration).reduce(0,+)
                    if seconds > 0 { LabeledContent("Turn tempo",value:Show.int(60*Double(valid.count)/seconds)+" rpm") }
                }
                ForEach(fields,id:\.self) { field in
                    let value = field.meanValue(valid)
                    Button { metric = field } label: {
                        VStack(spacing:7) {
                            HStack {
                                Text(field.rawValue.uppercased()).font(.caption.bold()).tracking(1)
                                Spacer()
                                Text(value.map { Show.decimal($0)+field.unit } ?? "–")
                                Image(systemName:"chevron.right").font(.caption)
                            }
                            if field.unit == "%", let v = value {
                                ProgressView(value:min(100,max(0,v)),total:100).tint(ink)
                            }
                        }.frame(minHeight:46)
                    }.disabled(value == nil)
                }
            }.padding(20).background(.white,in:RoundedRectangle(cornerRadius:26))
        }.buttonStyle(.plain)
    }

    private func detail(_ field:Metric) -> some View {
        let turns = rows
        let values = turns.map { $0.reliable == true ? field.reading($0) : nil }
        let highest = max(1,values.compactMap { $0 }.max() ?? 1)
        return VStack(spacing:14) {
            Text(field.rawValue).font(.headline)
            if let pick, let v = values[pick] {
                Text("Turn \(pick+1) · \(Show.decimal(v))\(field.unit)").padding(12)
                    .foregroundStyle(.white).background(ink,in:Capsule())
            }
            ScrollView(.horizontal) {
                HStack(alignment:.bottom,spacing:4) {
                    ForEach(values.indices,id:\.self) { i in
                        Button { pick = i } label: {
                            VStack {
                                Capsule().fill(pick == i ? ink : turns[i].isRight ? mint : ink.opacity(0.5))
                                    .frame(width:12,height:max(3,155*(values[i] ?? 0)/highest))
                                Text("\(i+1)").font(.caption2)
                            }.frame(width:26,height:180,alignment:.bottom)
                        }.disabled(values[i] == nil).opacity(values[i] == nil ? 0.2 : 1)
                    }
                }
            }
            Text("Left turn   •   Right turn").font(.caption)
            Text("AVERAGE TURN PATH").font(.caption.bold()).tracking(1)
            AverageTrack(rows:valid,points:track)
            Text("Estimated from boot angles · darker sections indicate a larger edge angle.").font(.caption)
        }.padding().background(.white,in:RoundedRectangle(cornerRadius:25))
    }
}

private struct AverageTrack: View {
    let rows:[TurnMetrics]
    let points:[TrackPoint]
    private func samples(_ right:Bool) -> [Double?] {
        var sums = [Double](repeating:0,count:20)
        var counts = [Int](repeating:0,count:20)
        var i = 0
        for t in rows where t.isRight == right && t.duration > 0 {
            while i < points.count && points[i].t < t.start { i += 1 }
            while i < points.count && points[i].t < t.end {
                let p = points[i]
                let bin = min(19,Int(20*(p.t-t.start)/t.duration))
                sums[bin] += right ? p.edgeLeft : p.edgeRight
                counts[bin] += 1
                i += 1
            }
        }
        return sums.indices.map { counts[$0] == 0 ? nil : sums[$0]/Double(counts[$0]) }
    }
    var body:some View {
        let bins = samples(false)+samples(true)
        return Canvas { c,s in
            var x = 0.0
            let dx = bins.map { sin(($0 ?? 0)*Double.pi/180) }
            let scale:Double = min(8.0,Double(s.width)*0.4/max(1,dx.prefix(20).reduce(0,+)))
            for (i,v) in bins.enumerated() {
                let u = Double(i%20)/20
                let nx = x + scale*dx[i]*cos(u*Double.pi)*(i < 20 ? 1 : -1)
                defer { x = nx }
                guard let angle = v else { continue }
                for side in [-6.0,6.0] {
                    var path = Path()
                    path.move(to:CGPoint(x:Double(s.width)/2+x+side,y:Double(i)*Double(s.height)/40))
                    path.addLine(to:CGPoint(x:Double(s.width)/2+nx+side,y:Double(i+1)*Double(s.height)/40))
                    c.stroke(path,with:.color(Color(hex:0x172C45).opacity(min(1,0.12+angle/65))),
                             style:StrokeStyle(lineWidth:5,lineCap:.round))
                }
            }
        }.frame(height:230)
    }
}
