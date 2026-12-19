import Charts
import MosBLE
import MosCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Colour scale of the track, the same steps as in mos_style.json.
struct TrackLegend: View {
    var unit: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LinearGradient(stops: [.init(color: Color(hex: 0x3A4A5E), location: 0), .init(color: Color(hex: 0x19E3C8), location: 30.0 / 70), .init(color: Color(hex: 0x2FFFCF), location: 50.0 / 70), .init(color: Color(hex: 0x7B5CFF), location: 1)],
                           startPoint: .leading, endPoint: .trailing).frame(height: 8).clipShape(Capsule())
            HStack { Text("0"); Spacer(); Text("35"); Spacer(); Text("70+ \(unit)") }.font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Farbskala von 0 bis 70 \(unit)")
    }
}

struct ElevationProfile: View {
    private struct P: Identifiable { var id: Int; var x: Double; var y: Double }
    private var p: [P]
    private var axis: String
    init(points: [(Double, Double)], axis: String = "Sekunden") {
        let step = max(points.count / 200, 1), x0 = points.first?.0 ?? 0
        p = stride(from: 0, to: points.count, by: step).map { P(id: $0, x: points[$0].0 - x0, y: points[$0].1) }
        self.axis = axis
    }
    var body: some View {
        let lo = p.map(\.y).min() ?? 0, hi = p.map(\.y).max() ?? 1
        if p.count > 1, hi - lo > 1 {
            Card {
                Text("Höhenprofil").font(MosFont.of(16, .semibold))
                Chart(p) { AreaMark(x: .value(axis, $0.x), yStart: .value("Tal", lo), yEnd: .value("Höhe in m", $0.y)).foregroundStyle(MosColor.mint.opacity(0.35)) }
                    .chartYScale(domain: lo...hi).frame(height: 120)
            }
        }
    }
}

enum RunExport {
    static func points(_ run: Run, _ track: [TrackPoint]) -> [GeoPoint] {
        let t0 = track.first?.t ?? 0
        var last: TrackPoint?
        // GPS is slower than the stored rate, repeated positions are left out
        return track.compactMap { p in
            defer { last = p }
            if let l = last, l.lat == p.lat, l.lon == p.lon { return nil }
            return GeoPoint(lat: p.lat, lon: p.lon, alt: p.alt, time: run.start.timeIntervalSince1970 + p.t - t0, speed: p.speed)
        }
    }
    static func gpx(_ run: Run, _ track: [TrackPoint]) throws -> URL {
        let u = Files.temporary("Abfahrt-\(run.number).gpx")
        try GPXFile(name: "Abfahrt \(run.number)", points: points(run, track)).data().write(to: u, options: .atomic)
        return u
    }
    static func csv(_ run: Run, _ track: [TrackPoint]) throws -> URL {
        let edge = { (v: Double) in run.summary.phone == nil ? String(format: "%.1f", locale: Locale(identifier: "de_DE"), v) : "" }
        var s = "Zeit_s;Breite;Laenge;Hoehe_m;Tempo_kmh;Kante_links;Kante_rechts;G\n"
        for p in track { s += String(format: "%.2f;%.6f;%.6f;%.1f;%.1f;%@;%@;%.2f\n", locale: Locale(identifier: "de_DE"), p.t, p.lat, p.lon, p.alt, p.speed * 3.6, edge(p.edgeLeft), edge(p.edgeRight), p.g) }
        return try Files.write(s, as: "Abfahrt-\(run.number).csv")
    }
}

struct SkiCompareView: View {
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @State private var a: Run?
    @State private var b: Run?
    @State private var result: RunCompare.Result?
    @State private var computed = false

    var body: some View {
        Screen(title: "Vergleich") {
            if runs.count < 2 {
                EmptyNote(icon: "arrow.left.arrow.right", title: "Zwei Abfahrten nötig", text: "Nach der zweiten Abfahrt vergleichst du hier Zeiten, Rhythmus und Technik.")
            } else {
                pick("Referenz", $a)
                pick("Deine Abfahrt", $b)
                if let a, let b, a !== b {
                    times(a, b)
                    values(a, b)
                }
            }
        }
        .onAppear { if a == nil { b = runs.first; a = runs.dropFirst().max { ($0.msi ?? 0) < ($1.msi ?? 0) } } }
        .task(id: [a?.start, b?.start]) {
            computed = false
            guard let a, let b, a !== b else { result = nil; return }
            result = RunCompare.compare(reference: RunExport.points(a, a.track), own: RunExport.points(b, b.track))
            computed = true
        }
    }

    private func pick(_ t: String, _ s: Binding<Run?>) -> some View {
        Card {
            Picker(t, selection: s) {
                ForEach(runs) { r in Text("\(Show.date(r.start)), Lauf \(r.number)").tag(Optional(r)) }
            }
            .font(MosFont.of(16)).frame(minHeight: 44)
        }
    }

    @ViewBuilder private func times(_ a: Run, _ b: Run) -> some View {
        Card {
            Text("Zwischenzeiten").font(MosFont.of(18, .semibold))
            if let r = result, r.coverage >= 0.6 {
                ForEach(Array(r.gates.enumerated()), id: \.offset) { _, g in
                    let d = g.own - g.reference
                    HStack {
                        Text("\(Show.int(g.fraction * 100)) %").font(MosFont.of(15)).frame(width: 60, alignment: .leading)
                        Text(Show.time(g.own)).font(MosFont.number(17))
                        Spacer()
                        Text(String(format: "%+.1f s", locale: Locale(identifier: "de_DE"), d)).font(MosFont.number(17)).foregroundStyle(d <= 0 ? MosColor.mint : MosColor.warning)
                    }
                }
                Hint("Gemessen mit GPS auf derselben Strecke. Unterschiede unter etwa einer Sekunde sind nicht sicher.")
            } else if computed {
                Text(result == nil ? "Die Abfahrten liegen nicht auf derselben Strecke. Zwischenzeiten wären hier falsch." : "Nur \(Show.int((result?.coverage ?? 0) * 100)) % der Strecke sind gleich. Für Zwischenzeiten reicht das nicht.")
                    .font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            } else { ProgressView() }
        }
    }

    private func values(_ a: Run, _ b: Run) -> some View {
        let x = a.summary, y = b.summary
        let turns = x.turnCount > 0 && y.turnCount > 0
        let technique = turns && x.phone == nil && y.phone == nil
        var rows: [(String, String, String)] = [("Zeit", Show.time(x.end - x.start), Show.time(y.end - y.start)), ("Höhenmeter", Show.int(x.descent), Show.int(y.descent)), ("Top", Show.speed(x.topSpeed), Show.speed(y.topSpeed))]
        if technique {
            rows += [("MSI", x.msi.map(String.init) ?? "–", y.msi.map(String.init) ?? "–"), ("Schwünge", "\(x.turnCount)", "\(y.turnCount)"), ("Rhythmus", Show.int(x.sub.rhythm), Show.int(y.sub.rhythm)),
                     ("Kante Median", "\(Show.int(x.medianEdge))°", "\(Show.int(y.medianEdge))°"), ("Parallelität", Show.int(x.sub.parallel), Show.int(y.sub.parallel)), ("Frühes Aufkanten", Show.int(x.sub.early), Show.int(y.sub.early))]
        }
        if turns && !technique {
            rows.append(("Schwünge", "\(x.turnCount)", "\(y.turnCount)"))
            let r = [x, y].map { s in s.phone.map { $0.rhythm } ?? s.sub.rhythm }
            rows.append(("Rhythmus", r[0].map { Show.int($0) } ?? "–", r[1].map { Show.int($0) } ?? "–"))
        }
        return Card {
            HStack { Text("Wert"); Spacer(); Text("Referenz").frame(width: 92, alignment: .trailing); Text("Du").frame(width: 92, alignment: .trailing) }.font(MosFont.of(13, .medium)).foregroundStyle(MosColor.secondary)
            ForEach(rows, id: \.0) { r in
                HStack { Text(r.0).font(MosFont.of(15)); Spacer(); Text(r.1).font(MosFont.number(16)).frame(width: 92, alignment: .trailing); Text(r.2).font(MosFont.number(16)).frame(width: 92, alignment: .trailing) }
            }
            if !technique { Hint("Technikwerte brauchen in beiden Abfahrten die Sensoren am Schuh.") }
        }
    }
}

struct SkiSetupView: View {
    @Environment(Suite.self) private var suite
    @AppStorage("skiBriefing") private var briefing = SkiBriefing.short.rawValue
    @AppStorage("skiSpeed") private var speed = false
    @State private var sensors = false

    var body: some View {
        Screen(title: "Sensoren und Ansagen") {
            Card {
                Text("Datenqualität").font(MosFont.of(18, .semibold))
                ForEach(Side.allCases, id: \.self) { s in
                    let i = suite.ski.sensors[s] ?? SensorInfo()
                    HStack {
                        Circle().fill(i.connected ? (i.imuError ? MosColor.warning : MosColor.mint) : MosColor.secondary).frame(width: 12, height: 12)
                        Text(s == .left ? "Links" : "Rechts").font(MosFont.of(16, .medium))
                        Spacer()
                        Text(i.connected ? (i.imuError ? "Sensorfehler" : "verbunden\(i.battery.map { ", \($0) %" } ?? "")") : "nicht verbunden").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Hint("Ohne Sensoren misst das iPhone in der Oberschenkeltasche: Strecke, Tempo, Höhenmeter, Lift, Schwünge, Rhythmus und geschätzte Schräglage. Kantenwinkel, Balance, Parallelität und MSI gibt es nur mit beiden Sensoren.")
                Button("Verbinden, Kalibrieren, Karte") { sensors = true }.buttonStyle(SmallButtonStyle(filled: true))
            }
            Card {
                Text("iPhone in der Tasche").font(MosFont.of(18, .semibold))
                Text("1. Enge, geschlossene Tasche vorn oder seitlich am Oberschenkel, links oder rechts. Die Lage in der Tasche ist egal, das iPhone darf nur nicht herumrutschen.\n2. „Ski live“ öffnen, „iPhone in der Tasche“ wählen, START drücken.\n3. Bildschirm mit der Seitentaste sperren und das iPhone einstecken.\n4. Fahren. Eine Kalibrierung ist nicht nötig. Abfahrt und Lift erkennt MO'S selbst.")
                    .font(MosFont.of(15))
                Hint("Die Schräglage ist geschätzt. Stürze oder Gefahren erkennt MO'S nicht.")
            }
            Card {
                Text("Briefing nach der Abfahrt").font(MosFont.of(18, .semibold))
                Chips(options: SkiBriefing.allCases, title: { $0.rawValue }, selection: Binding(get: { SkiBriefing(rawValue: briefing) ?? .short }, set: { briefing = $0.rawValue }))
                Button("Letztes Briefing wiederholen") { suite.speaker.say(suite.lastBriefing, .coaching) }.buttonStyle(SmallButtonStyle()).disabled(suite.lastBriefing.isEmpty)
            }
            Card {
                Toggle("Tempo ansagen", isOn: $speed).font(MosFont.of(18, .semibold))
                Text("Sachlich und höchstens alle 20 Sekunden. MO'S feuert dich nicht zu mehr Tempo an.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                Toggle("Technik-Ansagen des Coaches", isOn: Binding(get: { !suite.ski.muted }, set: { suite.ski.muted = !$0 })).font(MosFont.of(18, .semibold))
            }
        }
        .sheet(isPresented: $sensors) { SettingsView() }
    }
}
