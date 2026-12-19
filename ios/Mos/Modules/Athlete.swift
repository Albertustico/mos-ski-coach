import Charts
import MapKit
import MosCore
import MosStore
import SwiftData
import SwiftUI

/// Apple map with a recorded line. Works worldwide, needs the internet for new areas.
struct LineMap: View {
    var points: [GeoPoint]
    var follow = false
    var body: some View {
        let step = max(points.count / 1500, 1)
        let line = stride(from: 0, to: points.count, by: step).map { CLLocationCoordinate2D(latitude: points[$0].lat, longitude: points[$0].lon) }
        Map(initialPosition: follow ? .userLocation(fallback: .automatic) : .automatic) {
            if line.count > 1 { MapPolyline(coordinates: line).stroke(MosColor.mint, lineWidth: 5) }
            UserAnnotation()
        }
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: ghost runner

struct RunView: View {
    @Environment(Suite.self) private var suite
    @Query(filter: #Predicate<Activity> { $0.kind == "run" }, sort: \Activity.start, order: .reverse) private var runs: [Activity]
    private enum Rival: String, CaseIterable { case none = "Ohne", pace = "Pace", own = "Eigener Lauf", chase = "Verfolger", interval = "Intervalle" }
    @State private var rival = Rival.none
    @State private var pace = 360.0
    @State private var own: Activity?
    @State private var head = 100.0
    @State private var plan = IntervalPlan()
    @State private var confirm = false
    private var t: Tracker { suite.tracker }

    var body: some View {
        Screen(title: "Ghost Runner") {
            if suite.locator.denied { ErrorNote(text: "Ohne Standort kann MO'S keine Strecke messen.", settings: true) }
            if t.active && t.mode == .run { live } else if t.active { ErrorNote(text: "Es läuft schon eine andere Aufzeichnung.") } else { setup }
        }
        .confirmationDialog("Lauf beenden?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Beenden und speichern") { t.stop(); Haptic.success() }
        }
    }

    private var live: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 16) {
                if let l = t.lead {
                    Card {
                        Text(l.metres >= 0 ? "Vorsprung" : "Rückstand").font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                        Text(Show.metres(abs(l.metres))).font(MosFont.number(56)).foregroundStyle(l.metres >= 0 ? MosColor.mint : MosColor.warning)
                        Text("gegen \(t.ghost?.name ?? "")").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    }
                }
                if !t.step.isEmpty { Card { Text(t.step).font(MosFont.of(34, .bold)).foregroundStyle(MosColor.mint) } }
                Card {
                    StatGrid(stats: [Stat("Distanz", Show.metres(t.stats.distance)), Stat("Zeit", Show.time(t.elapsed)), Stat("Pace", GeoMath.paceText(GeoMath.pace(t.speeds.suffix(5).reduce(0, +) / Double(max(t.speeds.suffix(5).count, 1))))),
                                      Stat("Schnitt", GeoMath.paceText(t.stats.distance > 20 ? t.elapsed / t.stats.distance * 1000 : nil)), Stat("Aufstieg", "\(Show.int(t.stats.ascent)) m"), Stat("GPS", suite.locator.point.map { "±\(Show.int($0.accuracy)) m" } ?? "sucht")], size: 30)
                }
                LineMap(points: t.points, follow: true)
                if !t.splits.isEmpty { SplitsCard(splits: t.splits) }
                HStack {
                    Button(t.paused ? "Weiter" : "Pause") { t.paused ? t.resume() : t.pause() }.buttonStyle(BigButtonStyle(filled: t.paused))
                    Button("Beenden") { confirm = true }.buttonStyle(BigButtonStyle())
                }
                if t.autoPaused { Hint("Automatisch pausiert, weil du stehst.") }
            }
        }
    }

    @ViewBuilder private var setup: some View {
        @Bindable var tracker = suite.tracker
        SectionTitle("Gegner")
        Chips(options: Rival.allCases, title: { $0.rawValue }, selection: $rival)
        Card {
            switch rival {
            case .none: Text("Freier Lauf mit Distanz, Pace und Splits.").font(MosFont.of(16))
            case .pace, .chase:
                Text("\(GeoMath.paceText(pace)) pro Kilometer").font(MosFont.number(28))
                Slider(value: $pace, in: 180...600, step: 5).accessibilityLabel("Ziel-Pace")
                if rival == .chase {
                    Text("Vorsprung am Start: \(Show.int(head)) m").font(MosFont.of(16))
                    Slider(value: $head, in: 20...500, step: 10).accessibilityLabel("Vorsprung")
                }
            case .own:
                let l = runs.filter { $0.track != nil }
                if l.isEmpty { Text("Du hast noch keinen gespeicherten Lauf.").font(MosFont.of(16)) } else {
                    Picker("Lauf", selection: $own) {
                        Text("Wählen").tag(Activity?.none)
                        ForEach(l) { r in Text("\(Show.date(r.start)), \(Show.km(r.distance)), \(Show.time(r.duration))").tag(Optional(r)) }
                    }
                }
            case .interval:
                Stepper("Aufwärmen \(plan.warmup / 60) min", value: $plan.warmup, in: 0...1200, step: 60)
                Stepper("Schnell \(plan.work) s", value: $plan.work, in: 15...600, step: 15)
                Stepper("Locker \(plan.rest) s", value: $plan.rest, in: 15...600, step: 15)
                Stepper("\(plan.rounds) Runden", value: $plan.rounds, in: 1...20)
                Stepper("Auslaufen \(plan.cooldown / 60) min", value: $plan.cooldown, in: 0...1200, step: 60)
            }
        }
        .font(MosFont.of(16))
        Button("Lauf starten") { start() }.buttonStyle(BigButtonStyle(filled: true)).disabled(rival == .own && own == nil).accessibilityIdentifier("start-run")
        Card {
            Toggle("Automatische Pause", isOn: $tracker.autoPause)
            Picker("Ansage", selection: $tracker.coaching) { Text("Nur jeden Kilometer").tag(0); ForEach([2, 5, 10], id: \.self) { Text("Alle \($0) Minuten").tag($0) } }
        }
        .font(MosFont.of(16))
        Hint("Mit Kopfhörern bleibt die Umgebung wichtig. Höre im Straßenverkehr nur auf einer Seite.")
        missions
        if !runs.isEmpty {
            SectionTitle("Läufe")
            ForEach(runs.prefix(20)) { ActivityRow(activity: $0) }
        }
    }

    private var missions: some View {
        let km = runs.map(\.distance).max() ?? 0
        let five = runs.filter { $0.distance >= 5000 }.compactMap { $0.load(Tracker.Detail.self)?.splits }.filter { $0.count >= 5 }.map { $0.prefix(5).reduce(0, +) }.min()
        let best = runs.compactMap { $0.load(Tracker.Detail.self)?.splits.min() }.min()
        return Card {
            Text("Bestwerte und Missionen").font(MosFont.of(18, .semibold))
            StatGrid(stats: [Stat("Längster", Show.km(km)), Stat("Bester km", best.map(Show.time) ?? "–"), Stat("5 km", five.map(Show.time) ?? "–")], size: 20)
            let next = [1000.0, 2000, 3000, 5000, 7500, 10000, 15000, 21097].first { $0 > km }
            if let next { Text("Nächste Mission: \(Show.km(next)) am Stück, in deinem Tempo.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
        }
    }

    private func start() {
        Task { _ = await Notifier.allow() }
        switch rival {
        case .none: t.start(.run)
        case .pace: t.start(.run, ghost: Ghost(pace: pace))
        case .chase: t.start(.run, ghost: Ghost(pace: pace), chase: head)
        case .own: t.start(.run, ghost: own.flatMap { Ghost(points: Files.track($0.track), name: "dein Lauf vom \(Show.date($0.start))") })
        case .interval: t.start(.run, plan: plan)
        }
        Haptic.success()
    }
}

struct SplitsCard: View {
    var splits: [Double]
    var body: some View {
        Card {
            Text("Splits").font(MosFont.of(16, .semibold))
            ForEach(Array(splits.enumerated()), id: \.offset) { i, s in
                HStack {
                    Text("km \(i + 1)").font(MosFont.of(15)).frame(width: 56, alignment: .leading)
                    GeometryReader { g in Capsule().fill(s == splits.min() ? MosColor.mint : MosColor.elevated).frame(width: g.size.width * CGFloat((splits.min() ?? s) / s)) }.frame(height: 14)
                    Text(Show.time(s)).font(MosFont.number(15)).frame(width: 64, alignment: .trailing)
                }
            }
        }
    }
}

struct ActivityRow: View {
    @Environment(Router.self) private var router
    var activity: Activity
    var body: some View {
        Button { router.show(.activity(activity.id)) } label: {
            Card { Row(icon: Self.icon(activity.kind), title: activity.title, detail: "\(Show.due(activity.start)) \(Show.clock(activity.start))\(activity.duration > 0 ? " · " + Show.time(activity.duration) : "")", tint: Module.athlete.tint) { Image(systemName: "chevron.right").foregroundStyle(MosColor.secondary) } }
        }
        .buttonStyle(.plain)
    }
    static func icon(_ k: String) -> String {
        ["run": "figure.run", "hud": "speedometer", "track": "map", "strength": "dumbbell.fill", "reps": "figure.strengthtraining.traditional", "jump": "arrow.up.to.line", "cognitive": "brain", "transit": "bus.fill", "level": "waveform", "posture": "figure.cooldown"][k] ?? "circle.fill"
    }
}

struct ActivityDetail: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var found: [Activity]
    @State private var points: [GeoPoint] = []
    @State private var confirm = false

    init(id: UUID) { _found = Query(filter: #Predicate<Activity> { $0.id == id }) }

    var body: some View {
        Screen(title: found.first?.title ?? "Eintrag") {
            if let a = found.first {
                Text("\(Show.date(a.start)), \(Show.clock(a.start)) Uhr").font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                if points.count > 1 {
                    LineMap(points: points)
                    ElevationProfile(points: Self.profile(points), axis: "Meter")
                }
                if let d = a.load(Tracker.Detail.self) {
                    Card {
                        StatGrid(stats: [Stat("Distanz", Show.metres(d.stats.distance)), Stat("Zeit", Show.time(a.duration)), Stat("Pace", GeoMath.paceText(d.stats.distance > 0 ? a.duration / d.stats.distance * 1000 : nil)),
                                          Stat("Top", Show.speed(d.stats.top)), Stat("Aufstieg", "\(Show.int(d.stats.ascent)) m"), Stat("Abstieg", "\(Show.int(d.stats.descent)) m")])
                        if d.rejected > 0 { Hint("\(d.rejected) ungenaue GPS-Punkte wurden nicht gewertet.") }
                    }
                    if !d.splits.isEmpty { SplitsCard(splits: d.splits) }
                }
                if let s = a.load([StrengthSet].self), !s.isEmpty { StrengthSets(sets: s) }
                if !a.note.isEmpty { Card { Text(a.note).font(MosFont.of(16)) } }
                if points.count > 1 {
                    ExportButton("Als GPX exportieren") {
                        let u = Files.temporary("\(a.title).gpx")
                        try GPXFile(name: a.title, points: points).data().write(to: u, options: .atomic)
                        return u
                    }
                    ExportButton("Als CSV exportieren") { try Files.write(GPXFile.csv(points), as: "\(a.title).csv") }
                }
                Button("Eintrag löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            } else { EmptyNote(icon: "questionmark", title: "Nicht mehr vorhanden", text: "Dieser Eintrag wurde gelöscht.") }
        }
        .task { points = Files.track(found.first?.track) }
        .confirmationDialog("Eintrag endgültig löschen?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                guard let a = found.first else { return }
                Files.delete(a.track)
                context.delete(a)
                try? context.save()
                dismiss()
            }
        }
    }

    static func profile(_ p: [GeoPoint]) -> [(Double, Double)] {
        var d = 0.0, last: GeoPoint?, out: [(Double, Double)] = []
        for x in p {
            if let l = last { d += GeoMath.distance(l, x) }
            last = x
            if let a = x.alt { out.append((d, a)) }
        }
        return out
    }
}

// MARK: plan

/// Flexible week. It looks at what was really done and never pushes after hard days.
struct RunPlanView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Activity.start, order: .reverse) private var all: [Activity]
    @AppStorage("runsPerWeek") private var perWeek = 2
    @State private var added = false

    private struct Unit: Identifiable { var id: Int; var title: String; var text: String }
    private var longest: Double { all.filter { $0.kind == "run" && $0.start > Date().addingTimeInterval(-42 * 86400) }.map(\.distance).max() ?? 0 }
    private var units: [Unit] {
        let long = max(longest * 1.1, 2000)     // at most ten percent more
        let l = [Unit(id: 0, title: "Lockerer Lauf", text: "\(Show.km(max(long * 0.6, 1500))) so, dass du noch reden kannst."),
                 Unit(id: 1, title: "Längerer Lauf", text: "\(Show.km(long)) ruhig. Gehpausen sind in Ordnung."),
                 Unit(id: 2, title: "Intervalle", text: "Aufwärmen, 6-mal 60 Sekunden zügig mit 90 Sekunden Pause, auslaufen."),
                 Unit(id: 3, title: "Sehr lockerer Lauf", text: "20 Minuten ohne Uhr.")]
        return Array(l.prefix(perWeek))
    }
    private var hard: Int { all.filter { ["run", "strength", "jump", "reps"].contains($0.kind) && $0.start > Date().addingTimeInterval(-3 * 86400) }.reduce(into: Set<Date>()) { $0.insert(Calendar.current.startOfDay(for: $1.start)) }.count }

    var body: some View {
        Screen(title: "Laufplan") {
            Card {
                Stepper("\(perWeek) Läufe pro Woche", value: $perWeek, in: 1...4).font(MosFont.of(17))
                Text(longest == 0 ? "Noch kein Lauf in den letzten sechs Wochen. Der Plan beginnt vorsichtig." : "Längster Lauf in sechs Wochen: \(Show.km(longest))").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            }
            if hard >= 3 { Card { Label("Du warst drei Tage hintereinander aktiv. Heute ist ein guter Ruhetag.", systemImage: "bed.double.fill").font(MosFont.of(16, .medium)) } }
            ForEach(units) { u in Card { Text(u.title).font(MosFont.of(18, .semibold)); Text(u.text).font(MosFont.of(16)) } }
            Button(added ? "Als Aufgaben gespeichert" : "Diese Woche als Aufgaben übernehmen") {
                let c = Calendar.current
                for (i, u) in units.enumerated() {
                    let t = Item(.task, title: u.title, text: u.text, due: c.date(byAdding: .day, value: 1 + i * 2, to: c.startOfDay(for: Date())))
                    t["minutes"] = "40"
                    context.insert(t)
                }
                try? context.save()
                added = true
            }
            .buttonStyle(BigButtonStyle(filled: true)).disabled(added)
            Hint("Der Plan ist eine einfache Regel, keine Trainingsberatung. Bei Schmerzen machst du Pause.")
        }
    }
}

// MARK: strength

struct StrengthSet: Codable, Identifiable, Equatable { var id = UUID(); var exercise: String; var reps: Int; var weight: Double; var done = Date() }

struct StrengthSets: View {
    var sets: [StrengthSet]
    var body: some View {
        ForEach(Dictionary(grouping: sets, by: \.exercise).sorted { $0.key < $1.key }, id: \.key) { e, s in
            Card {
                Text(e).font(MosFont.of(17, .semibold))
                Text(s.map { $0.weight > 0 ? "\($0.reps) × \(Show.decimal($0.weight)) kg" : "\($0.reps)" }.joined(separator: ", ")).font(MosFont.number(16))
            }
        }
    }
}

struct StrengthView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Activity> { $0.kind == "strength" }, sort: \Activity.start, order: .reverse) private var sessions: [Activity]
    @AppStorage("exercises") private var saved = "Liegestütze;Kniebeugen;Klimmzüge;Plank (Sekunden);Ausfallschritte;Rudern"
    @State private var exercise = "Liegestütze"
    @State private var new = ""
    @State private var reps = 10
    @State private var weight = 0.0
    @State private var sets: [StrengthSet] = []
    @State private var started: Date?
    @State private var rest = 90
    @State private var restEnd: Date?
    @State private var note = ""

    var body: some View {
        Screen(title: "Krafttraining") {
            Chips(options: saved.split(separator: ";").map(String.init), title: { $0 }, selection: $exercise)
            HStack {
                Field("Eigene Übung", text: $new)
                Button("Dazu") { saved += ";" + new.replacingOccurrences(of: ";", with: ","); exercise = new; new = "" }.buttonStyle(SmallButtonStyle()).disabled(new.isEmpty)
            }
            Card {
                Stepper("\(reps) Wiederholungen", value: $reps, in: 1...300).font(MosFont.number(20))
                Stepper(weight == 0 ? "Ohne Zusatzgewicht" : "\(Show.decimal(weight)) kg", value: $weight, in: 0...300, step: 1.25).font(MosFont.number(20))
                if let b = best { Text("Dein Rekord: \(b)").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
                Button("Satz speichern") { add() }.buttonStyle(BigButtonStyle(filled: true))
            }
            Card {
                Stepper("Pause \(rest) Sekunden", value: $rest, in: 15...300, step: 15).font(MosFont.of(16))
                if let restEnd {
                    TimelineView(.periodic(from: .now, by: 1)) { c in
                        let left = restEnd.timeIntervalSince(c.date)
                        Text(left > 0 ? "Noch \(Show.time(left))" : "Weiter geht's").font(MosFont.number(30)).foregroundStyle(MosColor.mint)
                    }
                }
            }
            if !sets.isEmpty {
                StrengthSets(sets: sets)
                Button("Letzten Satz entfernen") { sets.removeLast() }.buttonStyle(SmallButtonStyle())
                Field("Notiz zum Training", text: $note, lines: 4)
                Button("Training abschließen") { finish() }.buttonStyle(BigButtonStyle(filled: true))
            }
            if !sessions.isEmpty { SectionTitle("Verlauf"); ForEach(sessions.prefix(15)) { ActivityRow(activity: $0) } }
        }
    }

    private var best: String? {
        let all = sessions.flatMap { $0.load([StrengthSet].self) ?? [] }.filter { $0.exercise == exercise }
        guard let m = all.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) else { return nil }
        return m.weight > 0 ? "\(m.reps) × \(Show.decimal(m.weight)) kg" : "\(all.map(\.reps).max() ?? m.reps) Wiederholungen"
    }
    private func add() {
        started = started ?? Date()
        sets.append(StrengthSet(exercise: exercise, reps: reps, weight: weight))
        restEnd = Date().addingTimeInterval(Double(rest))
        Haptic.success()
        let end = restEnd
        Task {
            try? await Task.sleep(for: .seconds(rest))
            if restEnd == end, started != nil { suite.speaker.say("Pause vorbei.", .coaching, key: "rest") }
        }
    }
    private func finish() {
        let a = Activity(kind: "strength", title: "Kraft: \(sets.count) Sätze", start: started ?? Date(), duration: -(started ?? Date()).timeIntervalSinceNow, value: sets.map { Double($0.reps) * $0.weight }.reduce(0, +), count: sets.map(\.reps).reduce(0, +), note: note)
        a.store(sets)
        context.add(a)
        sets = []; started = nil; restEnd = nil; note = ""
        Haptic.success()
    }
}

// MARK: Pushscroll

/// Voluntary credits. The app never claims to lock other apps.
struct RepsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Activity.start, order: .reverse) private var all: [Activity]
    @State private var camera: RepCounter.Exercise?
    @State private var until: Date?
    @AppStorage("creditPerRep") private var perRep = 1.0
    @AppStorage("creditLimit") private var limit = 60
    @AppStorage("creditPaused") private var paused = false
    @AppStorage("repMission") private var mission = 20

    private var earned: [Activity] { all.filter { $0.kind == "reps" } }
    private var spent: [Activity] { all.filter { $0.kind == "redeem" } }
    private var credit: Int { earned.map { Int($0.value) }.reduce(0, +) - spent.map(\.count).reduce(0, +) }
    private var today: Int { earned.filter { Calendar.current.isDateInToday($0.start) }.map(\.count).reduce(0, +) }

    var body: some View {
        Screen(title: "Pushscroll") {
            Card {
                HStack {
                    Ring(progress: Double(today) / Double(max(mission, 1)), text: "\(today)/\(mission)")
                    VStack(alignment: .leading) {
                        Text("\(max(credit, 0)) Minuten").font(MosFont.number(32)).foregroundStyle(MosColor.mint)
                        Text("Guthaben, freiwillig").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    }
                }
            }
            ForEach(RepCounter.Exercise.allCases) { e in Button("\(e.title) mit Kamera zählen") { camera = e }.buttonStyle(BigButtonStyle(filled: e == .pushup)).disabled(paused) }
            if let until {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Card { Text(until > c.date ? "Eingelöst: noch \(Show.time(until.timeIntervalSince(c.date)))" : "Zeit ist um").font(MosFont.number(22)) }
                }
            }
            HStack { ForEach([10, 20, 30], id: \.self) { m in Button("\(m) min") { redeem(m) }.buttonStyle(SmallButtonStyle()).disabled(credit < m || paused) } }
            Card {
                Text("Regeln").font(MosFont.of(18, .semibold))
                Stepper("\(Show.decimal(perRep)) Minuten pro Wiederholung", value: $perRep, in: 0.5...5, step: 0.5)
                Stepper("Höchstens \(limit) Minuten am Tag", value: $limit, in: 10...180, step: 10)
                Stepper("Tagesmission \(mission)", value: $mission, in: 5...200, step: 5)
                Toggle("Pausieren (Ruhetag, krank, verletzt)", isOn: $paused)
            }
            .font(MosFont.of(16))
            Hint("iOS erlaubt einer privat installierten App nicht, andere Apps zu sperren. Das Guthaben ist eine Abmachung mit dir selbst.")
            SectionTitle("Verlauf")
            ForEach((earned + spent).sorted { $0.start > $1.start }.prefix(15)) { a in
                Text("\(Show.due(a.start)) \(Show.clock(a.start)): \(a.title)").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            }
        }
        .fullScreenCover(item: $camera) { e in
            RepCameraView(exercise: e) { r in
                guard r.count > 0 else { return }
                let before = earned.filter { Calendar.current.isDateInToday($0.start) }.map { Int($0.value) }.reduce(0, +)
                let c = CreditRule(minutesPerRep: perRep, dailyLimit: limit).credit(reps: r.count, earnedToday: before)
                let a = Activity(kind: "reps", title: "\(r.count) \(e.title), +\(c) min", value: Double(c), count: r.count, note: r.correction == 0 ? "" : "Von Hand korrigiert: \(r.correction)")
                context.add(a)
            }
        }
    }
    private func redeem(_ m: Int) {
        context.add(Activity(kind: "redeem", title: "\(m) Minuten eingelöst", count: m))
        until = max(until ?? Date(), Date()).addingTimeInterval(Double(m) * 60)
        if let until { Task { if await Notifier.allow() { Notifier.plan("credit", title: "Zeit ist um", text: "Deine eingelösten Minuten sind vorbei.", at: until) } } }
    }
}

// MARK: archive

struct SportArchiveView: View {
    @Query(sort: \Activity.start, order: .reverse) private var all: [Activity]
    @Query(sort: \Run.start, order: .reverse) private var ski: [Run]
    private static let kinds = ["run", "hud", "strength", "reps", "jump", "volleyball", "posture"]
    @State private var kind = "alle"

    private struct Week: Identifiable { var id: Date; var minutes: Double }
    private var list: [Activity] { all.filter { Self.kinds.contains($0.kind) && (kind == "alle" || $0.kind == kind) } }
    private var weeks: [Week] {
        let c = Calendar.current
        let g = Dictionary(grouping: list) { c.dateInterval(of: .weekOfYear, for: $0.start)?.start ?? $0.start }
        return (0..<10).compactMap { c.date(byAdding: .weekOfYear, value: -$0, to: c.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()) }.reversed().map { w in Week(id: w, minutes: (g[w] ?? []).map(\.duration).reduce(0, +) / 60) }
    }

    var body: some View {
        Screen(title: "Sportarchiv") {
            Chips(options: ["alle"] + Self.kinds, title: { ["alle": "Alle", "run": "Laufen", "hud": "Fahrten", "strength": "Kraft", "reps": "Pushscroll", "jump": "Sprung", "volleyball": "Volleyball", "posture": "Beweglichkeit"][$0] ?? $0 }, selection: $kind)
            Card {
                Text("Minuten pro Woche").font(MosFont.of(16, .semibold))
                Chart(weeks) { BarMark(x: .value("Woche", $0.id, unit: .weekOfYear), y: .value("Minuten", $0.minutes)).foregroundStyle(MosColor.mint).cornerRadius(4) }.frame(height: 150)
            }
            Card {
                StatGrid(stats: [Stat("Einheiten", "\(list.count)"), Stat("Zeit", Show.time(list.map(\.duration).reduce(0, +))), Stat("Laufkilometer", Show.km(all.filter { $0.kind == "run" }.map(\.distance).reduce(0, +))),
                                  Stat("Höchster Sprung", (all.filter { $0.kind == "jump" }.map(\.value).max()).map { "\(Show.int($0)) cm" } ?? "–"), Stat("Abfahrten", "\(ski.count)")], size: 20)
            }
            if list.isEmpty { EmptyNote(icon: "trophy", title: "Noch keine Einheit", text: "Läufe, Kraft, Sprünge und Übungen landen automatisch hier.") }
            ForEach(list.prefix(60)) { ActivityRow(activity: $0) }
            if !all.isEmpty {
                ExportButton("Archiv als CSV") {
                    var s = CSV.line(["Datum", "Art", "Titel", "Dauer_s", "Distanz_m", "Wert", "Anzahl", "Notiz"]) + "\n"
                    let f = ISO8601DateFormatter()
                    for a in list { s += CSV.line([f.string(from: a.start), a.kind, a.title, Show.int(a.duration), Show.int(a.distance), Show.decimal(a.value), "\(a.count)", a.note]) + "\n" }
                    return try Files.write(s, as: "Sportarchiv.csv")
                }
            }
        }
    }
}
