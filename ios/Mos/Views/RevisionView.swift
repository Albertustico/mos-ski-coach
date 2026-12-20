import SwiftUI
import MosFusion
import MosStore
import MosCoachCore

struct Markup: View {
    @Binding var points: [CGPoint]
    var body: some View {
        GeometryReader { geo in
            Canvas { context,size in
                let pixels = points.map { CGPoint(x:$0.x*size.width,y:$0.y*size.height) }
                for i in stride(from:0,to:pixels.count,by:3) {
                    let group = Array(pixels[i..<min(i+3,pixels.count)])
                    var path = Path()
                    path.addLines(group)
                    context.stroke(path,with:.color(MosColor.text),lineWidth:3)
                    for p in group {
                        context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(MosColor.text))
                    }
                    if group.count == 3 {
                        let b = group[1]
                        func angle(_ a: CGPoint) -> Double { atan2(Double(a.y-b.y),Double(a.x-b.x)) }
                        let value = acos(cos(angle(group[0])-angle(group[2]))) * 180 / Double.pi
                        context.draw(Text("\(Int(value.rounded()))°").foregroundColor(MosColor.text),at:CGPoint(x:b.x,y:b.y-18))
                    }
                }
            }.contentShape(Rectangle()).onTapGesture { p in
                points.append(CGPoint(x:p.x/max(1,geo.size.width),y:p.y/max(1,geo.size.height)))
            }
        }
    }
}

struct RevisionView: View {
    let run: Run
    @State private var merged = false
    @State private var parts = [RunExport]()
    @State private var cut = 1.0
    @State private var urls = [URL]()
    @State private var error = ""
    private var key: String { "edit.v1.\(run.start.timeIntervalSince1970)" }
    private var next: Run? { run.session?.sortedRuns.first { $0.start > run.start } }
    private func export(_ r: Run) -> RunExport {
        let turns = r.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }.sorted { $0.start < $1.start }
        return RunExport(start:r.start,summary:r.summary,track:r.track,turns:turns)
    }
    private func apply(_ revision: Int) {
        merged = revision < 0 && next != nil
        let original = export(run)
        if revision < 0, let next { parts = [original.merged(with:export(next))] }
        else { parts = original.split(at:revision) }
        UserDefaults.standard.set(revision,forKey:key)
        urls = []
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(key)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            for (i,p) in parts.enumerated() {
                for ext in ["gpx","csv","json"] where ext != "gpx" || !p.track.isEmpty {
                    let url = folder.appendingPathComponent("Run-\(run.number)-\(i+1).\(ext)")
                    try p.data(ext).write(to:url,options:.atomic)
                    urls.append(url)
                }
            }
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        Screen(title:"Timeline") {
            Text("Eigene Karten- und Exportfassung. Originaldaten und Gesamtwertung bleiben erhalten.")
            if parts.count == 1, let p = parts.first, p.track.count > 2 {
                let i = min(Int(cut),p.track.count-1)
                Text("Schnitt bei \(Show.decimal(p.track[i].t-p.track[0].t)) s")
                Slider(value:$cut,in:1...Double(p.track.count-1),step:1)
                Button("Teilen") { apply(i) }.buttonStyle(BigButtonStyle()).disabled(merged)
            }
            if next != nil { Button("Mit nächstem Lauf verbinden") { apply(-1) }.buttonStyle(BigButtonStyle()) }
            Button("Original wiederherstellen") { apply(0) }.buttonStyle(BigButtonStyle())
            ForEach(parts.indices,id:\.self) { i in
                Text("Teil \(i+1) · \(parts[i].turns.count) Kurven")
                if !parts[i].track.isEmpty { CreditedMap(track:parts[i].track,fit:true).frame(height:210) }
            }
            ForEach(urls,id:\.self) { url in
                ShareLink(item:url) { Text(url.lastPathComponent) }.buttonStyle(BigButtonStyle())
            }
            Text(error)
        }.onAppear { apply(UserDefaults.standard.integer(forKey:key)) }
    }
}
