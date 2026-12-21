import MosFusion
import MosMap
import MosCoachCore
import MosStore
import SwiftData
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var liveCamera = false
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]

    private struct Day: Identifiable { var id: Date; var runs: [Run] }
    private var days: [Day] {
        let groups = Dictionary(grouping: runs) { Calendar.current.startOfDay(for: $0.start) }
        return groups.map { Day(id: $0.key, runs: $0.value) }.sorted { $0.id > $1.id }
    }

    #if DEBUG
    /// Launch option of .github/workflows/simulator.yml.
    @State private var opensLast = UserDefaults.standard.bool(forKey: "openLastRun")
    #endif

    var body: some View {
        NavigationStack {
            #if DEBUG
            list.navigationDestination(isPresented: $opensLast) { if let r = runs.first { RunDetailView(run: r) } }
            #else
            list
            #endif
        }
    }

    private var list: some View {
        Group {
            Screen(title: "Analyse") {
                if model.active {
                    Button { liveCamera = true } label: { Label("Live-Telemetrie filmen",systemImage:"video.fill") }
                        .buttonStyle(BigButtonStyle(filled:true))
                }
                NavigationLink("Videostudio") { AnalysisStudio() }.buttonStyle(BigButtonStyle())
                if !runs.isEmpty { records }
                if runs.isEmpty {
                    Card { Text("Noch keine Abfahrten. Tippe unter „Ski“ auf START.").font(MosFont.of(17)) }
                }
                ForEach(days) { day in
                    Text(Show.day(day.id)).font(MosFont.of(20, .bold)).padding(.top, 8)
                    Text(total(day)).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    ForEach(day.runs) { r in
                        NavigationLink { RunDetailView(run: r) } label: { row(r) }.buttonStyle(.plain)
                    }
                }
            }
            .fullScreenCover(isPresented:$liveCamera) { TelemetryCamera() }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var records: some View {
        let best = PersonalRecords(runs.map(\.summary))
        return Card {
            Label("Persönliche Rekorde",systemImage: "trophy.fill").font(MosFont.of(19,.bold)).foregroundStyle(MosColor.text)
            HStack {
                Value(title: "Ski:IQ",value: best.iq.map { String($0) } ?? "–",size: 22)
                Value(title: "Kante",value: best.edge > 0 ? "\(Show.int(best.edge))°" : "–",size: 22)
                Value(title: "km/h",value: Show.int(best.speed*3.6),size: 22)
                Value(title: "Höhenm.",value: Show.int(best.descent),size: 22)
            }
        }
    }

    private func total(_ d: Day) -> String {
        let turns = d.runs.map(\.turnCount).reduce(0, +)
        let height = d.runs.map(\.descent).reduce(0, +)
        return "\(d.runs.count) \(d.runs.count == 1 ? "Lauf" : "Läufe") · \(turns) Turns · \(Show.int(height)) Höhenmeter"
    }

    private func row(_ r: Run) -> some View {
        let phone = r.summary.phone
        return Card {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(phone?.manual == true ? "Aufzeichnung" : "Lauf \(r.number)") · \(Show.clock(r.start))").font(MosFont.of(18, .semibold))
                    if let grade = RunGeometry.grade(descent: r.descent,distance: r.distance) {
                        Text("\(Show.int(r.descent)) hm · Ø Gefälle \(Show.decimal(grade))°")
                            .font(MosFont.of(15,.medium)).foregroundStyle(MosColor.text)
                    }
                    Text(phone == nil ? "\(r.turnCount) Turns · max. \(Show.int(r.maxEdge))° · \(Show.speed(r.topSpeed))"
                        : "\(r.turnCount) Turns · \(Show.int(r.descent)) hm · \(Show.speed(r.topSpeed))")
                        .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }
                Spacer()
                if phone == nil {
                    Text(r.summary.quality.map { String($0.iq) } ?? "–").font(MosFont.number(32)).foregroundStyle(MosColor.iceBlue)
                } else {
                    Image(systemName: "iphone").font(.system(size: 26)).foregroundStyle(MosColor.secondary)
                        .accessibilityLabel("Mit dem iPhone gemessen")
                }
            }
            .frame(minHeight: 48)
        }
    }
}

struct RunDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let run: Run
    @State private var measured: [TurnMetrics] = []
    @State private var pins: [MapPin] = []
    @State private var selection: Pick?
    private struct Pick: Identifiable { let id: Int }
    @State private var angleTrace: [TracePoint] = []
    @State private var syncTrace: [TracePoint] = []
    @State private var altitudeTrace: [TracePoint] = []
    @State private var track: [TrackPoint] = []
    @State private var shown = 0
    @State private var playing = false
    @State private var relief = false
    @State private var speedColour = false
    @State private var video = false
    @State private var inspectMetrics = false
    @State private var confirmDelete = false

    var body: some View {
        Screen(title: run.summary.phone?.manual == true ? "Aufzeichnung" : "Lauf \(run.number)") {
            if run.summary.phone == nil {
                Button { selection = Pick(id:-1) } label: {
                    Card {
                        HStack(spacing:18) {
                            IQDial(score:run.summary.quality?.iq)
                            VStack(alignment:.leading,spacing:4) {
                                Text("Primary Focus").font(.caption).foregroundStyle(MosColor.secondary)
                                Text(run.summary.quality.map { Metric.pillars[$0.focusIndex] } ?? "–").font(.title2.bold())
                                Text("4 Kategorien · 12 Metriken").font(.caption)
                            }
                            Spacer()
                            Image(systemName:"chevron.right")
                        }
                    }
                }.buttonStyle(.plain)
            }
            if run.summary.hasGap == true { Text("Datenlücke · keine Technikwertung") }
            if run.summary.interrupted == true { Text("Wiederhergestellt · unvollständig") }
            if let iq = run.summary.moIQ, let base = run.summary.baselineIQ {
                Text("Ski:IQ \(iq) · Baseline \(base) · Δ \(iq-base)")
            }
            ForEach((UserDefaults.standard.array(forKey:"runMarkers") as? [Date] ?? []).filter { $0 >= run.start && $0 <= run.end },id:\.self) { date in
                Button {
                    playing = false
                    let t = run.summary.start + date.timeIntervalSince(run.start)
                    shown = min(track.count,1+(track.firstIndex { $0.t >= t } ?? track.count))
                } label: { Label("Markierung · "+Show.time(date.timeIntervalSince(run.start)),systemImage:"flag.fill") }
                .buttonStyle(BigButtonStyle()).disabled(track.isEmpty)
            }
            NavigationLink("Timeline & Export") { RevisionView(run:run) }.buttonStyle(BigButtonStyle())
            NavigationLink("Video mit Kurvenmarkern") {
                AnalysisStudio(markers:run.turns.map { $0.start-run.summary.start }.sorted(), telemetry:track, origin:run.summary.start)
            }.buttonStyle(BigButtonStyle())
            if run.summary.phone == nil, let lo = track.first?.t, let hi = track.last?.t, hi > lo {
                AngleCanvas(left:AnglePlot.make(track.map { .init(t:$0.t,degrees:$0.edgeLeft) },from:lo,through:hi,widthPoints:360,maxGap:2),
                            right:AnglePlot.make(track.map { .init(t:$0.t,degrees:$0.edgeRight) },from:lo,through:hi,widthPoints:360,maxGap:2),
                            rangeT:lo...hi,summary:"Kantenwinkel beider Schuhe im Zeitverlauf")
            }
            if run.summary.phone == nil && !track.isEmpty {
                HStack {
                    Button("Kante") { speedColour = false }.buttonStyle(BigButtonStyle(filled: !speedColour))
                    Button("Tempo") { speedColour = true }.buttonStyle(BigButtonStyle(filled: speedColour))
                }
            }
            if track.count > 1 {
                HStack {
                    Button("Karte") { relief = false }.buttonStyle(BigButtonStyle(filled: !relief))
                    Button("3D-Spur") { relief = true }.buttonStyle(BigButtonStyle(filled: relief))
                }
            }
            Group {
                if relief {
                    TrackRelief(points: track, shown: shown, speed: run.summary.phone != nil || speedColour)
                } else {
                    CreditedMap(track: Array(track.prefix(shown)), fit: true, colour: run.summary.phone == nil && !speedColour ? .edge : .speed,
                                turnPins: shown == track.count ? pins : [],
                                onTurn: { id in if let i = Int(id) { selection = Pick(id:i) } })
                }
            }
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            if !measured.isEmpty {
                Button("View details · All metrics") { inspectMetrics = true }.buttonStyle(BigButtonStyle())
                    .sheet(isPresented:$inspectMetrics) { SegmentInspector(rows:measured,track:track) }
                Text("Schwünge · \(measured.count)").font(.headline)
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack {
                        ForEach(measured.indices,id:\.self) { i in
                            let m = measured[i]
                            Button { selection = Pick(id:i) } label: {
                                VStack(alignment:.leading,spacing:6) {
                                    Label("\(i+1) · \(m.isRight ? "R" : "L")",systemImage:m.isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
                                    Text("Ski:IQ \(m.quality.map { String($0.iq) } ?? "–")").foregroundStyle(MosColor.iceBlue)
                                    Text("\(Show.decimal(m.duration)) s")
                                }.font(.subheadline.monospacedDigit()).padding(16).instrumentCard()
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if run.summary.phone != nil || speedColour {
                Text("Farbe der Strecke: Tempo von 0 bis 70 km/h").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if run.summary.phone == nil && !speedColour {
                Text("Dunkelblau bis Eisweiß · geschätzte Kante 0–70°").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if track.count > 1 {
                profile
                replay
            }
            if let p = run.summary.phone { phoneValues(run.summary, p) } else {
                if let quality = run.summary.quality { qualityCard(quality) }
                TurnTrace(title: "Kantenwinkel · Maximum", points: angleTrace)
                TurnTrace(title: "Synchronität · RMS-Abweichung", points: syncTrace)
                values(run.summary)
                subScores(run.summary)
            }
            Button("Video mit Overlay") { video = true }.buttonStyle(BigButtonStyle(filled: true)).disabled(track.isEmpty)
            Button("Lauf löschen", role: .destructive) { confirmDelete = true }.buttonStyle(BigButtonStyle())
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            track = run.track
            let step = max(1, (track.count + 499) / 500)
            altitudeTrace = track.indices.compactMap { i in
                guard (i % step == 0 || i == track.count - 1), track[i].alt.isFinite else { return nil }
                return TracePoint(id: i, value: track[i].alt)
            }
            let decoder = JSONDecoder()
            var decoded = [TurnMetrics]()
            var angles = [TracePoint](), sync = [TracePoint]()
            for (i, record) in run.turns.sorted(by: { $0.start < $1.start }).enumerated() {
                guard let m = try? decoder.decode(TurnMetrics.self, from: record.metricsData) else { continue }
                if run.summary.phone == nil { decoded.append(m) }
                guard m.reliable != false else { continue }
                if m.maxEdge.isFinite { angles.append(TracePoint(id: i + 1, value: m.maxEdge)) }
                if let rms = m.syncRMS, rms.isFinite { sync.append(TracePoint(id: i + 1, value: rms)) }
            }
            measured = decoded
            pins = decoded.indices.compactMap { i in
                guard let point = decoded[i].position(on:track) else { return nil }
                return MapPin(id:String(i),title:"Schwung \(i+1)",lat:point.0,lon:point.1,
                              symbol:decoded[i].isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
            }
            angleTrace = angles
            syncTrace = sync
            shown = track.count
        }
        .task(id: playing) {
            // three times real time
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                shown = min(shown + 3, track.count)
                if shown >= track.count { playing = false }
            }
        }
        .sheet(item:$selection) { pick in
            if measured.indices.contains(pick.id) {
                let t = measured[pick.id]
                IQDetail(title:"Schwung \(pick.id+1)",quality:t.quality,rows:[t],single:true)
            } else {
                IQDetail(title:"Ski:IQ · Lauf \(run.number)",quality:run.summary.quality,rows:measured)
            }
        }
        .sheet(isPresented: $video) { VideoView(run: run, track: track) }
        .confirmationDialog("Aus der Historie entfernen? Das Rohdatenjournal bleibt erhalten.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                dismiss()
                context.delete(run)
                try? context.save()
            }
        }
    }

    private func qualityCard(_ q: TurnQuality) -> some View {
        Card {
            Button("Ski:IQ · \(q.iq) / 160") { selection = Pick(id:-1) }.font(MosFont.of(22, .bold)).foregroundStyle(MosColor.iceBlue)
            HStack {
                Value(title: "Balance", value: Show.int(q.balance), size: 22)
                Value(title: "Edging", value: Show.int(q.edging), size: 22)
                Value(title: "Rotary", value: Show.int(q.rotary), size: 22)
                Value(title: "Rhythm", value: Show.int(q.rhythm), size: 22)
            }
            DisclosureGroup("Einzelne Schwünge") {
                ForEach(run.turns.sorted { $0.start < $1.start }, id: \.persistentModelID) { record in
                    if let m = try? JSONDecoder().decode(TurnMetrics.self, from: record.metricsData),
                       let score = m.quality {
                        VStack(alignment: .leading) {
                            Text("\(m.isRight ? "Rechts" : "Links") · IQ \(score.iq) · \(Show.int(m.maxEdge))°")
                            Text("Balance \(Show.int(score.balance)) · Kante \(Show.int(score.edging))")
                            Text("Steuerung \(Show.int(score.rotary)) · Rhythmus \(Show.int(score.rhythm))")
                            if let ai = m.prediction {
                                Text("\(ai.kind.rawValue) · \(ai.confidence) %")
                                if let snow = ai.surface, let confidence = ai.surfaceConfidence {
                                    Text("\(ai.terrainLabel ?? snow.rawValue) · \(confidence) %")
                                }
                            }
                            if let ms = m.transitionMS { Text("Wechsel \(ms) ms") }
                            if let ms = m.engagementMS { Text("Kantengriff zur Falllinie ≈ \(ms) ms") }
                            if let rms = m.syncRMS { Text("Schuhwinkel RMS ≈ \(Show.decimal(rms))°") }
                            if let ms = m.syncMS { Text("Seitenversatz \(ms) ms") }
                            if m.backseat { Text("Schuhneigung nach hinten · Schätzung") }
                            if m.aFrame { Text("A-Frame möglich") }
                            if m.wedge == true { Text("Pflug möglich") }
                            if m.drift == true { Text("Drift möglich") }
                        }.font(MosFont.of(14)).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
            }
        }
    }

    private func values(_ s: RunSummary) -> some View {
        Card {
            HStack {
                Value(title: "Ski:IQ", value: s.quality.map { String($0.iq) } ?? "–", size: 34, color: MosColor.text)
                Value(title: "Turns", value: "\(s.turnCount)", size: 34)
                Value(title: "Top", value: Show.speed(s.topSpeed))
            }
            HStack {
                Value(title: "Kante Median", value: "\(Show.int(s.medianEdge))°")
                Value(title: "Kante max.", value: "\(Show.int(s.maxEdge))°")
                Value(title: "G Median", value: Show.decimal(s.gPeak))
            }
            HStack {
                Value(title: "Höhenmeter", value: Show.int(s.descent))
                Value(title: "Distanz", value: Show.km(s.distance))
                Value(title: "Zeit", value: Show.time(s.end - s.start))
            }
        }
    }

    private func phoneValues(_ s: RunSummary, _ p: PhoneSummary) -> some View {
        let seconds = { (v: Double?) in v.map { "\(Show.decimal($0)) s" } ?? "–" }
        return Card {
            HStack {
                Value(title: "Turns", value: "\(s.turnCount)", size: 34, color: MosColor.text)
                Value(title: "Top", value: Show.speed(s.topSpeed))
                Value(title: "Rhythmus", value: p.rhythm.map { Show.int($0) } ?? "–")
            }
            HStack {
                Value(title: "≈ Schräglage", value: s.turnCount > 0 ? "\(Show.int(p.inclination))°" : "–")
                Value(title: "≈ maximal", value: s.turnCount > 0 ? "\(Show.int(p.maxInclination))°" : "–")
                Value(title: "G Median", value: s.turnCount > 0 ? Show.decimal(s.gPeak) : "–")
            }
            HStack {
                Value(title: "Linksschwung", value: seconds(p.leftSeconds))
                Value(title: "Rechtsschwung", value: seconds(p.rightSeconds))
            }
            HStack {
                Value(title: "Höhenmeter", value: Show.int(s.descent))
                Value(title: "Distanz", value: Show.km(s.distance))
                Value(title: "Zeit", value: Show.time(s.end - s.start))
            }
            if p.manual == true {
                Text("Ohne erkannte Abfahrt gespeichert.").font(MosFont.of(15, .medium))
            }
            Text("Mit dem iPhone in der Tasche gemessen. Die Schräglage ist aus Tempo und Kurve geschätzt und kein Kantenwinkel. Kanten, Balance, Parallelität und Ski:IQ gibt es nur mit den Sensoren am Schuh.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
    }

    private func subScores(_ s: RunSummary) -> some View {
        Card {
            Text("Teilwerte").font(MosFont.of(18, .semibold))
            bar("Kantenwinkel", s.sub.edge)
            bar("Frühes Aufkanten", s.sub.early)
            bar("Gleiche Kanten", s.sub.similarity)
            bar("Parallelität", s.sub.parallel)
            bar("Balance", s.sub.balance)
            bar("Dynamik", s.sub.dynamics)
            bar("Rhythmus", s.sub.rhythm)
            if s.rough {
                Text("Unruhiges Gelände: Kantenwerte zählen nicht.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
    }

    private var profile: some View {
        let low = track.map(\.alt).min() ?? 0
        let high = track.map(\.alt).max() ?? 0
        let current = min(track.count-1,max(0,shown-1))
        return Card {
            HStack {
                Text("Höhenprofil").font(MosFont.of(18,.bold))
                Spacer()
                Text("\(Show.int(track[current].alt)) m").font(MosFont.number(18)).foregroundStyle(MosColor.text)
            }
            GeometryReader { geo in
                TraceChart(title: "Höhe", points: altitudeTrace, cursor: current)
                    .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    playing = false
                    let fraction = clamp(Double(value.location.x/max(1,geo.size.width)))
                    shown = 1 + Int(fraction*Double(track.count-1))
                })
            }.frame(height: 110)
            Text("\(Show.int(high)) m bis \(Show.int(low)) m · Zum Spulen ziehen")
                .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }
    }

    private var replay: some View {
        let p = track[max(min(shown, track.count) - 1, 0)]
        let position = Binding<Double>(get: { Double(shown) }, set: {
            playing = false
            shown = Int($0)
        })
        return Card {
            HStack {
                if run.summary.phone == nil {
                    Value(title: "Kante L / R", value: "\(Show.int(abs(p.edgeLeft)))° / \(Show.int(abs(p.edgeRight)))°")
                } else {
                    Value(title: "Höhe", value: "\(Show.int(p.alt)) m")
                }
                Value(title: "Speed", value: Show.speed(p.speed))
                Value(title: "G", value: Show.decimal(p.g))
            }
            Slider(value: position, in: 1...Double(track.count))
            Button(playing ? "Pause" : "Replay abspielen") {
                if shown >= track.count { shown = 1 }
                playing.toggle()
            }
            .buttonStyle(BigButtonStyle())
        }
    }

    private func bar(_ title: String, _ v: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(MosFont.of(15))
                Spacer()
                Text(Show.int(v)).font(MosFont.number(15))
            }
            ProgressView(value: min(max(v, 0), 100), total: 100).tint(MosColor.text)
        }
        .accessibilityElement(children: .combine)
    }
}
