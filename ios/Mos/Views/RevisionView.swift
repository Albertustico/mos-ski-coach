import SwiftUI
import MosFusion
import MosStore
import MosCoachCore
import MosMapCore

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
                    // drawn over a video, so white with a dark edge in every colour scheme
                    context.stroke(path,with:.color(.black.opacity(0.55)),lineWidth:6)
                    context.stroke(path,with:.color(.white),lineWidth:3)
                    for p in group {
                        context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.white))
                    }
                    // an arm without length has no angle
                    if group.count == 3, hypot(group[0].x-group[1].x,group[0].y-group[1].y) > 1, hypot(group[2].x-group[1].x,group[2].y-group[1].y) > 1 {
                        let b = group[1]
                        func angle(_ a: CGPoint) -> Double { atan2(Double(a.y-b.y),Double(a.x-b.x)) }
                        let value = acos(cos(angle(group[0])-angle(group[2]))) * 180 / Double.pi
                        context.draw(Text("\(Int(value.rounded()))°").bold().foregroundColor(.white),at:CGPoint(x:b.x,y:b.y-18))
                    }
                }
            }.contentShape(Rectangle()).onTapGesture { p in
                points.append(CGPoint(x:p.x/max(1,geo.size.width),y:p.y/max(1,geo.size.height)))
            }
        }
    }
}

struct RevisionView: View {
    @Environment(AppModel.self) private var model
    let run: Run
    @State private var original: RunExport?
    @State private var replay: TrackReplay?
    @State private var cursor = 0.0
    @State private var section = 0.0...1.0
    @State private var merged = false
    @State private var parts = [RunExport]()
    @State private var urls = [URL]()
    @State private var sectionURLs = [URL]()
    @State private var error = ""
    private var key: String { "edit.v1.\(run.start.timeIntervalSince1970)" }
    private var next: Run? { run.session?.sortedRuns.first { $0.start > run.start } }
    private var phone: Bool { run.summary.phone != nil }

    private func export(_ r: Run) -> RunExport {
        let turns = r.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }.sorted { $0.start < $1.start }
        let stored = r.storedTrack
        var out = RunExport(start:r.start,summary:r.summary,track:stored.points,turns:turns)
        out.trackStatus = stored.status
        let said = model.dayBook.segmentNotes(of:r.mark)
        out.riderNotes = said.isEmpty ? nil : said
        return out
    }
    private func load() {
        guard original == nil else { return }
        let e = export(run)
        original = e
        let r = TrackReplay(e.track,rated:e.summary.rated)
        if let range = r.range { replay = r; section = range; cursor = range.lowerBound }
        apply(UserDefaults.standard.integer(forKey:key))
    }
    /// Every call is a new snapshot. What was shared before is never written again.
    private func files(_ p: RunExport,_ name: String) throws -> [URL] {
        try ExportFiles.shared.write(["gpx","csv","json"].filter { $0 != "gpx" || !p.track.isEmpty }.map { ext in
            (name, ext, try p.data(ext))
        })
    }
    private func apply(_ revision: Int) {
        guard let original else { return }
        merged = revision < 0 && next != nil
        if revision < 0, let next { parts = [original.merged(with:export(next))] }
        else { parts = original.split(at:revision) }
        UserDefaults.standard.set(revision,forKey:key)
        urls = []
        error = ""
        do {
            for (i,p) in parts.enumerated() { urls += try files(p,"Run-\(run.number)-\(i+1)") }
        } catch { self.error = error.localizedDescription }
    }
    private func turns(in range: ClosedRange<Double>) -> [TurnMetrics] {
        (original?.turns ?? []).filter { $0.start >= range.lowerBound && $0.end <= range.upperBound }
    }
    private func exportSection() {
        guard let part = original?.section(section) else { return }
        error = ""
        do { sectionURLs = try files(part,"Run-\(run.number)-section") } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        Screen(title:"Timeline and export") {
            if let replay {
                TrackReplayView(replay:replay,phone:phone,cursor:$cursor,section:$section)
                numbers(TrackSection(replay,section))
                Button("Export this section") { exportSection() }.buttonStyle(BigButtonStyle(filled:true))
                links(sectionURLs)
            } else {
                Text(original?.trackStatus?.note ?? "This run has no recorded track.")
            }
            Text("Split or join").font(MosFont.of(20,.semibold))
            Text("Your own version for maps and export. The recorded data and the score of the run stay as they are.")
            if let original, let i = original.track.firstIndex(where:{ $0.t >= cursor }), i > 0, !merged, parts.count == 1 {
                Button("Split at \(Show.time(cursor-original.track[0].t))") { apply(i) }.buttonStyle(BigButtonStyle())
            }
            if next != nil, !merged { Button("Join with the next run") { apply(-1) }.buttonStyle(BigButtonStyle()) }
            if merged || parts.count > 1 {
                Button("Restore the original") { apply(0) }.buttonStyle(BigButtonStyle())
                ForEach(parts.indices,id:\.self) { i in
                    Text(merged ? "Joined run · \(parts[i].turns.count) turns" : "Part \(i+1) · \(parts[i].turns.count) turns")
                    if !parts[i].track.isEmpty {
                        CreditedMap(track:parts[i].track,fit:true,colour:run.summary.rated ? .edge : .speed).frame(height:210)
                            .id("\(i)-\(parts[i].track.count)")
                    }
                }
            }
            Text("Export files").font(MosFont.of(20,.semibold))
            links(urls)
            if urls.contains(where: { $0.pathExtension == "gpx" }), let upload = URL(string: "https://www.strava.com/upload/select") {
                Card {
                    Text("Strava").font(MosFont.of(18, .semibold))
                    Text("Save the GPX file to Files, then choose it on Strava's upload page. Alto is not connected to Strava and sends nothing by itself.")
                        .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    Link("Open Strava upload page", destination: upload).font(MosFont.of(15, .medium)).frame(minHeight: 44)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(MosColor.warning) }
        }
        .onAppear { load() }
        .onChange(of:section) { _,_ in sectionURLs = [] }
    }

    private func numbers(_ s: TrackSection) -> some View {
        Card {
            Text("Selected section").font(MosFont.of(18,.semibold))
            HStack {
                Value(title:"Time",value:Show.time(s.duration),size:22)
                Value(title:"Distance",value:s.distance.map { Show.int($0)+" m" } ?? "–",size:22)
                Value(title:"Descent",value:s.descent.map { Show.int($0)+" m" } ?? "–",size:22)
            }
            HStack {
                Value(title:"Top km/h",value:s.topSpeed.map { Show.int($0*3.6) } ?? "–",size:22)
                Value(title:"Turns",value:"\(turns(in:section).count)",size:22)
                if !phone { Value(title:"Edge median",value:s.medianEdge.map { Show.int($0)+"°" } ?? "–",size:22) }
            }
            if s.coverage < 0.95 {
                Text("GPS covers \(Show.int(s.coverage*100)) % of this section. The distance leaves out the rest.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
    }
    private func links(_ list: [URL]) -> some View {
        ForEach(list,id:\.self) { url in
            ShareLink(item:url) { Text(url.lastPathComponent) }.buttonStyle(BigButtonStyle())
        }
    }
}
