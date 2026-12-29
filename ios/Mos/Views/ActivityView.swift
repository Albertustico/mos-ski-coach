import MosCoachCore
import MosFusion
import MosMap
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// All runs with the personal records. Shown inside the navigation stack of More.
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var camera = false
    @AppStorage("runBookmarks") private var saved = Data()
    @State private var onlyMarked = false
    private var marks: RunBookmarks { (try? JSONDecoder().decode(RunBookmarks.self, from: saved)) ?? RunBookmarks() }
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]

    private struct Day: Identifiable { var id: Date; var runs: [Run] }
    private var days: [Day] {
        let marks = marks
        return Dictionary(grouping: onlyMarked && !marks.isEmpty ? runs.filter { marks.contains($0.mark) } : runs) { Calendar.current.startOfDay(for: $0.shownStart) }
            .map { Day(id: $0.key, runs: $0.value) }.sorted { $0.id > $1.id }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 15) {
                if model.active {
                    Button { camera = true } label: { Label("FILM WITH LIVE VALUES", systemImage: "video") }.buttonStyle(MainPillStyle())
                }
                if runs.isEmpty {
                    VStack(spacing: 18) { Text("No runs yet. Open Ski and press START.").font(MosFont.of(15)); OpenSkiButton() }.frame(maxWidth: .infinity).padding(30).instrumentCard()
                } else { records }
                if !marks.isEmpty {
                    Picker("Runs", selection: $onlyMarked) { Text("All").tag(false); Text("Bookmarked").tag(true) }.pickerStyle(.segmented)
                }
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
        .pageTitle("All runs")
        .fullScreenCover(isPresented: $camera) { TelemetryCamera() }
    }

    private var records: some View {
        let summaries = runs.map(\.summary).filter(\.countsInTotals)
        let all = PersonalRecords(summaries.reversed())
        // a best value for edge angle would ask for more of it, so the evenness of both boots stands here
        let even = summaries.filter { $0.rated && $0.turnCount >= 8 && $0.phone?.manual != true }.map(\.edgeSimilarity).max()
        // Alto:IQ records only compare runs of the same group as the latest scored run
        let scored = runs.filter { $0.summary.countsInTotals && $0.summary.altoIQ != nil }
        let latest = scored.max { $0.start < $1.start }?.summary
        let best = scored.filter { $0.summary.scoreGroup == latest?.scoreGroup }.compactMap(\.summary.altoIQ).max()
        return VStack(alignment: .leading, spacing: 17) {
            Caps("Personal records, one run", size: 12, color: MosColor.text)
            if let style = latest?.score?.style {
                Text("\(ScoreName.title): \(style.title.lowercased())").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
            HStack {
                record(ScoreName.title, best.map(String.init), holder { $0.scoreGroup == latest?.scoreGroup ? $0.altoIQ.map(Double.init) : nil }) { .figure($0, nil, .iq) }
                record("Even", even.map { Show.int($0) + " %" }, holder { $0.rated && $0.turnCount >= 8 ? $0.edgeSimilarity : nil }) { .metric($0, nil, .similarity) }
                record("Vert", all.descent > 0 ? Show.grouped(all.descent) + " m" : nil, holder { $0.descent }) { .trace($0, nil, .altitude) }
            }
        }.padding(22).instrumentCard()
    }

    /// Run that holds the record. Same choice of runs as `PersonalRecords`.
    private func holder(_ value: (RunSummary) -> Double?) -> PersistentIdentifier? {
        var best: (PersistentIdentifier, Double)?
        for run in runs {
            let s = run.summary
            guard s.countsInTotals, s.phone?.manual != true, let v = value(s), v > 0, v > (best?.1 ?? 0) else { continue }
            best = (run.persistentModelID, v)
        }
        return best?.0
    }

    @ViewBuilder private func record(_ title: String, _ value: String?, _ run: PersistentIdentifier?, _ route: (PersistentIdentifier) -> Route) -> some View {
        if let value, let run { StatLink(title: title, value: value, route: route(run)) } else { Stat(title: title, value: value ?? "--") }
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
                Text("\(run.activityTitle)\(summary.dayUnknown == true ? "" : " · " + Show.clock(run.shownStart))").font(MosFont.of(15, .medium))
                Text("\(Show.turnText(run.turnCount)) · \(Show.height(run.descent)) · \(Show.topSpeed(run.topSpeed))").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                if let open = summary.openLabel { Text(open).font(MosFont.of(12, .medium)).foregroundStyle(MosColor.deepTeal) }
            }
            Spacer()
            if marks.contains(run.mark) { Image(systemName: "bookmark.fill").foregroundStyle(MosColor.deepTeal).accessibilityLabel("Bookmarked") }
            if summary.phone != nil { Image(systemName: "iphone").foregroundStyle(MosColor.secondary).accessibilityLabel("Recorded with the iPhone") }
            else { ScoreText(score: summary.altoIQ, size: 19) }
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
    /// Time of the replay while it plays. It may lie in a gap between two rows.
    @State private var clock: Double?
    @State private var playing = false
    // Built once per run, not with every step of the replay.
    @State private var path: TrackReplay?
    @State private var turnPins: [MapPin] = []
    @State private var plots: (left: AnglePlot.Snapshot, right: AnglePlot.Snapshot)?
    @State private var relief = false
    @AppStorage("speedPath") private var speedColour = false
    @State private var video = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @AppStorage("runBookmarks") private var saved = Data()
    private var marks: RunBookmarks { (try? JSONDecoder().decode(RunBookmarks.self, from: saved)) ?? RunBookmarks() }
    /// See `Rescore`. Never stored.
    @State private var second: AltoScore?

    var body: some View {
        let a = RunAnalysis.of(run)
        let summary = run.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .firstTextBaseline) {
                    if summary.dayUnknown == true { Text("Day unknown").font(MosFont.of(17, .medium)) } else {
                        Text(Show.day(run.shownStart)).font(MosFont.of(17, .medium))
                        Spacer()
                        Text("\(Show.clock(run.shownStart)) to \(Show.clock(run.shownEnd))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    }
                }.padding(.horizontal, 6)
                if summary.hasQuestion { RunDecision(run: run) }
                if summary.phone == nil {
                    if let reason = summary.unratedReason { notice(reason + (summary.turnCount == 0 ? " Distance, height and speed come from GPS and barometer." : "")) }
                }
                if summary.dayUnknown == true { notice("The time of this recording could not be read from the damaged journal. It is only listed here by the recording before it and counts in no day, season, record or Health entry.") }
                if summary.interrupted == true { notice("Restored after an interruption. The run is incomplete.") }
                if summary.phone == nil { score(a, summary) }
                if let second { secondView(second) }
                map(a, summary)
                if a.track.count > 1 { replay(a, summary) }
                if a.technique && !a.rows.isEmpty { turns(a) }
                if summary.phone == nil && summary.turnCount > 0 {
                    // the map and the charts stand where the 3D view was closed
                    MotionCard(run: run, onTime: { t in
                        playing = false
                        shown = max(1, a.track.firstIndex { $0.t > t } ?? a.track.count)
                    })
                }
                if a.technique { edges(a) }
                if let phone = summary.phone {
                    phoneValues(summary, phone)
                    if let timing = a.phoneTiming { PhoneTimingCard(timing: timing).padding(18).instrumentCard(30) }
                } else { values(a, summary) }
                if a.technique { subScores(summary) }
                markers(a, summary)
                tools(a, summary)
                Text(summary.recordedWith).font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 6)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .pageTitle(run.activityTitle, line: true, color: MosColor.tile)
        .task(id: run.summaryData) {
            second = Rescore.today(run.summary, turns: run.effectiveTurns.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.metricsData) })
            altitude = TracePoint.make(a.track) { $0.shownAltitude }
            shown = a.track.count
            path = TrackReplay(a.track, rated: a.technique)
            turnPins = a.technique ? a.rows.indices.compactMap { i in
                guard let point = a.place(a.rows[i]) else { return nil }
                return MapPin(id: String(i), title: "Turn \(i + 1)", lat: point.0, lon: point.1, symbol: a.rows[i].isRight ? "arrow.turn.up.right" : "arrow.turn.up.left", small: a.rows.count > 6)
            } : []
            if a.technique, let lo = a.track.first?.t, let hi = a.track.last?.t, hi > lo {
                plots = (AnglePlot.make(a.track.map { .init(t: $0.t, degrees: $0.edges().left ?? .nan) }, from: lo, through: hi, widthPoints: 360, maxGap: 2),
                         AnglePlot.make(a.track.map { .init(t: $0.t, degrees: $0.edges().right ?? .nan) }, from: lo, through: hi, widthPoints: 360, maxGap: 2))
            }
            #if DEBUG
            if UserDefaults.standard.string(forKey: "review") == "47" { relief = true }
            #endif
        }
        .task(id: playing) {
            // three times real time by the monotonic clock, also over a gap in the track
            guard playing, a.track.indices.contains(shown - 1) else { return }
            var time = ReplayCursor.time(a.track, index: shown - 1, clock: clock)
            var last = ContinuousClock.now
            while playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard playing, !Task.isCancelled else { return }
                let now = ContinuousClock.now, d = last.duration(to: now).components
                last = now
                time += (Double(d.seconds) + Double(d.attoseconds) * 1e-18) * 3
                clock = time
                shown = max(1, ReplayCursor.count(a.track, through: time))
                if shown >= a.track.count { playing = false }
            }
        }
        .sheet(item: $selection) { pick in
            if a.rows.indices.contains(pick.id) {
                IQDetail(title: "Turn \(pick.id + 1)", quality: a.rows[pick.id].reliable == true ? a.rows[pick.id].quality : nil, rows: [a.rows[pick.id]], single: true,
                         run: run, turn: pick.id, reason: summary.unratedReason)
            } else {
                IQDetail(title: "\(ScoreName.title), run \(run.number)", quality: a.technique ? summary.scoredQuality : nil, rows: a.technique ? a.rows : [], run: run,
                         reason: summary.unratedReason)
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
        guard run.phoneParent == nil, run.phoneRevision == nil, !model.isTransferring else { deleteFailed = true; return }       // the transfer still holds the runs
        let session = run.session, counted = run.summary.countsInTotals, mark = run.mark, held = model.comparisons(with: run)
        // first the journal, so that a crash cannot bring the run back from an open recording
        let journal: RunJournal, note: Int64
        do { journal = try RunJournal(); note = try journal.forget(run.mark) } catch { deleteFailed = true; return }
        do {
            try RunDigests.removing {
                session?.runs.removeAll { $0.persistentModelID == run.persistentModelID }
                context.delete(run)
                try context.save()
            }
        } catch {
            context.rollback()
            try? journal.withdraw(note)
            deleteFailed = true
            return
        }
        self.mark { $0.forget(mark) }
        dismiss()
        // if the file cannot be written, the answers stay without a run and go with "Delete all Alto data"
        model.removeSegmentNotes(of: mark)
        // the note of a finished recording goes with its last run
        if let session, session.end != nil, session.runs.isEmpty { model.saveRecordingNote(SkiDayNote(), started: session.start) }
        model.updateCrew()
        model.relearn()
        model.release(held)
        if counted, let session { HealthExport.decided(session, counts: false) }
    }

    private func mark(_ change: (inout RunBookmarks) -> Void) {
        var list = marks
        change(&list)
        if let data = try? JSONEncoder().encode(list) { saved = data }
    }

    private func secondView(_ score: AltoScore) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Caps("With today's score rules", size: 10)
                Spacer()
                ScoreText(score: score.value, size: 20)
            }
            Text(Rescore.note).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }.padding(22).instrumentCard(26)
    }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).instrumentCard(26)
    }

    private func score(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let quality = a.technique ? summary.scoredQuality : nil
        return VStack(spacing: 0) {
            Button { selection = Pick(id: -1) } label: {
                HStack(spacing: 18) {
                    ScoreText(score: a.technique ? summary.altoIQ : nil, size: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Caps("Primary focus", size: 10)
                        Text(quality.map { Metric.pillars[$0.focusIndex] } ?? "Not scored").font(MosFont.of(16, .medium))
                        if let iq = summary.altoIQ, let base = summary.baselineIQ {
                            Text("\(iq - base >= 0 ? "+" : "")\(iq - base) to your baseline of \(base)").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                }.padding(22).contentShape(Rectangle())
            }
            if let median = a.median {
                Text("Median of \(median.windows) overlapping 8-turn windows: \(median.value). Your usual level in this run, not the \(ScoreName.title).")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.bottom, 14)
            }
            if let q = quality {
                HStack {
                    ForEach(Array([q.balance, q.edging, q.rotary, q.rhythm].enumerated()), id: \.offset) { i, v in
                        StatLink(title: Metric.pillars[i], value: i == 3 && q.rhythmKnown == false ? "--" : Show.int(v), route: .figure(run.persistentModelID, nil, .pillar(i)))
                    }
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
        // the whole track stays on the map, the replay only moves a mark on it
        let cursor = a.track.indices.contains(shown - 1) && (playing || shown < a.track.count)
            ? path?.position(at: ReplayCursor.time(a.track, index: shown - 1, clock: clock)) : nil
        return VStack(spacing: 12) {
            Group {
                if relief {
                    TrackRelief(points: a.track, shown: shown, speed: !edge, turns: a.technique ? a.rows : [],
                                onPick: { t in
                                    playing = false
                                    shown = max(1, a.track.firstIndex { $0.t > t } ?? a.track.count)
                                },
                                onTurn: { selection = Pick(id: $0) })
                } else {
                    CreditedMap(track: a.track, fit: true, colour: edge ? .edge : .speed, turnPins: turnPins, cursor: cursor,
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
                Text("No map. There was no GPS signal during this run.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
    }

    private func replay(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let track = a.track
        let i = max(min(shown, track.count) - 1, 0)
        let p = track[i]
        let now = ReplayCursor.time(track, index: i, clock: clock)
        // in a gap the last row is old: nothing of it is shown as the present
        let known = ReplayCursor.measured(track, index: i, at: now)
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
                    .sidewaysDrag { seek($0 / max(1, geo.size.width), track.count) }
            }.frame(height: 105)
                .overlay { if altitude.count < 2 { Text("No altitude recorded").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).allowsHitTesting(false) } }
                .accessibilityElement().accessibilityLabel("Altitude profile").accessibilityValue(p.shownAltitude.map { Show.int($0) + " metres" } ?? "Not recorded")
                .accessibilityAdjustableAction { direction in
                    playing = false
                    shown = min(track.count, max(1, shown + (direction == .increment ? 50 : -50)))
                }
            HStack {
                Stat(title: "Time", value: Show.time(now - (track.first?.t ?? now)))
                StatLink(title: "Altitude", value: (known ? p.shownAltitude : nil).map { Show.grouped($0) + " m" } ?? "--", route: .trace(run.persistentModelID, nil, .altitude))
                StatLink(title: "Speed", value: (known ? p.shownSpeed : nil).map { Show.speed($0) } ?? "--", route: .trace(run.persistentModelID, nil, .speed))
                if a.technique {
                    StatLink(title: "Edge L / R", value: [known ? p.edges().left : nil, known ? p.edges().right : nil].map { $0.map { Show.int($0) + "°" } ?? "--" }.joined(separator: " / "),
                             route: .metric(run.persistentModelID, nil, .angle))
                }
            }
            if !known { Text("No data was recorded at this moment.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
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
        // the same moment as in the altitude profile and on the map
        if let plots, let lo = a.track.first?.t, let hi = a.track.last?.t, hi > lo, a.track.indices.contains(shown - 1) {
            let now = ReplayCursor.time(a.track, index: shown - 1, clock: clock)
            AngleCanvas(left: plots.left, right: plots.right,
                        rangeT: lo...hi, summary: "Edge angle of both boots over the run", cursor: now,
                        reading: edgeReading(a, now, from: lo), onPick: { t in
                            playing = false
                            shown = max(1, a.track.firstIndex { $0.t > t } ?? a.track.count)
                        })
            if let i = a.rows.firstIndex(where: { $0.start <= now && now < $0.end }) { TurnPick(run: run, rows: a.rows, pick: i).padding(.horizontal, 8) }
        }
    }

    private func edgeReading(_ a: RunAnalysis, _ t: Double, from lo: Double) -> String {
        let n = ReplayCursor.count(a.track, through: t)
        let point = n > 0 && ReplayCursor.measured(a.track, index: n - 1, at: t) ? a.track[n - 1] : nil
        let edges = [point?.edges().left, point?.edges().right]
        return "\(Show.time(t - lo)) · Left \(edges[0].map { Show.int($0) + "°" } ?? "--") · Right \(edges[1].map { Show.int($0) + "°" } ?? "--")"
    }

    // MARK: Values

    private func values(_ a: RunAnalysis, _ s: RunSummary) -> some View {
        let known = a.technique && s.turnCount > 0, id = run.persistentModelID
        return VStack(spacing: 19) {
            HStack {
                StatLink(title: "Turns", value: Show.turns(s.turnCount), route: .metrics(id, nil))
                StatLink(title: "Edge median", value: known ? Show.int(s.medianEdge) + "°" : "--", route: .metric(id, nil, .angle))
                StatLink(title: "Edge max", value: known ? Show.int(s.maxEdge) + "°" : "--", route: .metric(id, nil, .angle))
            }
            HStack {
                StatLink(title: "G median", value: known ? Show.decimal(s.gPeak) + " g" : "--", route: .figure(id, nil, .peakG))
                StatLink(title: "Top speed", value: Show.topSpeed(s.topSpeed), route: .trace(id, nil, .speed))
                Stat(title: "Avg slope", value: RunGeometry.grade(descent: s.descent, distance: s.distance).map { Show.decimal($0) + "°" } ?? "--")
            }
            HStack {
                StatLink(title: "Vertical", value: Show.height(s.descent), route: .trace(id, nil, .altitude))
                Stat(title: "Distance", value: Show.distance(s.distance))
                Stat(title: "Time", value: Show.time(s.activeSeconds))
            }
        }.padding(22).instrumentCard()
    }

    private func phoneValues(_ s: RunSummary, _ p: PhoneSummary) -> some View {
        let seconds = { (v: Double?) in v.map { Show.decimal($0) + " s" } ?? "--" }
        let turned = s.turnCount > 0, id = run.persistentModelID
        return VStack(alignment: .leading, spacing: 19) {
            HStack {
                StatLink(title: "Turns", value: Show.turns(s.turnCount), route: .figure(id, nil, .lean))
                StatLink(title: "Lean (est.)", value: p.inclination.map { turned ? Show.int($0) + "°" : "--" } ?? "--", route: .figure(id, nil, .lean))
                StatLink(title: "Lean max", value: p.maxInclination.map { turned ? Show.int($0) + "°" : "--" } ?? "--", route: .figure(id, nil, .lean))
            }
            HStack {
                Stat(title: "Left turn", value: seconds(p.leftSeconds))
                Stat(title: "Right turn", value: seconds(p.rightSeconds))
                Stat(title: "Rhythm", value: p.rhythm.map { Show.int($0) + "%" } ?? "--")
            }
            HStack {
                StatLink(title: "Vertical", value: Show.height(s.descent), route: .trace(id, nil, .altitude))
                Stat(title: "Distance", value: Show.distance(s.distance))
                StatLink(title: "Top speed", value: Show.topSpeed(s.topSpeed), route: .trace(id, nil, .speed))
            }
            if p.manual == true { Text("Saved without a detected descent.").font(MosFont.of(14, .medium)) }
            Text("Measured with the iPhone in your pocket. Lean is estimated from speed and turning and is not an edge angle. Edges, balance and \(ScoreName.title) need the boot sensors.")
                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }.padding(22).instrumentCard()
    }

    private func subScores(_ s: RunSummary) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Caps("Score parts", size: 12, color: MosColor.text)
            let id = run.persistentModelID
            bar("Edge angle", s.sub.edge, .metric(id, nil, .angle), chart: "edge angle, degrees")
            bar("Early edging", s.sub.early, .metric(id, nil, .early))
            bar("Edging similarity", s.sub.similarity, .metric(id, nil, .similarity))
            bar("Parallel skis", s.sub.parallel, .metric(id, nil, .parallel))
            bar("Balance", s.sub.balance, .metric(id, nil, .centered), chart: "lean off centre, degrees")
            bar("Dynamics", s.sub.dynamics, .figure(id, nil, .peakG), chart: "peak G")
            bar("Rhythm", s.sub.rhythm, .metric(id, nil, .duration), chart: "turn duration, seconds")
            if s.rough { Text("Rough terrain: edge values do not count here.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
        }.padding(22).instrumentCard()
    }
    /// `chart` names what the linked chart measures where that is not the score itself.
    private func bar(_ title: String, _ v: Double, _ route: Route, chart: String? = nil) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 7) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(Show.int(v)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                }.font(MosFont.of(14))
                GeometryReader { geo in
                    Capsule().fill(MosColor.tile)
                    Capsule().fill(MosColor.navy).frame(width: geo.size.width * CGFloat(min(100, max(0, v))) / 100)
                }.frame(height: 7)
                if let chart {
                    Text("Score 0 to 100. The chart shows the \(chart).").font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityElement(children: .combine).accessibilityHint("Opens the chart")
    }

    // MARK: Tools

    @ViewBuilder private func markers(_ a: RunAnalysis, _ summary: RunSummary) -> some View {
        let dates = (UserDefaults.standard.array(forKey: "runMarkers") as? [Date] ?? []).filter { $0 >= run.start && $0 <= run.effectiveEnd }
        if !dates.isEmpty {
            RowGroup(title: "Your markers") {
                ForEach(dates, id: \.self) { date in
                    Button {
                        playing = false
                        let t = summary.start + date.timeIntervalSince(run.start)
                        // the replay says so where nothing was recorded at this moment
                        shown = max(1, ReplayCursor.count(a.track, through: t))
                        clock = t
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
                    AnalysisStudio(markers: a.rows.map { $0.start - summary.start }, telemetry: a.technique ? a.track : [], origin: summary.start).pageTitle("")
                } label: { RowLabel(title: "Video with turn markers", symbol: "film") }
                NavigationLink { RevisionView(run: run).pageTitle("") } label: { RowLabel(title: "Timeline and export", symbol: "square.and.arrow.up") }
            }
            RowGroup {
                Button { mark { $0.toggle(run.mark) } } label: {
                    RowLabel(title: marks.contains(run.mark) ? "Remove bookmark" : "Bookmark this run",
                             symbol: marks.contains(run.mark) ? "bookmark.fill" : "bookmark")
                }
            }
            if run.phoneParent != nil || run.phoneRevision != nil {
                Text("Restore the original in Timeline and export before deleting this recording.").font(MosFont.of(14))
            } else {
                Button("Delete run", role: .destructive) { confirmDelete = true }.font(MosFont.of(15, .medium)).foregroundStyle(MosColor.warning).frame(minHeight: 48)
                    .disabled(model.isTransferring)
            }
        }
    }
}
