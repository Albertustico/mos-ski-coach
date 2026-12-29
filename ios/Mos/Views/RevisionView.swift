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
    @State private var preview: (before: Data, after: Data, title: String)?
    private var key: String { "edit.v1.\(run.start.timeIntervalSince1970)" }
    private var next: Run? { run.session?.sortedRuns.first { $0.start > run.start } }
    private var phone: Bool { run.summary.phone != nil }

    private func export(_ r: Run) -> RunExport {
        let turns = r.effectiveTurns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }.sorted { $0.start < $1.start }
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

    private func propose(_ kind: PhoneDecision?, whole: Bool = false) {
        guard let source = run.timelineSource, let id = run.mark.id else { return }
        let s = run.summary
        let range: ClosedRange<Double>
        if kind == nil { range = cursor...cursor }
        else if whole { range = s.start...s.end }
        else {
            // The first and last track row need not coincide with START and STOP.
            let lo = section.lowerBound == replay?.range?.lowerBound ? s.start : max(s.start, section.lowerBound)
            let hi = section.upperBound == replay?.range?.upperBound ? s.end : min(s.end, section.upperBound)
            guard lo < hi else { error = "Choose a longer section."; return }
            range = lo...hi
        }
        let turns = source.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }
            .sorted { $0.start < $1.start }
        guard let data = PhoneRevision.update(source.summaryData,part:id,range:range,kind:kind,
                    track:StoredTrack(source.trackData).points,turns:turns) else {
            error = "Choose a boundary inside the recording. Each ski section needs connected fixes or complete turns. A recording with unknown pause boundaries can only be relabelled as a whole."
            return
        }
        error = ""
        preview = (source.summaryData,data,kind?.rawValue ?? "Split at cursor")
    }

    private func impact(_ data: Data) -> String {
        guard let s = StoredRun.summary(data) else { return "Unavailable" }
        let all = PhoneRevision.read(data)?.sections?.map(\.summary) ?? [s]
        let ski = all.filter(\.countsInTotals)
        return "\(ski.count) ski sections · \(Show.distance(ski.reduce(0){ $0+$1.distance })) · \(Show.height(ski.reduce(0){ $0+$1.descent })) · \(Show.time(ski.reduce(0){ $0+$1.activeSeconds })) · \(Show.topSpeed(ski.map(\.topSpeed).max() ?? 0))"
    }

    private func commitPreview() {
        guard let change = preview, let source = run.timelineSource,
              model.revisePhone(source, from: change.before, to: change.after) else {
            error = "Could not save this decision. Reopen the recording before trying again."
            preview = nil
            return
        }
        if let session = source.session { HealthExport.decided(session, counts: session.runs.contains { $0.summary.countsInTotals }) }
        preview = nil
        original = nil
        replay = nil
        sectionURLs = []
        UserDefaults.standard.removeObject(forKey: key)
        load()
    }

    private func choices(whole: Bool) -> some View {
        Menu(whole ? "Change entire activity" : "Change selected section") {
            ForEach(PhoneDecision.allCases.filter { $0 != .trim }, id: \.self) { kind in
                Button(kind.rawValue) { propose(kind,whole:whole) }
            }
        }.frame(minHeight: 44)
    }

    private var corrections: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Correct recording", systemImage: "slider.horizontal.3").font(MosFont.of(19,.semibold))
            if let change = preview {
                Text(change.title).font(MosFont.of(16,.medium))
                Text("Before · " + impact(change.before))
                Text("After · " + impact(change.after))
                if let pieces = PhoneRevision.read(change.after)?.sections {
                    ForEach(pieces,id:\.id) { piece in
                        HStack {
                            Text(piece.kind.rawValue)
                            Spacer()
                            Text(Show.time(piece.summary.activeSeconds)).monospacedDigit()
                        }
                    }
                }
                Text("Only ski sections count toward day and season totals. The original measurements are kept.")
                Button("Save correction") { commitPreview() }.buttonStyle(BigButtonStyle(filled:true))
                Button("Cancel") { preview = nil }.frame(minHeight:44)
            } else if run.mark.id == nil || run.summary.damaged == true || run.summary.dayUnknown == true {
                Text("The original recording cannot be identified safely.")
            } else {
                if let source = run.timelineSource, let edit = source.phoneRevision {
                    if run.phoneParent == nil {
                        Button("Undo last correction") {
                            if let data = edit.undo() { preview = (source.summaryData,data,"Undo") }
                        }.buttonStyle(BigButtonStyle())
                        if edit.sections != nil {
                            Button("Restore entire recording") {
                                preview = (source.summaryData,edit.original,"Restore recorded values")
                            }.frame(minHeight:44)
                        }
                    } else { Text("Undo from the first section at \(Show.clock(source.shownStart)).") }
                }
                if run.timelineSource?.phoneRevision?.decision != .trim {
                    if (replay?.fixes.count ?? 0) < 2 { Text("Uncertain recording. Check the original time and track.") }
                    choices(whole:true)
                    if replay != nil {
                        Text("On a continuous track, cuts use the nearest GPS fix. Review the times before saving. Excluded sections stay in the timeline.")
                        choices(whole:false)
                        Button("Split at \(Show.time(max(0,cursor-run.summary.start)))") { propose(nil) }
                            .buttonStyle(BigButtonStyle())
                        Button("Exclude selected section") { propose(.removed) }.frame(minHeight:44)
                    }
                }
            }
        }
        .font(MosFont.of(15)).frame(maxWidth:.infinity,alignment:.leading)
        .padding(18).instrumentCard(26).disabled(model.active || model.isSaving || model.isTransferring)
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
            if phone { corrections }
            Text("Export options").font(MosFont.of(20,.semibold))
            Text("The options below split or join export files only.")
            if let original, let i = original.track.firstIndex(where:{ $0.t >= cursor }), i > 0, !merged, parts.count == 1 {
                Button("Split export at \(Show.time(cursor-original.track[0].t))") { apply(i) }.buttonStyle(BigButtonStyle())
            }
            if next != nil, !merged { Button("Join with the next run") { apply(-1) }.buttonStyle(BigButtonStyle()) }
            if merged || parts.count > 1 {
                Button("Reset export") { apply(0) }.buttonStyle(BigButtonStyle())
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
                if phone, let replay, let top = s.topSpeed, top > 0,
                   let fix = replay.fixes.first(where: { section.contains($0.t) && $0.knownSpeed == top &&
                       $0.fixTime != nil && ($0.accuracy ?? .infinity) <= 20 }) {
                    Button { cursor = fix.t } label: {
                        Value(title:"Top km/h ↗",value:Show.int(top*3.6),size:22)
                    }.buttonStyle(.plain).accessibilityHint("Show the first matching GPS fix on the replay")
                } else {
                    Value(title:"Top km/h",value:s.topSpeed.map { Show.int($0*3.6) } ?? "–",size:22)
                }
                Value(title:"Turns",value:"\(turns(in:section).count)",size:22)
                if !phone { Value(title:"Edge median",value:s.medianEdge.map { Show.int($0)+"°" } ?? "–",size:22) }
            }
            if phone, let replay {
                let fixes = replay.fixes.filter { section.contains($0.t) && $0.fixTime != nil }
                Text("\(fixes.count) timestamped GPS fixes · \(Show.int(s.coverage*100))% connected")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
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
