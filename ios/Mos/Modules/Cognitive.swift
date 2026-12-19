import AVFoundation
import Charts
import MosCore
import SwiftData
import SwiftUI

/// Result of one round. `value` is the main number, `better` says which direction is an improvement.
struct DrillResult: Codable { var mode: String; var right: Int; var wrong: Int; var level: Int; var unit: String; var lowerIsBetter: Bool; var times: [Double] = []; var mistakes: [String] = [] }

@MainActor
enum Drills {
    static func save(_ id: String, value: Double, seconds: Double, _ r: DrillResult, _ c: ModelContext) {
        let a = Activity(kind: "cognitive", title: id, start: Date().addingTimeInterval(-seconds), duration: seconds, value: value, count: r.right, note: r.mode)
        a.store(r)
        c.add(a)
        UserDefaults.standard.set(r.level, forKey: "level-\(id)-\(r.mode)")
    }
    static func level(_ id: String, _ mode: String, _ d: Int) -> Int { UserDefaults.standard.object(forKey: "level-\(id)-\(mode)") as? Int ?? d }
}

struct CognitiveScreen: View {
    var id: String
    var body: some View {
        switch id {
        case "reaction": ReactionView()
        case "aim": AimView()
        case "memory": MemoryView()
        case "attention": AttentionView()
        case "periphery": PeripheryView()
        case "math": MathView()
        case "rhythm": CoordinationView()
        case "reading": ReadingView()
        default: ShortTrainingView()
        }
    }
}

/// Progress of one exercise and mode: last results, best value, typical mistakes.
struct DrillHistory: View {
    @Query private var all: [Activity]
    var mode: String
    init(_ id: String, mode: String) {
        self.mode = mode
        _all = Query(filter: #Predicate<Activity> { $0.kind == "cognitive" && $0.title == id && $0.note == mode }, sort: \Activity.start)
    }
    var body: some View {
        let r = all.suffix(40).compactMap { a in a.load(DrillResult.self).map { (a, $0) } }
        if let last = r.last {
            let v = r.map(\.0.value), best = last.1.lowerIsBetter ? v.min() : v.max()
            Card {
                Text("Verlauf: \(mode)").font(MosFont.of(17, .semibold))
                StatGrid(stats: [Stat("Zuletzt", "\(Show.int(last.0.value)) \(last.1.unit)"), Stat("Bestwert", "\(Show.int(best ?? 0)) \(last.1.unit)"), Stat("Runden", "\(all.count)")], size: 20)
                if r.count > 1 {
                    Chart(Array(r.enumerated()), id: \.offset) { n, x in LineMark(x: .value("Runde", n + 1), y: .value(x.1.unit, x.0.value)).foregroundStyle(MosColor.mint); PointMark(x: .value("Runde", n + 1), y: .value(x.1.unit, x.0.value)).foregroundStyle(MosColor.mint) }.frame(height: 130).chartYScale(domain: .automatic(includesZero: false))
                }
                let m = Dictionary(grouping: r.suffix(10).flatMap(\.1.mistakes)) { $0 }.sorted { $0.value.count > $1.value.count }.prefix(4)
                if !m.isEmpty { Text("Häufige Fehler: \(m.map { "\($0.key) (\($0.value.count))" }.joined(separator: ", "))").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            }
        }
        Hint("Die Werte zeigen, wie gut du in genau dieser Übung bist. Sie sagen nichts über Intelligenz oder Gesundheit.")
    }
}

// MARK: reaction

struct ReactionView: View {
    enum Mode: String, CaseIterable { case see = "Sehen", choose = "Wählen", hear = "Hören" }
    @Environment(\.modelContext) private var context
    @State private var mode = Mode.see
    @State private var times: [Double] = []
    @State private var shown: Int?          // direction of the signal
    @State private var since = 0.0
    @State private var waiting = false
    @State private var text = ""
    @State private var task: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var held = false
    @State private var wrong = 0
    private let rounds = 8
    private var running: Bool { waiting || shown != nil }

    var body: some View {
        let s = ReactionSummary(times: times)
        Screen(title: "Reaktion") {
            if !running { Chips(options: Mode.allCases, title: { $0.rawValue }, selection: $mode) }
            pad
            if times.count >= rounds && !running {
                Card {
                    StatGrid(stats: [Stat("Median", s.median.map { "\(Show.int($0)) ms" } ?? "–"), Stat("Schnellste", s.best.map { "\(Show.int($0)) ms" } ?? "–"), Stat("Fehlstarts", "\(s.falseStarts)"), Stat("Verpasst", "\(s.misses)")], size: 22)
                    Chart(Array(s.valid.enumerated()), id: \.offset) { _, v in BarMark(x: .value("ms", (v / 25).rounded(.down) * 25, width: 14), y: .value("Anzahl", 1)).foregroundStyle(MosColor.mint) }.frame(height: 110)
                }
            }
            if !running { Button(times.isEmpty ? "Start, \(rounds) Versuche" : "Noch eine Runde") { begin() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill") }
            if mode == .hear && AudioHub.shared.headphones { ErrorNote(text: "Über \(AudioHub.shared.route) kommt der Ton verzögert an, bei Bluetooth oft über 100 ms. Vergleiche diese Werte nicht mit dem Lautsprecher.") }
            Hint("Display, Touch und Ton brauchen selbst Zeit, zusammen grob 30 bis 80 ms. Vergleiche nur Werte vom selben Gerät.")
            DrillHistory("reaction", mode: mode.rawValue)
        }
        .onDisappear(perform: stop)
    }
    @ViewBuilder private var pad: some View {
        if mode == .choose && running {
            HStack(spacing: 14) { ForEach(0..<2, id: \.self) { i in area(shown.map { $0 == i } == true ? MosColor.mint : MosColor.card, shown == i ? "Hier" : "").onTouch { hit(i) } } }.frame(height: 300)
        } else {
            area(shown != nil && mode != .hear ? MosColor.mint : MosColor.card, running ? (shown != nil && mode != .hear ? "Jetzt" : "Warte …") : text.isEmpty ? (mode == .hear ? "Tippe, sobald du den Ton hörst" : "Tippe, sobald die Fläche aufleuchtet") : text).onTouch { if running { hit(0) } }.frame(height: 300)
        }
    }
    private func area(_ c: Color, _ t: String) -> some View { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(c).overlay { Text(t).font(MosFont.of(22, .semibold)).foregroundStyle(c == MosColor.mint ? MosColor.background : MosColor.text).multilineTextAlignment(.center).padding() } }
    private func begin() {
        times = []; wrong = 0; text = ""
        if mode == .hear { player = Tone.player(1000, seconds: 0.25); do { try AudioHub.shared.acquire(.playback); held = true } catch { text = error.localizedDescription; return } }
        next()
    }
    private func next() {
        guard times.count < rounds else { finish(); return }
        waiting = true; shown = nil
        task = Task {
            try? await Task.sleep(for: .seconds(.random(in: 1.2...4)))
            if Task.isCancelled { return }
            waiting = false
            shown = mode == .choose ? .random(in: 0...1) : 0
            since = CACurrentMediaTime()
            if mode == .hear { player?.currentTime = 0; player?.play() }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { times.append(2000); text = "Verpasst"; next() }
        }
    }
    private func hit(_ i: Int) {
        let t = (CACurrentMediaTime() - since) * 1000
        task?.cancel()
        if waiting { times.append(-1); text = "Zu früh"; Haptic.warning() } else if let s = shown {
            if s == i { times.append(t); text = "\(Show.int(t)) ms" } else { wrong += 1; times.append(2000); Haptic.warning() }
        } else { return }
        next()
    }
    private func finish() {
        stop()
        let s = ReactionSummary(times: times)
        text = s.median.map { "Median \(Show.int($0)) ms" } ?? "Keine gültigen Versuche"
        guard let m = s.median else { return }
        Drills.save("reaction", value: m, seconds: Double(rounds) * 3, DrillResult(mode: mode.rawValue, right: s.valid.count, wrong: wrong, level: 1, unit: "ms", lowerIsBetter: true, times: s.valid, mistakes: Array(repeating: "Fehlstart", count: s.falseStarts)), context)
    }
    private func stop() { task?.cancel(); waiting = false; shown = nil; player?.stop(); if held { held = false; AudioHub.shared.release(.playback) } }
}

extension View {
    /// Reacts at touch down. A button would wait until the finger leaves the glass.
    func onTouch(_ f: @escaping () -> Void) -> some View { modifier(TouchDown(f: f)) }
}
private struct TouchDown: ViewModifier {
    var f: () -> Void
    @State private var down = false
    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down { down = true; f() } }.onEnded { _ in down = false })
            .accessibilityAddTraits(.isButton).accessibilityAction { f() }
    }
}

// MARK: aim

struct AimView: View {
    @Environment(\.modelContext) private var context
    @State private var moving = false
    @State private var level = 3
    @State private var length = 30
    @State private var end: Date?
    @State private var at = CGPoint(x: 0.5, y: 0.5)
    @State private var speed = CGVector.zero
    @State private var born = Date()
    @State private var hits = 0
    @State private var misses = 0
    @State private var times: [Double] = []
    @State private var off: [Double] = []
    private var mode: String { moving ? "Bewegt" : "Fest" }
    private var radius: CGFloat { [44, 38, 32, 27, 22, 18, 15][min(max(level, 1), 7) - 1] }

    var body: some View {
        Screen(title: "Touch-Aim") {
            if end == nil {
                Picker("Ziele", selection: $moving) { Text("Fest").tag(false); Text("Bewegt").tag(true) }.pickerStyle(.segmented)
                Stepper("Stufe \(level), Zielgröße \(Int(radius * 2)) Punkte", value: $level, in: 1...7).font(MosFont.of(16))
                Stepper("\(length) Sekunden", value: $length, in: 15...90, step: 15).font(MosFont.of(16))
                if hits + misses > 0 { Card { StatGrid(stats: [Stat("Treffer", "\(hits)"), Stat("Quote", "\(hits * 100 / max(hits + misses, 1)) %"), Stat("Zeit pro Ziel", times.isEmpty ? "–" : "\(Show.int(times.reduce(0, +) / Double(times.count))) ms"), Stat("Abweichung", off.isEmpty ? "–" : "\(Show.int(off.reduce(0, +) / Double(off.count))) pt")], size: 22) } }
                Button("Start") { begin() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                DrillHistory("aim", mode: mode)
            } else { field }
        }
        .scrollDisabled(end != nil)
        .onDisappear { end = nil }
    }
    private var field: some View {
        TimelineView(.animation) { tl in
            GeometryReader { g in
                let p = place(tl.date, g.size)
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(MosColor.card)
                    Circle().fill(MosColor.mint).overlay { Circle().fill(MosColor.background).padding(radius * 0.7) }.frame(width: radius * 2, height: radius * 2).position(p)
                    Text("\(max(Int((end ?? tl.date).timeIntervalSince(tl.date).rounded(.up)), 0))").font(MosFont.number(18)).position(x: 24, y: 20)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { v in
                    let now = Date(), q = place(now, g.size), d = hypot(v.location.x - q.x, v.location.y - q.y)
                    if d <= radius { hits += 1; times.append(now.timeIntervalSince(born) * 1000); off.append(d); Haptic.tap(); target() } else { misses += 1 }
                })
                .onChange(of: tl.date) { _, d in if let end, d >= end { finish() } }
            }
        }
        .frame(height: 480)
    }
    private func place(_ t: Date, _ s: CGSize) -> CGPoint {
        func fold(_ v: Double) -> Double { let m = abs(v).truncatingRemainder(dividingBy: 2); return m > 1 ? 2 - m : m }      // bounces at the edges
        let dt = moving ? t.timeIntervalSince(born) : 0
        return CGPoint(x: radius + fold(at.x + speed.dx * dt) * (s.width - 2 * radius), y: radius + fold(at.y + speed.dy * dt) * (s.height - 2 * radius))
    }
    private func target() {
        at = CGPoint(x: .random(in: 0...1), y: .random(in: 0...1))
        let a = Double.random(in: 0...(2 * .pi)), v = 0.15 + 0.06 * Double(level)
        speed = CGVector(dx: cos(a) * v, dy: sin(a) * v); born = Date()
    }
    private func begin() { hits = 0; misses = 0; times = []; off = []; target(); end = Date().addingTimeInterval(Double(length)) }
    private func finish() {
        end = nil
        let quote = Double(hits) / Double(max(hits + misses, 1))
        if quote > 0.9 { level = min(level + 1, 7) } else if quote < 0.6 { level = max(level - 1, 1) }
        Drills.save("aim", value: Double(hits) * 60 / Double(length), seconds: Double(length), DrillResult(mode: mode, right: hits, wrong: misses, level: level, unit: "Treffer/min", lowerIsBetter: false, times: times), context)
    }
}

// MARK: memory

struct MemoryView: View {
    enum Mode: String, CaseIterable { case digits = "Zahlen", pattern = "Muster", sequence = "Sequenz", pairs = "Wortpaare" }
    enum Step { case idle, show, ask, done }
    @Environment(\.modelContext) private var context
    @State private var mode = Mode.digits
    @State private var step = Step.idle
    @State private var level = AdaptiveLevel(level: 4, in: 2...12)
    @State private var round = 0
    @State private var right = 0
    @State private var digits: [Int] = []
    @State private var cells: [Int] = []
    @State private var input: [Int] = []
    @State private var lit: Int?
    @State private var entry = ""
    @State private var pairs: [(String, String)] = []
    @State private var options: [String] = []
    @State private var mistakes: [String] = []
    @State private var task: Task<Void, Never>?
    @State private var began = Date()
    @State private var feedback = ""
    private let rounds = 6
    static let words = ["Lampe", "Fluss", "Käse", "Wolke", "Gitarre", "Brücke", "Zebra", "Koffer", "Nebel", "Pinsel", "Turm", "Honig", "Segel", "Kreide", "Anker", "Feder", "Ofen", "Spiegel", "Garten", "Mantel", "Kiesel", "Trommel", "Fenster", "Pilz", "Leiter", "Kompass", "Zitrone", "Tunnel", "Decke", "Rakete"]

    var body: some View {
        Screen(title: "Gedächtnis") {
            switch step {
            case .idle, .done:
                Chips(options: Mode.allCases, title: { $0.rawValue }, selection: $mode).onChange(of: mode) { _, _ in step = .idle }
                if step == .done { Card { Text("\(right) von \(rounds) richtig, jetzt Stufe \(level.level)").font(MosFont.of(20, .semibold)) } }
                Button("Start, \(rounds) Runden") { level = AdaptiveLevel(level: Drills.level("memory", mode.rawValue, mode == .digits ? 5 : 4), in: 2...12); round = 0; right = 0; mistakes = []; began = Date(); next() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                DrillHistory("memory", mode: mode.rawValue)
            case .show:
                head
                switch mode {
                case .digits: Text(digits.map(String.init).joined(separator: " ")).font(MosFont.number(44)).minimumScaleFactor(0.4).lineLimit(1).frame(maxWidth: .infinity, minHeight: 260)
                case .pairs: Card { ForEach(pairs, id: \.0) { p in HStack { Text(p.0); Spacer(); Text(p.1) }.font(MosFont.of(20, .medium)) } }
                default: grid(show: true)
                }
            case .ask:
                head
                switch mode {
                case .digits:
                    Field("Zahlen eingeben", text: $entry, keyboard: .numberPad)
                    Button("Prüfen") { check(entry.filter(\.isNumber) == digits.map(String.init).joined(), "\(digits.count) Ziffern") }.buttonStyle(BigButtonStyle(filled: true))
                case .pairs:
                    if let p = pairs.first { Text("Was gehörte zu \(p.0)?").font(MosFont.of(24, .semibold)); ForEach(options, id: \.self) { o in Button(o) { check(o == p.1, p.0 + " " + p.1) }.buttonStyle(BigButtonStyle()) } }
                default: grid(show: false)
                }
            }
        }
        .onDisappear { task?.cancel(); step = .idle }
    }
    private var head: some View { HStack { Text("Runde \(round) von \(rounds)"); Spacer(); Text("Stufe \(level.level)") }.font(MosFont.of(16)).foregroundStyle(MosColor.secondary) }
    private var side: Int { level.level < 5 ? 3 : level.level < 9 ? 4 : 5 }
    private func grid(show: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 10), count: side), spacing: 10) {
            ForEach(0..<(side * side), id: \.self) { i in
                let on = show ? (mode == .pattern ? cells.contains(i) : lit == i) : input.contains(i)
                RoundedRectangle(cornerRadius: 14).fill(on ? MosColor.mint : MosColor.card).aspectRatio(1, contentMode: .fit).onTouch { if !show { tap(i) } }.accessibilityLabel("Feld \(i + 1)\(on ? ", leuchtet" : "")")
            }
        }
    }
    private func tap(_ i: Int) {
        if mode == .pattern {
            guard !input.contains(i) else { return }
            input.append(i)
            if !cells.contains(i) { check(false, "Muster mit \(cells.count)") } else if input.count == cells.count { check(true, "") }
        } else {
            let n = input.count
            guard n < cells.count else { return }
            input.append(i)
            if cells[n] != i { check(false, "Sequenz mit \(cells.count)") } else if input.count == cells.count { check(true, "") }
        }
    }
    private func next() {
        guard round < rounds else { finish(); return }
        round += 1; input = []; entry = ""; lit = nil; step = .show
        let n = level.level
        switch mode {
        case .digits: digits = (0..<n).map { _ in .random(in: 0...9) }
        case .pattern: cells = Array(Array(0..<(side * side)).shuffled().prefix(min(n, side * side / 2 + 1)))
        case .sequence: cells = (0..<n).map { _ in .random(in: 0..<(side * side)) }
        case .pairs:
            let w = Self.words.shuffled()
            pairs = (0..<max(n, 2)).map { (w[$0 * 2], w[$0 * 2 + 1]) }
        }
        task = Task {
            if mode == .sequence {
                for c in cells { lit = nil; try? await Task.sleep(for: .seconds(0.2)); lit = c; try? await Task.sleep(for: .seconds(0.55)); if Task.isCancelled { return } }
                lit = nil
            } else { try? await Task.sleep(for: .seconds(mode == .pairs ? 2.5 * Double(n) : mode == .digits ? 1 + 0.6 * Double(n) : 1.5)) }
            if Task.isCancelled { return }
            if mode == .pairs { pairs.shuffle(); options = ([pairs[0].1] + pairs.dropFirst().map(\.1).shuffled().prefix(3)).shuffled() }
            step = .ask
        }
    }
    private func check(_ ok: Bool, _ what: String) {
        level.answer(ok)
        if ok { right += 1; Haptic.success() } else { mistakes.append(what); Haptic.warning() }
        next()
    }
    private func finish() {
        step = .done
        Drills.save("memory", value: Double(level.level), seconds: -began.timeIntervalSinceNow, DrillResult(mode: mode.rawValue, right: right, wrong: rounds - right, level: level.level, unit: "Stufe", lowerIsBetter: false, mistakes: mistakes), context)
    }
}

// MARK: attention

struct AttentionView: View {
    enum Mode: String, CaseIterable { case search = "Symbolsuche", distract = "Ablenkung", change = "Regelwechsel" }
    @Environment(\.modelContext) private var context
    @State private var mode = Mode.search
    @State private var on = false
    @State private var level = AdaptiveLevel(level: 3, in: 1...8)
    @State private var round = 0
    @State private var right = 0
    @State private var times: [Double] = []
    @State private var mistakes: [String] = []
    @State private var since = Date()
    @State private var began = Date()
    @State private var symbols: [String] = []
    @State private var odd = 0
    @State private var arrows: [Bool] = []      // true = right
    @State private var number = 5
    @State private var rule = 0                 // 0 odd or even, 1 below or above five
    private let rounds = 15

    var body: some View {
        Screen(title: "Aufmerksamkeit") {
            if on { HStack { Text("\(round) von \(rounds)"); Spacer(); Text("Stufe \(level.level)") }.font(MosFont.of(16)); game } else {
                Chips(options: Mode.allCases, title: { $0.rawValue }, selection: $mode)
                Text(mode == .search ? "Finde das Symbol, das anders ist." : mode == .distract ? "Wohin zeigt der Pfeil in der Mitte? Ignoriere die anderen." : "Die Regel steht oben und wechselt. Antworte nach der aktuellen Regel.").font(MosFont.of(17))
                if round > 0 { Card { StatGrid(stats: [Stat("Richtig", "\(right)/\(rounds)"), Stat("Fehlerquote", "\((rounds - right) * 100 / rounds) %"), Stat("Zeit", times.isEmpty ? "–" : "\(Show.int(times.reduce(0, +) / Double(times.count))) ms")], size: 22) } }
                Button("Start") { level = AdaptiveLevel(level: Drills.level("attention", mode.rawValue, 3), in: 1...8); round = 0; right = 0; times = []; mistakes = []; began = Date(); on = true; next() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                DrillHistory("attention", mode: mode.rawValue)
            }
        }.onDisappear { on = false }
    }
    @ViewBuilder private var game: some View {
        switch mode {
        case .search:
            let n = min(3 + level.level / 2, 6)
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: n), spacing: 6) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { i, s in Image(systemName: s).font(.system(size: 26)).frame(maxWidth: .infinity, minHeight: 52).background(MosColor.card, in: RoundedRectangle(cornerRadius: 12)).onTouch { answer(i == odd, "Symbol") }.accessibilityLabel(s) }
            }
        case .distract:
            HStack(spacing: 10) { ForEach(Array(arrows.enumerated()), id: \.offset) { i, r in Image(systemName: r ? "arrow.right" : "arrow.left").font(.system(size: 34, weight: .bold)).foregroundStyle(MosColor.text) } }.frame(maxWidth: .infinity, minHeight: 200)
            HStack { Button("Links") { answer(!arrows[arrows.count / 2], kind) }.buttonStyle(BigButtonStyle(filled: true)); Button("Rechts") { answer(arrows[arrows.count / 2], kind) }.buttonStyle(BigButtonStyle(filled: true)) }
        case .change:
            Text(rule == 0 ? "Gerade oder ungerade?" : "Kleiner oder größer als 5?").font(MosFont.of(20, .semibold)).foregroundStyle(rule == 0 ? MosColor.mint : MosColor.violet)
            Text("\(number)").font(MosFont.number(110)).frame(maxWidth: .infinity, minHeight: 180)
            HStack {
                Button(rule == 0 ? "Gerade" : "Kleiner") { answer(rule == 0 ? number % 2 == 0 : number < 5, rule == 0 ? "Gerade/ungerade" : "Kleiner/größer") }.buttonStyle(BigButtonStyle(filled: true))
                Button(rule == 0 ? "Ungerade" : "Größer") { answer(rule == 0 ? number % 2 != 0 : number > 5, rule == 0 ? "Gerade/ungerade" : "Kleiner/größer") }.buttonStyle(BigButtonStyle(filled: true))
            }
        }
    }
    private var kind: String { Set(arrows).count == 1 ? "Ohne Ablenkung" : "Mit Ablenkung" }
    private func next() {
        guard round < rounds else { finish(); return }
        round += 1
        switch mode {
        case .search:
            let sets = [("circle", "square"), ("star", "star.fill"), ("arrow.up", "arrow.down"), ("b.circle", "d.circle"), ("6.circle", "9.circle"), ("moon", "moon.fill"), ("arrow.clockwise", "arrow.counterclockwise"), ("c.circle", "g.circle")]
            let p = sets[.random(in: 0..<min(2 + level.level, sets.count))], n = min(3 + level.level / 2, 6)
            odd = .random(in: 0..<(n * n)); symbols = (0..<(n * n)).map { $0 == odd ? p.1 : p.0 }
        case .distract:
            let m = Bool.random(), same = Bool.random(), n = level.level < 4 ? 5 : level.level < 7 ? 7 : 9
            arrows = (0..<n).map { $0 == n / 2 ? m : same ? m : !m }
        case .change:
            number = [1, 2, 3, 4, 6, 7, 8, 9].randomElement() ?? 4
            if Double.random(in: 0...1) < 0.2 + 0.05 * Double(level.level) { rule = 1 - rule }
        }
        since = Date()
    }
    private func answer(_ ok: Bool, _ what: String) {
        times.append(-since.timeIntervalSinceNow * 1000)
        level.answer(ok)
        if ok { right += 1; Haptic.tap() } else { mistakes.append(what); Haptic.warning() }
        next()
    }
    private func finish() {
        on = false
        let t = times.sorted(), m = t.isEmpty ? 0 : t[t.count / 2]
        Drills.save("attention", value: m, seconds: -began.timeIntervalSinceNow, DrillResult(mode: mode.rawValue, right: right, wrong: rounds - right, level: level.level, unit: "ms", lowerIsBetter: true, times: times, mistakes: mistakes), context)
    }
}

// MARK: periphery

struct PeripheryView: View {
    enum Mode: String, CaseIterable { case edge = "Rand", jump = "Blickwechsel" }
    @Environment(\.modelContext) private var context
    @State private var mode = Mode.edge
    @State private var on = false
    @State private var level = 3
    @State private var spot: CGPoint?
    @State private var digit = 0
    @State private var since = 0.0
    @State private var zones: [String: [Double]] = [:]
    @State private var misses = 0
    @State private var early = 0
    @State private var task: Task<Void, Never>?
    private let rounds = 16

    var body: some View {
        Screen(title: "Peripherie") {
            if on {
                GeometryReader { g in
                    ZStack {
                        RoundedRectangle(cornerRadius: 24).fill(MosColor.card)
                        if mode == .edge { Image(systemName: "plus").font(.system(size: 30, weight: .bold)) }
                        if let s = spot { if mode == .edge { Circle().fill(MosColor.mint).frame(width: 34 - 3 * CGFloat(level), height: 34 - 3 * CGFloat(level)).position(x: 24 + s.x * (g.size.width - 48), y: 24 + s.y * (g.size.height - 48)) } else { Text("\(digit)").font(MosFont.number(26)).position(x: 24 + s.x * (g.size.width - 48), y: 24 + s.y * (g.size.height - 48)) } }
                    }.onTouch { if mode == .edge { tap() } }
                }.frame(height: 440)
                if mode == .jump { HStack { Button("Gerade") { pick(true) }.buttonStyle(BigButtonStyle(filled: true)); Button("Ungerade") { pick(false) }.buttonStyle(BigButtonStyle(filled: true)) } }
            } else {
                Chips(options: Mode.allCases, title: { $0.rawValue }, selection: $mode)
                Text(mode == .edge ? "Schaue fest auf das Kreuz. Tippe irgendwo, sobald am Rand ein Punkt erscheint." : "Springe mit dem Blick zur Zahl: gerade oder ungerade?").font(MosFont.of(17))
                Stepper("Stufe \(level)", value: $level, in: 1...7).font(MosFont.of(16))
                if !zones.isEmpty { Card { Text("Nach Bereich").font(MosFont.of(17, .semibold)); StatGrid(stats: zones.sorted { $0.key < $1.key }.map { Stat($0.key, "\(Show.int($0.value.reduce(0, +) / Double($0.value.count))) ms") }, size: 20); Text("Verpasst oder falsch: \(misses), zu früh: \(early)").font(MosFont.of(14)) } }
                Button("Start") { zones = [:]; misses = 0; early = 0; on = true; run() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                Hint("Das ist eine Übung auf einem kleinen Bildschirm, keine Messung deines Gesichtsfelds. Bei Problemen mit dem Sehen geh zur Augenärztin oder zum Augenarzt.")
                DrillHistory("periphery", mode: mode.rawValue)
            }
        }.onDisappear { task?.cancel(); on = false; spot = nil }
    }
    private func run() {
        task = Task {
            for _ in 0..<rounds {
                try? await Task.sleep(for: .seconds(.random(in: 0.9...2.2)))
                if Task.isCancelled { return }
                let left = Bool.random()
                spot = CGPoint(x: left ? .random(in: 0...0.12) : .random(in: 0.88...1), y: .random(in: 0...1)); digit = .random(in: 1...9); since = CACurrentMediaTime()
                let wait = mode == .jump ? 2.0 : 1.5 - 0.12 * Double(level), n = spot
                while spot == n, CACurrentMediaTime() - since < wait { try? await Task.sleep(for: .milliseconds(15)); if Task.isCancelled { return } }
                if spot != nil { spot = nil; misses += 1 }
            }
            finish()
        }
    }
    private func tap() { if spot != nil { hit() } else { early += 1 } }
    private func pick(_ even: Bool) { guard spot != nil else { return }; if (digit % 2 == 0) == even { hit() } else { misses += 1; spot = nil; Haptic.warning() } }
    private func hit() { guard let s = spot else { return }; zones["\(s.y < 0.5 ? "Oben" : "Unten") \(s.x < 0.5 ? "links" : "rechts")", default: []].append((CACurrentMediaTime() - since) * 1000); spot = nil; Haptic.tap() }
    private func finish() {
        on = false
        let t = zones.values.flatMap { $0 }.sorted()
        guard !t.isEmpty else { return }
        if misses == 0 { level = min(level + 1, 7) } else if misses > 5 { level = max(level - 1, 1) }
        Drills.save("periphery", value: t[t.count / 2], seconds: Double(rounds) * 2, DrillResult(mode: mode.rawValue, right: t.count, wrong: misses, level: level, unit: "ms", lowerIsBetter: true, times: t), context)
    }
}

// MARK: mental arithmetic

struct MathView: View {
    @Environment(\.modelContext) private var context
    @State private var operation: MathTask.Operation?
    @State private var level = AdaptiveLevel(level: 2, in: 1...10)
    @State private var task: MathTask?
    @State private var entry = ""
    @State private var end: Date?
    @State private var since = Date()
    @State private var right = 0
    @State private var times: [Double] = []
    @State private var mistakes: [(String, String)] = []
    @State private var random = SystemRandomNumberGenerator()
    @AppStorage("mathLength") private var length = 60
    private var mode: String { operation.map { "Nur \($0.rawValue)" } ?? "Gemischt" }

    var body: some View {
        Screen(title: "Kopfrechnen") {
            if let task, let end {
                TimelineView(.periodic(from: .now, by: 0.25)) { tl in
                    Text("\(max(Int(end.timeIntervalSince(tl.date).rounded(.up)), 0)) s · Stufe \(level.level) · \(right) richtig").font(MosFont.number(16)).onChange(of: tl.date) { _, d in if d >= end { finish() } }
                }
                Text(task.text).font(MosFont.number(54)).frame(maxWidth: .infinity, minHeight: 120)
                Text(entry.isEmpty ? "?" : entry).font(MosFont.number(44)).foregroundStyle(MosColor.mint).frame(maxWidth: .infinity)
                LazyVGrid(columns: Array(repeating: GridItem(), count: 3), spacing: 10) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "OK"], id: \.self) { k in Button(k) { press(k) }.buttonStyle(BigButtonStyle(filled: k == "OK")).accessibilityLabel(k == "⌫" ? "Löschen" : k) }
                }
            } else {
                Chips(options: [nil] + MathTask.Operation.allCases.map(Optional.some), title: { $0?.rawValue ?? "Gemischt" }, selection: $operation)
                Stepper("\(length) Sekunden", value: $length, in: 30...180, step: 30).font(MosFont.of(16))
                if !times.isEmpty { Card { StatGrid(stats: [Stat("Richtig", "\(right)"), Stat("Falsch", "\(mistakes.count)"), Stat("Pro Aufgabe", "\(Show.decimal(times.reduce(0, +) / Double(times.count))) s")], size: 22); ForEach(Array(mistakes.enumerated()), id: \.offset) { _, m in Text("\(m.0), du: \(m.1)").font(MosFont.of(15)) } } }
                Button("Start") { level = AdaptiveLevel(level: Drills.level("math", mode, 2), in: 1...10); right = 0; times = []; mistakes = []; end = Date().addingTimeInterval(Double(length)); next() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                DrillHistory("math", mode: mode)
            }
        }.onDisappear { task = nil; end = nil }
    }
    private func next() { entry = ""; task = MathTask.make(operation ?? MathTask.Operation.allCases.randomElement() ?? .allCases[0], level: level.level, using: &random); since = Date() }
    private func press(_ k: String) {
        guard let t = task else { return }
        switch k {
        case "⌫": entry = String(entry.dropLast())
        case "OK":
            guard let v = Int(entry) else { return }
            times.append(-since.timeIntervalSinceNow)
            let ok = v == t.result
            level.answer(ok)
            if ok { right += 1; Haptic.tap() } else { mistakes.append(("\(t.text) = \(t.result)", entry)); Haptic.warning() }
            next()
        default: if entry.count < 7 { entry += k }
        }
    }
    private func finish() {
        guard end != nil else { return }
        end = nil; task = nil
        guard !times.isEmpty else { return }
        Drills.save("math", value: Double(right) * 60 / Double(length), seconds: Double(length), DrillResult(mode: mode, right: right, wrong: mistakes.count, level: level.level, unit: "richtig/min", lowerIsBetter: false, times: times, mistakes: mistakes.map { String($0.0.split(separator: "=").first ?? "").trimmingCharacters(in: .whitespaces) }), context)
    }
}

// MARK: coordination

struct CoordinationView: View {
    enum Mode: String, CaseIterable { case rhythm = "Rhythmus", hands = "Zwei Hände", follow = "Verfolgen" }
    @Environment(\.modelContext) private var context
    @State private var mode = Mode.rhythm
    @State private var start: Double?
    @State private var bpm = 80.0
    @State private var errors: [Double] = []
    @State private var wrong = 0
    @State private var finger: CGPoint?
    @State private var inside = 0.0
    @State private var total = 0.0
    @State private var last = 0.0
    @State private var player: AVAudioPlayer?
    @State private var held = false
    @State private var task: Task<Void, Never>?
    private let length = 30.0
    private var beat: Double { 60 / bpm }

    var body: some View {
        Screen(title: "Koordination") {
            if start != nil { mode == .follow ? AnyView(follow) : AnyView(pads) } else {
                Chips(options: Mode.allCases, title: { $0.rawValue }, selection: $mode)
                Text(mode == .rhythm ? "Tippe im Takt des Tons, abwechselnd links und rechts." : mode == .hands ? "Links auf jeden Schlag, rechts nur auf jeden zweiten." : "Halte den Finger auf dem Ziel, während es wandert.").font(MosFont.of(17))
                if mode != .follow { Stepper("\(Show.int(bpm)) Schläge pro Minute", value: $bpm, in: 50...160, step: 5).font(MosFont.of(16)) }
                if mode == .follow ? total > 0 : !errors.isEmpty { Card { StatGrid(stats: result, size: 22) } }
                Button("Start, 30 Sekunden") { begin() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill")
                if mode != .follow && AudioHub.shared.headphones { Hint("Bei Bluetooth-Kopfhörern kommt der Ton später an. Deine Abweichung wirkt dann größer.") }
                DrillHistory("rhythm", mode: mode.rawValue)
            }
        }.scrollDisabled(start != nil).onDisappear(perform: stop)
    }
    private var result: [Stat] {
        if mode == .follow { return [Stat("Im Ziel", "\(Show.int(inside / max(total, 0.01) * 100)) %")] }
        let m = errors.map(abs).reduce(0, +) / Double(max(errors.count, 1)), d = errors.reduce(0, +) / Double(max(errors.count, 1))
        return [Stat("Abweichung", "\(Show.int(m)) ms"), Stat("Tendenz", abs(d) < 10 ? "genau" : d < 0 ? "zu früh" : "zu spät"), Stat("Fehler", "\(wrong)")]
    }
    private var pads: some View {
        HStack(spacing: 14) { ForEach(0..<2, id: \.self) { i in RoundedRectangle(cornerRadius: 28).fill(i == 0 ? MosColor.mint : MosColor.violet).overlay { Text(i == 0 ? "Links" : "Rechts").font(MosFont.of(22, .bold)).foregroundStyle(MosColor.background) }.onTouch { tap(i) } } }.frame(height: 420)
    }
    private var follow: some View {
        TimelineView(.animation) { _ in
            GeometryReader { g in
                let t = CACurrentMediaTime() - (start ?? 0), p = CGPoint(x: g.size.width * (0.5 + 0.38 * sin(t * 0.9)), y: g.size.height * (0.5 + 0.38 * sin(t * 1.37 + 1)))
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(MosColor.card)
                    Circle().fill(near(p) ? MosColor.mint : MosColor.warning).frame(width: 90, height: 90).position(p)
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { finger = $0.location }.onEnded { _ in finger = nil })
                .onChange(of: t) { _, n in let d = min(max(n - last, 0), 0.1); last = n; total += d; if near(p) { inside += d } }
            }
        }.frame(height: 460)
    }
    private func near(_ p: CGPoint) -> Bool { finger.map { hypot($0.x - p.x, $0.y - p.y) < 50 } ?? false }
    private func begin() {
        errors = []; wrong = 0; inside = 0; total = 0; last = 0; finger = nil
        if mode != .follow { player = Tone.player(1200, seconds: 0.05, volume: 0.5); do { try AudioHub.shared.acquire(.playback); held = true } catch { return } }
        let s = CACurrentMediaTime() + (mode == .follow ? 0 : 0.6)
        start = s
        task = Task {
            if mode != .follow { for n in 0..<Int(length / beat) { try? await Task.sleep(for: .seconds(max(s + Double(n) * beat - CACurrentMediaTime(), 0))); if Task.isCancelled { return }; player?.currentTime = 0; player?.play() } } else { try? await Task.sleep(for: .seconds(length)) }
            if !Task.isCancelled { finish() }
        }
    }
    private func tap(_ side: Int) {
        guard let start else { return }
        let x = (CACurrentMediaTime() - start) / beat, n = Int(x.rounded())
        guard n >= 0 else { return }
        let ok = mode == .rhythm ? n % 2 == side : side == 0 || n % 2 == 0
        if ok { errors.append((x - Double(n)) * beat * 1000) } else { wrong += 1; Haptic.warning() }
    }
    private func finish() {
        stop()
        if mode == .follow {
            Drills.save("rhythm", value: inside / max(total, 0.01) * 100, seconds: length, DrillResult(mode: mode.rawValue, right: 0, wrong: 0, level: 1, unit: "%", lowerIsBetter: false), context)
        } else if errors.count > 4 {
            Drills.save("rhythm", value: errors.map(abs).reduce(0, +) / Double(errors.count), seconds: length, DrillResult(mode: mode.rawValue, right: errors.count, wrong: wrong, level: 1, unit: "ms", lowerIsBetter: true, times: errors), context)
        }
    }
    private func stop() { task?.cancel(); start = nil; player?.stop(); if held { held = false; AudioHub.shared.release(.playback) } }
}

// MARK: language

struct ReadingView: View {
    struct Passage { var title, text: String; var questions: [(String, [String], Int)] }
    @Environment(\.modelContext) private var context
    @Environment(Router.self) private var router
    @State private var passage: Passage?
    @State private var since = Date()
    @State private var speed: Double?
    @State private var picked: [Int: Int] = [:]
    @State private var word: (String, [String], Int)?
    @State private var wordScore = (right: 0, all: 0)

    var body: some View {
        Screen(title: "Sprachtraining") {
            if let p = passage {
                if let speed {
                    Text("\(Show.int(speed)) Wörter pro Minute").font(MosFont.number(28))
                    ForEach(p.questions.indices, id: \.self) { i in
                        let q = p.questions[i]
                        Card {
                            Text(q.0).font(MosFont.of(17, .semibold))
                            ForEach(q.1.indices, id: \.self) { o in
                                Button { if picked[i] == nil { picked[i] = o; if picked.count == p.questions.count { finish(p) } } } label: { Label(q.1[o], systemImage: picked[i] == nil ? "circle" : o == q.2 ? "checkmark.circle.fill" : picked[i] == o ? "xmark.circle" : "circle").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }.buttonStyle(.plain)
                            }
                        }
                    }
                    if picked.count == p.questions.count { Button("Fertig") { passage = nil }.buttonStyle(BigButtonStyle(filled: true)) }
                } else {
                    Text(p.text).font(MosFont.of(19)).lineSpacing(6)
                    Button("Gelesen") { speed = Double(p.text.split(whereSeparator: \.isWhitespace).count) / max(-since.timeIntervalSinceNow / 60, 0.05); picked = [:] }.buttonStyle(BigButtonStyle(filled: true))
                }
            } else {
                SectionTitle("Lesetempo und Textverständnis")
                ForEach(Self.texts, id: \.title) { t in Button { passage = t; speed = nil; since = Date() } label: { Card { Row(icon: "text.book.closed", title: t.title, detail: "\(t.text.split(separator: " ").count) Wörter, \(t.questions.count) Fragen", tint: Module.cognitive.tint) { EmptyView() } } }.buttonStyle(.plain) }
                Hint("Die Zeit läuft, sobald du einen Text öffnest. Schnell zu lesen bringt nur etwas, wenn du die Fragen beantworten kannst.")
                SectionTitle("Wortschatz")
                Card {
                    if let w = word {
                        Text("Was bedeutet „\(w.0)“?").font(MosFont.of(18, .semibold))
                        ForEach(w.1.indices, id: \.self) { i in Button(w.1[i]) { wordScore.all += 1; if i == w.2 { wordScore.right += 1; Haptic.success() } else { Haptic.warning(); context.add(Flashcard(deck: "Wortschatz", front: w.0, back: w.1[w.2], language: "de-DE")) }; next() }.buttonStyle(BigButtonStyle()) }
                        Text("\(wordScore.right) von \(wordScore.all) richtig").font(MosFont.of(14))
                    } else { Button("Wörter üben") { wordScore = (0, 0); next() }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("start-drill") }
                    Hint("Falsche Wörter kommen in den Kartenstapel „Wortschatz“ und werden dort wiederholt.")
                }
                Button("Zu den Karteikarten") { router.open("cards") }.buttonStyle(SmallButtonStyle())
                DrillHistory("reading", mode: "Lesen")
            }
        }
        .onDisappear { if wordScore.all > 2 { Drills.save("reading", value: Double(wordScore.right * 100 / wordScore.all), seconds: Double(wordScore.all) * 6, DrillResult(mode: "Wortschatz", right: wordScore.right, wrong: wordScore.all - wordScore.right, level: 1, unit: "%", lowerIsBetter: false), context); wordScore = (0, 0) } }
    }
    private func next() {
        guard let w = Self.words.randomElement() else { return }
        let o = ([w.1] + Self.words.filter { $0.0 != w.0 }.shuffled().prefix(3).map(\.1)).shuffled()
        word = (w.0, o, o.firstIndex(of: w.1) ?? 0)
    }
    private func finish(_ p: Passage) {
        let r = p.questions.indices.filter { picked[$0] == p.questions[$0].2 }.count
        Drills.save("reading", value: speed ?? 0, seconds: -since.timeIntervalSinceNow, DrillResult(mode: "Lesen", right: r, wrong: p.questions.count - r, level: 1, unit: "Wörter/min", lowerIsBetter: false), context)
    }
    static let words = [("ambivalent", "zwiespältig"), ("pragmatisch", "auf das Nützliche gerichtet"), ("prägnant", "kurz und treffend"), ("obsolet", "überholt, nicht mehr nötig"), ("plausibel", "einleuchtend"), ("latent", "vorhanden, aber nicht sichtbar"), ("konträr", "gegensätzlich"), ("akribisch", "sehr sorgfältig"), ("eloquent", "redegewandt"), ("redundant", "mehrfach vorhanden, überflüssig"), ("lakonisch", "kurz und trocken im Ausdruck"), ("stringent", "streng logisch"), ("rudimentär", "nur in Ansätzen vorhanden"), ("suggerieren", "einen Eindruck nahelegen"), ("evident", "offensichtlich"), ("kohärent", "zusammenhängend"), ("subtil", "fein, schwer zu bemerken"), ("marginal", "nebensächlich, gering"), ("tangieren", "berühren, betreffen"), ("intuitiv", "aus dem Gefühl heraus")]
    static let texts = [
        Passage(title: "Warum Lawinen entstehen", text: "Schnee liegt selten als einheitliche Decke. Jeder Schneefall bildet eine eigene Schicht, und Wind, Sonne und Kälte verändern sie. Gefährlich wird es, wenn unter einer festen Schicht eine lockere liegt. Die obere Schicht haftet dann schlecht. Das Gewicht einer einzigen Person kann genügen, damit die schwache Schicht bricht. Der Bruch breitet sich in Sekunden über den Hang aus, und die ganze Tafel rutscht ab. Besonders häufig geschieht das an Hängen, die steiler als dreißig Grad sind, und an Stellen, an denen der Wind viel Schnee abgelagert hat. Der Lawinenlagebericht beschreibt deshalb nicht nur eine Stufe, sondern auch, in welcher Höhe und Richtung die Gefahr größer ist.",
                questions: [("Was ist die typische Ursache?", ["Eine feste Schicht auf einer lockeren", "Zu viel Sonne am Morgen", "Nur Neuschnee über zwei Meter"], 0), ("Ab welcher Neigung wird es häufiger gefährlich?", ["Zehn Grad", "Zwanzig Grad", "Dreißig Grad"], 2), ("Was enthält der Lagebericht?", ["Nur eine Zahl", "Stufe, Höhe und Richtung", "Die Öffnungszeiten der Lifte"], 1)]),
        Passage(title: "Wie ein Kompass funktioniert", text: "Im flüssigen äußeren Kern der Erde bewegt sich Eisen. Diese Bewegung erzeugt ein Magnetfeld, das bis weit in den Weltraum reicht. Eine Kompassnadel ist selbst ein kleiner Magnet und richtet sich nach diesem Feld aus. Sie zeigt aber nicht genau zum geografischen Nordpol, sondern zum magnetischen. Der Unterschied heißt Missweisung, und er ist an jedem Ort anders. Außerdem wandert der magnetische Pol jedes Jahr um viele Kilometer. Gute Wanderkarten geben die Missweisung deshalb mit einer Jahreszahl an. Metall, Magnete und Stromleitungen in der Nähe lenken die Nadel zusätzlich ab. Auch der Kompass im Handy misst nur dieses Feld und kann durch eine Hülle mit Magnet gestört werden.",
                questions: [("Was erzeugt das Magnetfeld?", ["Der Mond", "Bewegtes Eisen im äußeren Erdkern", "Das Eis am Nordpol"], 1), ("Was ist die Missweisung?", ["Ein Fehler der Karte", "Der Unterschied zwischen geografischem und magnetischem Norden", "Eine Störung durch Wolken"], 1), ("Warum steht auf Karten eine Jahreszahl dazu?", ["Weil der magnetische Pol wandert", "Weil Kompasse altern", "Weil Wege sich ändern"], 0)]),
        Passage(title: "Der Wert der Pause", text: "Wer lange lernt, hat oft das Gefühl, viel geschafft zu haben. Entscheidend ist aber, was am nächsten Tag noch da ist. Versuche zeigen seit über hundert Jahren, dass verteiltes Üben besser wirkt als eine lange Sitzung. Wer eine Stunde auf drei Tage aufteilt, behält meist mehr als jemand, der eine Stunde am Stück paukt. Ebenso hilft es, sich selbst abzufragen, statt den Text noch einmal zu lesen. Das Abrufen ist anstrengender, und gerade deshalb wirkt es. Pausen sind dabei keine verlorene Zeit. Am Ende eines Tages kommt noch der Schlaf dazu, in dem das Gehirn Gelerntes festigt. Eine Nacht durchzulernen ist darum selten eine gute Idee.",
                questions: [("Was wirkt besser?", ["Eine lange Sitzung", "Verteiltes Üben", "Lautes Lesen"], 1), ("Warum hilft Abfragen?", ["Weil das Abrufen anstrengender ist", "Weil es schneller geht", "Weil man weniger Text braucht"], 0), ("Welche Rolle spielt der Schlaf?", ["Keine", "Er festigt Gelerntes", "Er ersetzt das Üben"], 1)]),
    ]
}

// MARK: short training

struct ShortTrainingView: View {
    @Environment(Router.self) private var router
    @Query(filter: #Predicate<Activity> { $0.kind == "cognitive" }, sort: \Activity.start, order: .reverse) private var all: [Activity]
    @AppStorage("shortPlan") private var plan = "reaction,math,memory"
    @AppStorage("shortPerWeek") private var goal = 3
    static let drills = ["reaction", "aim", "memory", "attention", "periphery", "math", "rhythm", "reading"]
    var body: some View {
        let c = Calendar.current, picked = plan.split(separator: ",").map(String.init)
        let today = all.filter { c.isDateInToday($0.start) }, week = all.filter { c.isDate($0.start, equalTo: Date(), toGranularity: .weekOfYear) }
        let days = Set(week.map { c.startOfDay(for: $0.start) }).count
        Screen(title: "Kurztraining") {
            Card {
                HStack { Ring(progress: Double(days) / Double(max(goal, 1)), text: "\(days)/\(goal)", size: 84); VStack(alignment: .leading) { Text("Trainingstage diese Woche").font(MosFont.of(17, .semibold)); Text("Heute \(today.count) Übungen, \(Show.time(today.map(\.duration).reduce(0, +)))").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) } }
                Stepper("Ziel: \(goal) Tage", value: $goal, in: 1...7).font(MosFont.of(16))
            }
            SectionTitle("Deine drei Minuten")
            ForEach(picked, id: \.self) { id in
                if let f = Feature.find(id) {
                    let done = today.contains { $0.title == id }
                    Button { router.open(id) } label: { Card { Row(icon: f.icon, title: f.title, detail: done ? "Heute gemacht" : "Etwa eine Minute", tint: done ? MosColor.mint : Module.cognitive.tint) { Image(systemName: done ? "checkmark.circle.fill" : "play.fill") } } }.buttonStyle(.plain)
                }
            }
            if picked.allSatisfy({ id in today.contains { $0.title == id } }) && !picked.isEmpty { Text("Plan für heute erledigt. Mach eine Pause.").font(MosFont.of(17, .semibold)).foregroundStyle(MosColor.mint) }
            Button("Neu mischen") { plan = Self.drills.shuffled().prefix(3).joined(separator: ",") }.buttonStyle(SmallButtonStyle())
            SectionTitle("Eigene Auswahl")
            ForEach(Self.drills, id: \.self) { id in
                Toggle(Feature.find(id)?.title ?? id, isOn: Binding(get: { picked.contains(id) }, set: { on in plan = (on ? picked + [id] : picked.filter { $0 != id }).joined(separator: ",") })).font(MosFont.of(16))
            }
            if !week.isEmpty { SectionTitle("Diese Woche"); Card { Chart(week) { a in BarMark(x: .value("Tag", a.start, unit: .day), y: .value("Minuten", a.duration / 60)).foregroundStyle(by: .value("Übung", Feature.find(a.title)?.title ?? a.title)) }.frame(height: 170) } }
            Hint("Training verbessert vor allem die geübte Aufgabe. Ob es darüber hinaus hilft, ist wissenschaftlich nicht belegt.")
        }
    }
}
