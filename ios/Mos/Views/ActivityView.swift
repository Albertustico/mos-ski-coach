import MosFusion
import MosStore
import SwiftData
import SwiftUI

struct ActivityView: View {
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
            Screen(title: "Activity") {
                if runs.isEmpty {
                    Card { Text("Noch keine Läufe. Starte mit der Taste „Ski“.").font(MosFont.of(17)) }
                }
                ForEach(days) { day in
                    Text(Show.day(day.id)).font(MosFont.of(20, .bold)).padding(.top, 8)
                    Text(total(day)).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    ForEach(day.runs) { r in
                        NavigationLink { RunDetailView(run: r) } label: { row(r) }.buttonStyle(.plain)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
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
                    Text(phone == nil ? "\(r.turnCount) Turns · max. \(Show.int(r.maxEdge))° · \(Show.speed(r.topSpeed))"
                        : "\(r.turnCount) Turns · \(Show.int(r.descent)) hm · \(Show.speed(r.topSpeed))")
                        .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }
                Spacer()
                if phone == nil {
                    Text(r.msi.map { String($0) } ?? "–").font(MosFont.number(32)).foregroundStyle(MosColor.mint)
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
    @State private var track: [TrackPoint] = []
    @State private var shown = 0
    @State private var playing = false
    @State private var video = false
    @State private var confirmDelete = false

    var body: some View {
        Screen(title: run.summary.phone?.manual == true ? "Aufzeichnung" : "Lauf \(run.number)") {
            CreditedMap(track: Array(track.prefix(shown)), fit: true, colour: run.summary.phone == nil ? .edge : .speed)
                .frame(height: 340)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            if run.summary.phone != nil {
                Text("Farbe der Strecke: Tempo von 0 bis 70 km/h").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if track.count > 1 { replay }
            if let p = run.summary.phone { phoneValues(run.summary, p) } else {
                if let quality = run.summary.quality { qualityCard(quality) }
                values(run.summary)
                subScores(run.summary)
            }
            Button("Video mit Overlay") { video = true }.buttonStyle(BigButtonStyle(filled: true)).disabled(track.isEmpty)
            Button("Lauf löschen", role: .destructive) { confirmDelete = true }.buttonStyle(BigButtonStyle())
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            track = run.track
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
        .sheet(isPresented: $video) { VideoView(run: run, track: track) }
        .confirmationDialog("Diesen Lauf endgültig löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                dismiss()
                context.delete(run)
                try? context.save()
            }
        }
    }

    private func qualityCard(_ q: TurnQuality) -> some View {
        Card {
            Text("Ski-IQ · \(q.iq) / 160").font(MosFont.of(22, .bold))
            HStack {
                Value(title: "Balance", value: Show.int(q.balance), size: 22)
                Value(title: "Kante", value: Show.int(q.edging), size: 22)
                Value(title: "Steuerung", value: Show.int(q.rotary), size: 22)
                Value(title: "Rhythmus", value: Show.int(q.rhythm), size: 22)
            }
            DisclosureGroup("Einzelne Schwünge") {
                ForEach(run.turns.sorted { $0.start < $1.start }, id: \.persistentModelID) { record in
                    if let m = try? JSONDecoder().decode(TurnMetrics.self, from: record.metricsData),
                       let score = m.quality {
                        VStack(alignment: .leading) {
                            Text("\(m.isRight ? "Rechts" : "Links") · IQ \(score.iq) · \(Show.int(m.maxEdge))°")
                            Text("Balance \(Show.int(score.balance)) · Kante \(Show.int(score.edging))")
                            Text("Steuerung \(Show.int(score.rotary)) · Rhythmus \(Show.int(score.rhythm))")
                            if let ms = m.transitionMS { Text("Wechsel \(ms) ms") }
                            if let ms = m.engagementMS { Text("Kantengriff zur Falllinie ≈ \(ms) ms") }
                            if m.backseat { Text("Rücklage") }
                            if m.aFrame { Text("A-Frame") }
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
                Value(title: "MSI", value: s.msi.map { String($0) } ?? "–", size: 34, color: MosColor.mint)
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
                Value(title: "Turns", value: "\(s.turnCount)", size: 34, color: MosColor.mint)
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
            Text("Mit dem iPhone in der Tasche gemessen. Die Schräglage ist aus Tempo und Kurve geschätzt und kein Kantenwinkel. Kanten, Balance, Parallelität und MSI gibt es nur mit den Sensoren am Schuh.")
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
            ProgressView(value: min(max(v, 0), 100), total: 100).tint(MosColor.mint)
        }
        .accessibilityElement(children: .combine)
    }
}
