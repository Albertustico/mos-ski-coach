import MosCoachCore
import MosFusion
import MosMap
import MosStore
import SwiftData
import SwiftUI

/// All runs with the personal records. Shown inside the navigation stack of More.
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = false
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]

    private struct Day: Identifiable { var id: Date; var runs: [Run] }
    private var days: [Day] {
        Dictionary(grouping: runs) { Calendar.current.startOfDay(for: $0.start) }
            .map { Day(id: $0.key, runs: $0.value) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 15) {
                if model.active {
                    Button { camera = true } label: { Label("FILM WITH LIVE VALUES", systemImage: "video") }.buttonStyle(MainPillStyle())
                }
                if runs.isEmpty {
                    Text("No runs yet. Open Ski and press START.").font(MosFont.of(15)).frame(maxWidth: .infinity).padding(30).instrumentCard()
                } else { records }
                ForEach(days) { day in
                    VStack(alignment: .leading, spacing: 0) {
                        NavigationLink(value: Route.day(day.id)) {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Caps(Show.day(day.id), size: 12, color: MosColor.text)
                                    Text(total(day)).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                                }
                                Spacer()
                                Image(systemName: "map")
                            }.padding(22).contentShape(Rectangle())
                        }
                        ForEach(day.runs) { run in
                            Rectangle().fill(MosColor.line).frame(height: 1).padding(.horizontal, 22)
                            NavigationLink(value: Route.run(run.persistentModelID)) { row(run) }
                            if run.summary.needsConfirmation { RunDecision(run: run).padding(.horizontal, 10).padding(.bottom, 12) }
                        }
                    }.instrumentCard()
                }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .navigationTitle("All runs").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $camera) { TelemetryCamera() }
    }

    private var records: some View {
        let summaries = runs.map(\.summary).filter(\.countsInTotals)
        let all = PersonalRecords(summaries)
        // edge and score fields of a run without boot measurement are unknown, not zero
        let boots = PersonalRecords(summaries.filter { $0.rated })
        return VStack(alignment: .leading, spacing: 17) {
            Caps("Personal records", size: 12, color: MosColor.text)
            HStack {
                Stat(title: ScoreName.title, value: boots.iq.map(String.init) ?? "--")
                Stat(title: "Edge", value: boots.edge > 0 ? Show.int(boots.edge) + "°" : "--")
                Stat(title: "Speed", value: all.speed > 0 ? Show.speed(all.speed) : "--")
                Stat(title: "Vert", value: all.descent > 0 ? Show.grouped(all.descent) + " m" : "--")
            }
        }.padding(22).instrumentCard()
    }

    private func total(_ day: Day) -> String {
        let counted = day.runs.counted
        let turns = counted.reduce(0) { $0 + $1.turnCount }, height = counted.reduce(0.0) { $0 + $1.descent }
        return counted.isEmpty ? day.runs.countText : "\(day.runs.countText) · \(Show.turnText(turns)) · \(Show.height(height))"
    }

    private func row(_ run: Run) -> some View {
        let summary = run.summary
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(summary.phone?.manual == true ? "Recording" : "Run \(run.number)") · \(Show.clock(run.start))").font(MosFont.of(15, .medium))
                Text("\(Show.turnText(run.turnCount)) · \(Show.height(run.descent)) · \(Show.topSpeed(run.topSpeed))").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                if let open = summary.openLabel { Text(open).font(MosFont.of(12, .medium)).foregroundStyle(MosColor.deepTeal) }
            }
            Spacer()
            if summary.phone != nil { Image(systemName: "iphone").foregroundStyle(MosColor.secondary).accessibilityLabel("Recorded with the iPhone") }
            else { ScoreText(score: summary.rated ? summary.quality?.iq : nil, size: 19) }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
        }.padding(.horizontal, 22).frame(minHeight: 68).contentShape(Rectangle())
    }
}

/// One run with replay, values and tools. Segments and metrics open their own screens.
struct RunDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    let run: Run
    @State private var selection: Pick?
    private struct Pick: Identifiable { let id: Int }
    @State private var altitude: [TracePoint] = []
    @State private var shown = 0
    @State private var playing = false
    @State private var relief = false
    @State private var speedColour = false
    @State private var video = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false

    var body: some View {
        let a = RunAnalysis.of(run)
        let summary = run.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Show.day(run.start)).font(MosFont.of(17, .medium))
                    Spacer()
                    Text("\(Show.clock(run.start)) to \(Show.clock(run.end))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                }.padding(.horizontal, 6)
                if summary.hasQuestion { RunDecision(run: run) }
                if summary.phone == nil {
                    if summary.turnCount == 0 { notice("No turns were detected, so no technique was measured. Distance, height and speed come from GPS and barometer.") }
                    else if !summary.measured { notice("No reliable boot measurement. Edge angles and technique are unknown for this run.") }
                    else if summary.hasGap == true { notice("The sensor data has a gap, so this run gets no technique values and no score.") }
                }
                if summary.interrupted == true { notice("Restored after an interruption. The run is incomplete.") }
                if summary.phone == nil { score(a, summary) }
                map(a, summary)
                if a.track.count > 1 { replay(a, summary) }
                if a.technique && !a.rows.isEmpty { turns(a) }
                if a.technique { edges(a) }
                if let phone = summary.phone { phoneValues(summary, phone) } else { values(a, summary) }
                if a.technique { subScores(summary) }
                markers(a, summary)
                tools(a, summary)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .navigationTitle(summary.phone?.manual == true ? "Recording" : "Run \(run.number)").navigationBarTitleDisplayMode(.inline)
        .task {
            let step = max(1, (a.track.count + 499) / 500)
            altitude = a.track.indices.compactMap { i in
                guard i % step == 0 || i == a.track.count - 1, let height = a.track[i].shownAltitude else { return nil }
                return TracePoint(id: i, value: height)
            }
            shown = a.track.count
        }
        .task(id: playing) {
            // three times real time
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                shown = min(shown + 3, a.track.count)
                if shown >= a.track.count { playing = false }
            }
        }
        .sheet(item: $selection) { pick in
            if a.rows.indices.contains(pick.id) {
                IQDetail(title: "Turn \(pick.id + 1)", quality: a.rows[pick.id].quality, rows: [a.rows[pick.id]], single: true)
            } else {
                IQDetail(title: "\(ScoreName.title), run \(run.number)", quality: a.technique ? summary.quality : nil, rows: a.rows)
            }
        }
        .sheet(isPresented: $video) { VideoView(run: run, track: a.track) }
        .confirmationDialog("Remove this run from the history? The raw data journal stays.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { delete() }
        }
        .alert("The run could not be deleted. Nothing was changed.", isPresented: $deleteFailed) { Button("OK") {} }
    }

    /// The crew entry and the ski day in Health must not keep values of a deleted run. Season and trophies follow in SeasonShell.
    private func delete() {
        let session = run.session, counted = run.summary.countsInTotals
        session?.runs.removeAll { $0.persistentModelID == run.persistentModelID }
        context.delete(run)
        do { try context.save() } catch {
            context.rollback()
            deleteFailed = true
            return
        }
        dismiss()
        model.updateCrew()
        if counted, let session { HealthExport.decided(session, counts: false) }
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).instrumentCard(26)
    }

    private func score(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let quality = a.technique ? summary.quality : nil
        return VStack(spacing: 0) {
            Button { selection = Pick(id: -1) } label: {
                HStack(spacing: 18) {
                    ScoreText(score: quality?.iq, size: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Caps("Primary focus", size: 10)
                        Text(quality.map { Metric.pillars[$0.focusIndex] } ?? "Not scored").font(MosFont.of(16, .medium))
                        if let iq = summary.moIQ, let base = summary.baselineIQ {
                            Text("\(iq - base >= 0 ? "+" : "")\(iq - base) to your baseline of \(base)").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                }.padding(22).contentShape(Rectangle())
            }
            if let q = quality {
                HStack {
                    Stat(title: "Balance", value: Show.int(q.balance))
                    Stat(title: "Edging", value: Show.int(q.edging))
                    Stat(title: "Rotary", value: Show.int(q.rotary))
                    Stat(title: "Rhythm", value: Show.int(q.rhythm))
                }.padding(.horizontal, 22).padding(.bottom, 18)
            }
            if a.technique {
                Rectangle().fill(MosColor.line).frame(height: 1)
                NavigationLink(value: Route.metrics(run.persistentModelID, nil)) {
                    HStack { Text("All metrics").font(MosFont.of(15, .medium)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)) }
                        .padding(.horizontal, 22).frame(minHeight: 56).contentShape(Rectangle())
                }
            }
        }.instrumentCard()
    }

    // MARK: Map and replay

    private func map(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let edge = a.technique && !speedColour
        let pins: [MapPin] = shown == a.track.count && a.technique ? a.rows.indices.compactMap { i in
            guard let point = a.rows[i].position(on: a.track) else { return nil }
            return MapPin(id: String(i), title: "Turn \(i + 1)", lat: point.0, lon: point.1, symbol: a.rows[i].isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
        } : []
        return VStack(spacing: 12) {
            Group {
                if relief { TrackRelief(points: a.track, shown: shown, speed: !edge) }
                else {
                    CreditedMap(track: Array(a.track.prefix(shown)), fit: true, colour: edge ? .edge : .speed, turnPins: pins,
                                onTurn: { id in if let i = Int(id) { selection = Pick(id: i) } })
                }
            }.frame(height: 310).clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            if a.track.count > 1 {
                HStack(spacing: 10) {
                    Picker("View", selection: $relief) { Text("Map").tag(false); Text("3D track").tag(true) }
                    if a.technique { Picker("Path colour", selection: $speedColour) { Text("Edge").tag(false); Text("Speed").tag(true) } }
                }.pickerStyle(.segmented)
                Text(edge ? "Light to dark blue: estimated edge angle, 0 to 70°. Grey: not measured." : "Light to dark blue: speed, 0 to 70 km/h. Grey: not measured.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else {
                Text("No GPS track for this run.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
    }

    private func replay(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let track = a.track
        let i = max(min(shown, track.count) - 1, 0)
        let p = track[i]
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Caps("Altitude and replay", size: 12, color: MosColor.text)
                Spacer()
                Button {
                    if shown >= track.count { shown = 1 }
                    playing.toggle()
                } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44).background(MosColor.tile, in: Circle()) }
                    .accessibilityLabel(playing ? "Pause" : "Play replay")
            }
            GeometryReader { geo in
                TraceChart(title: "Altitude", points: altitude, cursor: i).contentShape(Rectangle())
                    .onTapGesture { point in seek(point.x / max(1, geo.size.width), track.count) }
                    .gesture(DragGesture(minimumDistance: 10).onChanged { seek($0.location.x / max(1, geo.size.width), track.count) })
            }.frame(height: 105)
                .overlay { if altitude.count < 2 { Text("No altitude recorded").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).allowsHitTesting(false) } }
                .accessibilityElement().accessibilityLabel("Altitude profile").accessibilityValue(p.shownAltitude.map { Show.int($0) + " metres" } ?? "Not recorded")
                .accessibilityAdjustableAction { direction in
                    playing = false
                    shown = min(track.count, max(1, shown + (direction == .increment ? 50 : -50)))
                }
            HStack {
                Stat(title: "Time", value: Show.time(p.t - (track.first?.t ?? p.t)))
                Stat(title: "Altitude", value: p.shownAltitude.map { Show.grouped($0) + " m" } ?? "--")
                Stat(title: "Speed", value: p.shownSpeed.map { Show.speed($0) } ?? "--")
                if a.technique { Stat(title: "Edge L / R", value: [p.edges().left, p.edges().right].map { $0.map { Show.int($0) + "°" } ?? "--" }.joined(separator: " / ")) }
            }
        }.padding(22).instrumentCard()
    }

    private func seek(_ fraction: CGFloat, _ count: Int) {
        playing = false
        shown = 1 + Int(min(1, max(0, Double(fraction))) * Double(count - 1))
    }

    // MARK: Turns

    private func turns(_ a: RunAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Caps("Turns (\(a.rows.count))", size: 12, color: MosColor.text).padding(.leading, 22)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 9) {
                    ForEach(a.rows.indices, id: \.self) { i in
                        let m = a.rows[i]
                        Button { selection = Pick(id: i) } label: {
                            VStack(spacing: 8) {
                                Label("\(i + 1)", systemImage: m.isRight ? "arrow.turn.up.right" : "arrow.turn.up.left").font(MosFont.of(12))
                                ScoreText(score: m.reliable == true ? m.quality?.iq : nil, size: 18)
                                Text(m.reliable == true ? "\(Show.int(m.maxEdge))°" : "--").font(MosFont.of(12)).monospacedDigit()
                            }.frame(width: 82, height: 110).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        }.accessibilityLabel("Turn \(i + 1), \(m.isRight ? "right" : "left")")
                    }
                }.padding(.horizontal, 18)
            }.frame(height: 110)
        }.padding(.vertical, 22).instrumentCard()
    }

    @ViewBuilder private func edges(_ a: RunAnalysis) -> some View {
        if let lo = a.track.first?.t, let hi = a.track.last?.t, hi > lo {
            AngleCanvas(left: AnglePlot.make(a.track.map { .init(t: $0.t, degrees: $0.edges().left ?? .nan) }, from: lo, through: hi, widthPoints: 360, maxGap: 2),
                        right: AnglePlot.make(a.track.map { .init(t: $0.t, degrees: $0.edges().right ?? .nan) }, from: lo, through: hi, widthPoints: 360, maxGap: 2),
                        rangeT: lo...hi, summary: "Edge angle of both boots over the run")
        }
    }

    // MARK: Values

    private func values(_ a: RunAnalysis, _ s: RunSummary) -> some View {
        let known = a.technique && s.turnCount > 0
        return VStack(spacing: 19) {
            HStack {
                Stat(title: "Turns", value: Show.turns(s.turnCount))
                Stat(title: "Edge median", value: known ? Show.int(s.medianEdge) + "°" : "--")
                Stat(title: "Edge max", value: known ? Show.int(s.maxEdge) + "°" : "--")
            }
            HStack {
                Stat(title: "G median", value: known ? Show.decimal(s.gPeak) + " g" : "--")
                Stat(title: "Top speed", value: Show.topSpeed(s.topSpeed))
                Stat(title: "Avg pitch", value: RunGeometry.grade(descent: s.descent, distance: s.distance).map { Show.decimal($0) + "°" } ?? "--")
            }
            HStack {
                Stat(title: "Vertical", value: Show.height(s.descent))
                Stat(title: "Distance", value: Show.distance(s.distance))
                Stat(title: "Time", value: Show.time(s.end - s.start))
            }
        }.padding(22).instrumentCard()
    }

    private func phoneValues(_ s: RunSummary, _ p: PhoneSummary) -> some View {
        let seconds = { (v: Double?) in v.map { Show.decimal($0) + " s" } ?? "--" }
        let turned = s.turnCount > 0
        return VStack(alignment: .leading, spacing: 19) {
            HStack {
                Stat(title: "Turns", value: Show.turns(s.turnCount))
                Stat(title: "Lean (est.)", value: turned ? Show.int(p.inclination) + "°" : "--")
                Stat(title: "Lean max", value: turned ? Show.int(p.maxInclination) + "°" : "--")
            }
            HStack {
                Stat(title: "Left turn", value: seconds(p.leftSeconds))
                Stat(title: "Right turn", value: seconds(p.rightSeconds))
                Stat(title: "Rhythm", value: p.rhythm.map { Show.int($0) + "%" } ?? "--")
            }
            HStack {
                Stat(title: "Vertical", value: Show.height(s.descent))
                Stat(title: "Distance", value: Show.distance(s.distance))
                Stat(title: "Top speed", value: Show.topSpeed(s.topSpeed))
            }
            if p.manual == true { Text("Saved without a detected descent.").font(MosFont.of(14, .medium)) }
            Text("Measured with the iPhone in your pocket. Lean is estimated from speed and turning and is not an edge angle. Edges, balance and \(ScoreName.title) need the boot sensors.")
                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }.padding(22).instrumentCard()
    }

    private func subScores(_ s: RunSummary) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Caps("Score parts", size: 12, color: MosColor.text)
            bar("Edge angle", s.sub.edge)
            bar("Early edging", s.sub.early)
            bar("Edging similarity", s.sub.similarity)
            bar("Parallel skis", s.sub.parallel)
            bar("Balance", s.sub.balance)
            bar("Dynamics", s.sub.dynamics)
            bar("Rhythm", s.sub.rhythm)
            if s.rough { Text("Rough terrain: edge values do not count here.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
        }.padding(22).instrumentCard()
    }
    private func bar(_ title: String, _ v: Double) -> some View {
        VStack(spacing: 7) {
            HStack { Text(title); Spacer(); Text(Show.int(v)).monospacedDigit() }.font(MosFont.of(14))
            GeometryReader { geo in
                Capsule().fill(MosColor.tile)
                Capsule().fill(MosColor.navy).frame(width: geo.size.width * CGFloat(min(100, max(0, v))) / 100)
            }.frame(height: 7)
        }.accessibilityElement(children: .combine)
    }

    // MARK: Tools

    @ViewBuilder private func markers(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let dates = (UserDefaults.standard.array(forKey: "runMarkers") as? [Date] ?? []).filter { $0 >= run.start && $0 <= run.end }
        if !dates.isEmpty {
            RowGroup(title: "Your markers") {
                ForEach(dates, id: \.self) { date in
                    Button {
                        playing = false
                        let t = summary.start + date.timeIntervalSince(run.start)
                        shown = min(a.track.count, 1 + (a.track.firstIndex { $0.t >= t } ?? a.track.count))
                    } label: { RowLabel(title: Show.time(date.timeIntervalSince(run.start)), symbol: "flag", trailing: "arrow.up") }.disabled(a.track.isEmpty)
                }
            }
        }
    }

    private func tools(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        VStack(spacing: 15) {
            RowGroup(title: "Video and export") {
                Button { video = true } label: { RowLabel(title: "Video with overlay", symbol: "video") }.disabled(a.track.isEmpty)
                NavigationLink {
                    AnalysisStudio(markers: a.rows.map { $0.start - summary.start }, telemetry: a.technique ? a.track : [], origin: summary.start)
                } label: { RowLabel(title: "Video with turn markers", symbol: "film") }
                NavigationLink { RevisionView(run: run) } label: { RowLabel(title: "Timeline and export", symbol: "square.and.arrow.up") }
            }
            Button("Delete run", role: .destructive) { confirmDelete = true }.font(MosFont.of(15, .medium)).foregroundStyle(MosColor.warning).frame(minHeight: 48)
        }
    }
}
