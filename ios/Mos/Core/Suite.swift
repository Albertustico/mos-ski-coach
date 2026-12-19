import CoreMotion
import Foundation
import MosCore
import MosFusion
import MosStore
import Observation
import SwiftData
import SwiftUI
import UIKit

enum SkiBriefing: String, CaseIterable { case off = "Stumm", short = "Kurz", detailed = "Ausführlich", technique = "Nur Technik", telemetry = "Nur Telemetrie" }

/// Connects all parts of the app. Views get it from the environment.
@MainActor
@Observable
final class Suite {
    let ski: AppModel
    let router = Router()
    let speaker = Speaker()
    let reader = Reader()
    let listener = Listener()
    let locator = Locator()
    let tracker: Tracker
    let transit: Transit
    let vault = Vault()
    let bridge = BridgeClient()
    private(set) var context: ContextKind
    private(set) var rules: [AutomationRuleSpec]
    private(set) var automationLog: [AutomationLogEntry] = []
    var chat: [ChatLine] = []
    var lastBriefing = ""

    struct ChatLine: Identifiable { let id = UUID(); var mine: Bool; var text: String; var date = Date() }

    @ObservationIgnored private var engine = AutomationEngine()
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var speeds = SpeedAnnouncer()
    @ObservationIgnored private var previousRun: RunSummary?
    var db: ModelContext { ski.store.context }

    init(ski: AppModel) {
        self.ski = ski
        tracker = Tracker(locator: locator, speaker: speaker)
        transit = Transit(locator: locator, speaker: speaker)
        let d = UserDefaults.standard
        context = d.string(forKey: "context").flatMap(ContextKind.init) ?? .home
        rules = d.data(forKey: "rules").flatMap { try? JSONDecoder().decode([AutomationRuleSpec].self, from: $0) } ?? Self.defaults
        speaker.coachSpeaks = { [weak ski] in ski?.coachSpeaking ?? false }
        speaker.onBegin = { [weak self] in self?.reader.hold(true) }
        speaker.onIdle = { [weak self] in self?.reader.hold(false) }
        speaker.minimum = context.minimumPriority
        reader.nextDocument = { [weak self] _ in self?.queuedDocs.first }
        ski.onRunSaved = { [weak self] s, n in self?.briefRun(s, n) }
        ski.onLive = { [weak self] l in self?.live(l) }
        ski.onSession = { [weak self] on in self?.fire(on ? .sessionStarted("ski") : .sessionFinished("ski")) }
        ski.onSensorLost = { [weak self] in self?.fire(.sensorLost) }
        tracker.onSession = { [weak self] on, a in
            guard let self else { return }
            if let a { self.db.add(a) }
            self.fire(on ? .sessionStarted("run") : .sessionFinished("run"))
        }
        transit.onSession = { [weak self] on in self?.fire(on ? .sessionStarted("bus") : .sessionFinished("bus")) }
        transit.onHistory = { [weak self] a in self?.db.add(a) }
        clock = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    var queuedDocs: [Doc] { db.all(Doc.self).filter { $0.queued != nil }.sorted { ($0.queued ?? 0) < ($1.queued ?? 0) } }

    // MARK: context and automation

    static let defaults: [AutomationRuleSpec] = [
        AutomationRuleSpec(name: "Ski-Modus beim Start einer Skiaufzeichnung", enabled: false, trigger: .sessionStarted("ski"), action: .switchTheme("alpine")),
        AutomationRuleSpec(name: "Profil Ski beim Start einer Skiaufzeichnung", enabled: false, trigger: .sessionStarted("ski"), action: .switchContext(.ski)),
        AutomationRuleSpec(name: "Morgenbriefing um 7:00", enabled: false, trigger: .time(minutes: 420, weekdays: [2, 3, 4, 5, 6]), action: .briefing),
        AutomationRuleSpec(name: "Abendbriefing um 20:00", enabled: false, trigger: .time(minutes: 1200, weekdays: []), action: .briefing),
        AutomationRuleSpec(name: "Hinweis auf Aufgaben, die bald fällig sind", enabled: false, trigger: .taskDue(hoursBefore: 24), action: .notify("Eine Aufgabe ist bald fällig."), cooldown: 43200),
        AutomationRuleSpec(name: "Hinweis bei verlorenem Skisensor", enabled: false, trigger: .sensorLost, action: .notify("Ein Skisensor ist nicht mehr verbunden."), cooldown: 300),
        AutomationRuleSpec(name: "Claude-Berichte ansagen", enabled: false, trigger: .projectReport, action: .say("Es gibt einen neuen Projektbericht."), cooldown: 60),
    ]

    func set(rules r: [AutomationRuleSpec]) {
        rules = r
        UserDefaults.standard.set(try? JSONEncoder().encode(r), forKey: "rules")
        // iOS does not wake the app for a clock time, so time rules also get a notification
        for rule in r {
            let id = "rule-" + rule.id.uuidString
            Notifier.cancel(id)
            if rule.enabled, case .time(let m, let days) = rule.trigger, days.isEmpty {
                Notifier.daily(id, title: "JARVIS", text: rule.name, minutes: m)
            }
        }
    }

    func set(context c: ContextKind) {
        guard c != context else { return }
        context = c
        UserDefaults.standard.set(c.rawValue, forKey: "context")
        speaker.minimum = c.minimumPriority
        fire(.context(c))
    }

    func fire(_ e: AutomationEventKind) {
        for a in engine.handle(e, rules: rules, now: Date(), calendar: .current) { perform(a) }
        automationLog = engine.log.reversed()
    }

    private func tick() {
        guard UIApplication.shared.applicationState == .active || ski.active || tracker.active || transit.active else { return }
        fire(.tick)
        for t in db.openTasks.prefix(20) {
            if let m = t.moment { fire(.taskDue(id: t.id.uuidString, hours: m.timeIntervalSinceNow / 3600)) }
        }
    }

    /// Only harmless actions exist here: nothing is paid, sent or deleted by a rule.
    private func perform(_ a: AutomationAction) {
        switch a {
        case .briefing: brief()
        case .say(let t): speaker.say(t, .important, key: t, cooldown: 30)
        case .switchContext(let c): set(context: c)
        case .switchTheme(let t): if let m = ThemeMode(rawValue: t) { ThemeStore.shared.mode = m }
        case .open(let id): router.open(id)
        case .notify(let t): Notifier.now(title: "MO'S", text: t)
        }
    }

    // MARK: briefings

    func brief(speak: Bool = true) {
        lastBriefing = briefing(evening: Calendar.current.component(.hour, from: Date()) >= 17)
        if speak { speaker.say(lastBriefing, .normal, key: "briefing") }
    }

    /// Only stored facts. A part without data is left out.
    func briefing(evening: Bool) -> String {
        let c = Calendar.current, now = Date()
        var s = [evening ? "Guten Abend." : "Hallo. Heute ist \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))))."]
        let day = evening ? c.date(byAdding: .day, value: 1, to: now) ?? now : now
        let lessons = db.timetable.lessons(on: day, calendar: c)
        if let f = lessons.first {
            s.append("\(evening ? "Morgen" : "Heute") \(lessons.count == 1 ? "hast du eine Stunde" : "hast du \(lessons.count) Stunden"), Beginn \(Show.minuteText(f.start)) Uhr mit \(f.subject).")
        }
        let open = db.openTasks
        let late = open.filter { ($0.due ?? .distantFuture) < c.startOfDay(for: now) }
        let soon = open.filter { $0.due.map { $0 >= c.startOfDay(for: now) && $0 < c.startOfDay(for: day).addingTimeInterval(86400) } ?? false }
        if evening {
            let done = (db.items(.homework) + db.items(.task)).filter { $0.doneAt.map(c.isDateInToday) ?? false }.count
            if done > 0 { s.append(done == 1 ? "Du hast heute eine Aufgabe erledigt." : "Du hast heute \(done) Aufgaben erledigt.") }
        }
        if !soon.isEmpty { s.append("Fällig: " + soon.prefix(speaker.settings.detailed ? 8 : 3).map { [$0["subject"], $0.title].filter { !$0.isEmpty }.joined(separator: ", ") }.joined(separator: "; ") + ".") }
        if !late.isEmpty { s.append(late.count == 1 ? "Eine Aufgabe ist überfällig." : "\(late.count) Aufgaben sind überfällig.") }
        if let e = db.items(.exam).filter({ !$0.done && ($0.due ?? .distantPast) >= c.startOfDay(for: now) }).min(by: { ($0.due ?? now) < ($1.due ?? now) }), let d = e.due {
            let n = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: d)).day ?? 0
            if n <= 14 { s.append("\(e.title) ist \(n == 0 ? "heute" : n == 1 ? "morgen" : "in \(n) Tagen").") }
        }
        for e in CalendarBridge.events(on: day).prefix(3) { s.append(e.allDay ? "Termin: \(e.title)." : "\(Show.clock(e.start)) Uhr: \(e.title).") }
        if s.count == 1 { s.append("Es ist nichts eingetragen.") }
        return s.joined(separator: " ")
    }

    private func briefRun(_ r: RunSummary, _ number: Int) {
        defer { previousRun = r }
        let mode = SkiBriefing(rawValue: UserDefaults.standard.string(forKey: "skiBriefing") ?? "") ?? .short
        lastBriefing = Self.text(r, previous: previousRun, mode: mode == .off ? .detailed : mode)
        if mode != .off { speaker.say(lastBriefing, .coaching, key: "run") }
    }

    static func text(_ r: RunSummary, previous: RunSummary?, mode: SkiBriefing) -> String {
        var s = ["Abfahrt abgeschlossen."]
        let t = Int(max(r.end - r.start, 0))
        if mode != .technique {
            s.append("\(t / 60) Minuten \(t % 60) Sekunden.")
            if r.descent >= 5 { s.append("\(Show.int(r.descent)) Höhenmeter.") }
            if mode != .short { s.append("\(Show.metres(r.distance)) Strecke.") }
        }
        if mode != .telemetry {
            // without boot sensors there are no turns, and nothing is said about technique
            if r.turnCount > 0 {
                s.append("\(r.turnCount) erkannte Schwünge.")
                if let p = previous, p.turnCount > 0, r.sub.rhythm > 0, p.sub.rhythm > 0, (r.phone == nil) == (p.phone == nil), abs(r.sub.rhythm - p.sub.rhythm) >= 5 {
                    s.append(r.sub.rhythm > p.sub.rhythm ? "Dein Rhythmus war gleichmäßiger als zuvor." : "Dein Rhythmus war unruhiger als zuvor.")
                }
                if mode != .short, r.phone == nil { s.append("Kantenwinkel im Mittel \(Show.int(r.medianEdge)) Grad.") }
            } else if mode == .technique { s.append("Ohne Sensoren am Schuh gibt es keine Technikwerte.") }
        }
        return s.joined(separator: " ")
    }

    private func live(_ l: LiveState) {
        guard ski.active, UserDefaults.standard.bool(forKey: "skiSpeed"), l.state == .run else { return }
        if let t = speeds.update(speed: l.speed, accuracy: 10, t: l.t) { speaker.say(t, .low, key: "speed", cooldown: 20, expires: 5) }
    }

    // MARK: JARVIS

    static let spokenModules: [String: String] = {
        var d: [String: String] = [:]
        for f in Feature.all { d[f.title] = f.id }
        for m in Module.allCases { d[m.title] = "module:" + m.rawValue }
        for (k, v) in ["Schule": "module:academy", "Finanzen": "module:finance", "Sport": "module:athlete", "Karte": "maps", "Bus": "transit",
                       "Vokabeln": "cards", "Browser": "browser", "Tresor": "vault", "Flugzeuge": "flights", "Radar": "flights"] { d[k] = v }
        return d
    }()

    func ask(_ text: String, speak: Bool = true) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        chat.append(ChatLine(mine: true, text: t))
        let themes = Dictionary(uniqueKeysWithValues: ThemeMode.allCases.map { ($0.title, $0.rawValue) })
        let a = answer(IntentParser.parse(t, modules: Self.spokenModules, themes: themes, now: Date(), calendar: .current))
        guard !a.text.isEmpty else { return }
        chat.append(ChatLine(mine: false, text: a.text))
        if speak, !a.silent { speaker.say(a.text, .important) }
    }

    private func answer(_ i: JarvisIntent) -> (text: String, silent: Bool) {
        let c = Calendar.current, now = Date()
        func list(_ a: [Item]) -> String {
            a.prefix(6).map { i in ([i["subject"], i.title].filter { !$0.isEmpty }.joined(separator: ": ")) + (i.due.map { ", bis " + Show.due($0, minutes: i.minutes) } ?? "") }.joined(separator: ". ")
        }
        switch i {
        case .startSki:
            if ski.active { return ("Die Skiaufzeichnung läuft schon.", false) }
            ski.toggleSession()
            router.open("ski")
            return ("Skiaufzeichnung gestartet.", false)
        case .stopSki:
            guard ski.active else { return ("Es läuft keine Skiaufzeichnung.", false) }
            ski.toggleSession()
            return ("Skiaufzeichnung beendet.", false)
        case .currentSpeed:
            if ski.active { return (Show.speed(ski.live.speed), false) }
            guard tracker.active, let p = locator.point, p.speed >= 0, -Date(timeIntervalSince1970: p.time).timeIntervalSinceNow < 10 else {
                return ("Gerade läuft keine Aufzeichnung mit GPS.", false)
            }
            return (Show.speed(p.speed), false)
        case .startRun(let ghost):
            if tracker.active { return ("Es läuft schon eine Aufzeichnung.", false) }
            router.open("run")
            let old = ghost ? db.activities("run").first(where: { $0.track != nil }) : nil
            tracker.start(.run, ghost: old.flatMap { Ghost(points: Files.track($0.track), name: Show.date($0.start)) })
            return (old == nil ? "Lauf gestartet." : "Lauf gestartet. Dein Ghost ist der Lauf vom \(Show.date(old?.start ?? now)).", false)
        case .stopRun:
            guard tracker.active else { return ("Es läuft kein Lauf.", false) }
            tracker.stop()
            return ("Lauf gespeichert.", false)
        case .readDocument:
            if reader.doc == nil, let d = queuedDocs.first ?? db.all(Doc.self).filter({ !$0.text.isEmpty }).max(by: { $0.created < $1.created }) { reader.open(d) } else { reader.play() }
            return reader.playing ? ("", true) : ("Es gibt kein Dokument mit Text. Scanne oder importiere zuerst eines.", false)
        case .stopSpeaking:
            speaker.stop(); reader.pause()
            return ("Ich bin still.", true)
        case .pauseReading: reader.pause(); return ("Pausiert.", true)
        case .continueReading: reader.play(); return ("", true)
        case .homework:
            let o = db.items(.homework).filter { !$0.done }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            return (o.isEmpty ? "Es sind keine Hausaufgaben eingetragen." : "\(o.count == 1 ? "Eine offene Hausaufgabe" : "\(o.count) offene Hausaufgaben"). \(list(o)).", false)
        case .today: return (briefing(evening: false), false)
        case .briefing: brief(speak: false); return (lastBriefing, false)
        case .timetable:
            let l = db.timetable.lessons(on: now, calendar: c)
            return (l.isEmpty ? "Für heute steht nichts im Stundenplan." : l.map { "\(Show.minuteText($0.start)) \($0.subject)\($0.room.isEmpty ? "" : ", Raum \($0.room)")" }.joined(separator: ". "), false)
        case .nextExam:
            let e = db.items(.exam).filter { !$0.done && ($0.due ?? .distantPast) >= c.startOfDay(for: now) }.min { ($0.due ?? now) < ($1.due ?? now) }
            return (e.map { "\($0.title): \(Show.due($0.due ?? now, minutes: $0.minutes))." } ?? "Es ist keine Prüfung eingetragen.", false)
        case .addTask(let t, let due):
            let i = Item(.task, title: t, due: due)
            db.add(i)
            Notifier.remind(i)
            return ("Aufgabe gespeichert: \(t)\(due.map { ", " + Show.due($0) } ?? "").", false)
        case .addBooking(let b):
            db.add(Booking(date: b.date, cents: b.cents, category: b.category, note: b.note, source: "Sprache"))
            let check = b.uncertain.isEmpty ? "" : " Bitte prüfe: \(b.uncertain.joined(separator: ", "))."
            return ("Gebucht: \(Money.text(b.cents)) für \(b.category).\(check)", !speaker.settings.speakFinance)
        case .balance:
            let a = db.items(.account)
            return (a.isEmpty ? "Es ist kein Kontostand eingetragen." : "Von Hand eingetragen: \(Money.text(a.map(\.amount).reduce(0, +))).", !speaker.settings.speakFinance)
        case .spentToday:
            let s = db.all(Booking.self).filter { c.isDateInToday($0.date) && $0.cents < 0 }.map(\.cents).reduce(0, +)
            return (s == 0 ? "Heute sind keine Ausgaben eingetragen." : "Heute eingetragen: \(Money.text(-s)).", !speaker.settings.speakFinance)
        case .savings:
            let g = db.items(.goal).filter { !$0.done }
            return (g.isEmpty ? "Es gibt kein Sparziel." : g.prefix(4).map { "\($0.title): \(Int(Savings.plan(target: $0.amount, saved: Int($0.number), due: $0.due, now: now).progress * 100)) Prozent" }.joined(separator: ". ") + ".", !speaker.settings.speakFinance)
        case .armStop(let name):
            let all = db.items(.stop)
            let hit = name.flatMap { n in all.first { Search.matches(n, $0.title) } } ?? (name == nil ? all.first { $0.favorite } ?? all.first : nil)
            guard let s = hit else { router.open("transit"); return ("Diese Haltestelle kenne ich nicht. Lege sie auf der Karte fest.", false) }
            transit.start([s])
            router.open("transit")
            return ("Wecker für \(s.title) ist aktiv.", false)
        case .disarmStop: transit.stop(); return ("Haltestellen-Wecker beendet.", false)
        case .saveIdea(let t):
            guard !t.isEmpty else { router.open("ideas"); return ("Sag oder tippe deine Idee.", false) }
            saveIdea(t)
            return ("Deine neue Idee wurde gespeichert.", false)
        case .dictation(let t):
            db.add(Item(.note, title: OrderQueue.title(from: t), text: t))
            return ("Notiert.", false)
        case .projectStatus:
            let r = db.items(.report)
            guard let last = r.first else { return ("Es liegt kein Projektbericht vor.", false) }
            return ("Letzter Bericht \(Show.ago(last.created)), \(last["project"]): \(last.title). Status \(last["status"]).", false)
        case .open(let id):
            if id.hasPrefix("module:"), let m = Module(rawValue: String(id.dropFirst(7))) { router.open(m); return ("\(m.title) ist offen.", true) }
            router.open(id)
            return ("\(Feature.find(id)?.title ?? id) ist offen.", true)
        case .theme(let t):
            if let m = ThemeMode(rawValue: t) { ThemeStore.shared.mode = m; return ("Design \(m.title).", true) }
            return ("Dieses Design gibt es nicht.", true)
        case .context(let k): set(context: k); return ("Profil \(k.title) ist aktiv.", false)
        case .search(let q):
            let n = find(q)
            return (n.isEmpty ? "Nichts gefunden zu \(q)." : "\(n.count) Treffer zu \(q): " + n.prefix(5).map(\.title).joined(separator: ", ") + ".", false)
        case .unknown(let t):
            let n = find(t)
            let found = n.isEmpty ? "" : " In deinen Daten passt dazu: " + n.prefix(3).map(\.title).joined(separator: ", ") + "."
            return ("Das habe ich nicht als Befehl erkannt.\(found) Sage zum Beispiel: Was habe ich heute auf?", false)
        }
    }

    func saveIdea(_ t: String, project: String = "", tags: String = "", priority: Int = 1) {
        let i = Item(.idea, title: OrderQueue.title(from: t), text: t)
        i["project"] = project.isEmpty ? UserDefaults.standard.string(forKey: "lastProject") ?? "" : project
        i.tags = tags
        i.priority = priority
        i["state"] = "lokal"
        db.add(i)
    }

    struct Hit: Identifiable { var id: String; var title: String; var detail: String; var icon: String; var route: Route? ; var feature: String? }
    /// Searches functions, entries and documents. The vault is never searched from outside.
    func find(_ q: String) -> [Hit] {
        guard !Search.fold(q).isEmpty else { return [] }
        var h: [Hit] = []
        for d in db.all(Doc.self) where Search.matches(q, d.title, d.tags, d.folder, d.text) {
            h.append(Hit(id: d.id.uuidString, title: d.title, detail: "Dokument", icon: "doc.text", route: .doc(d.id)))
        }
        for i in db.all(Item.self) where Search.matches(q, i.title, i.text, i.tags, i["subject"]) {
            guard let k = i.type else { continue }
            h.append(Hit(id: i.id.uuidString, title: i.title, detail: k.title, icon: "circle.grid.2x1", feature: Self.home(of: k)))
        }
        for a in db.all(Activity.self) where Search.matches(q, a.title, a.note) {
            h.append(Hit(id: a.id.uuidString, title: a.title, detail: Show.date(a.start), icon: "figure.run", route: .activity(a.id)))
        }
        return h
    }

    static func home(of k: Kind) -> String {
        switch k {
        case .task: "tasks"
        case .homework: "homework"
        case .exam: "exams"
        case .grade: "grades"
        case .goal: "goals"
        case .account: "accounts"
        case .recurring: "recurring"
        case .deal: "deals"
        case .coin, .share: "markets"
        case .place: "maps"
        case .stop: "transit"
        case .flight: "flights"
        case .contact: "contacts"
        case .clothing: "wardrobe"
        case .outfit: "outfits"
        case .care: "care"
        case .meal: "meals"
        case .product: "products"
        case .routine: "routines"
        case .balance: "balance"
        case .note: "notes"
        case .question: "questions"
        case .source: "knowledge"
        case .deadline: "deadlines"
        case .duty: "duties"
        case .talk: "talks"
        case .contract: "terms"
        case .idea: "ideas"
        case .project, .report: "projects"
        case .speech: "rhetoric"
        case .video: "jump"
        }
    }
}

// MARK: recording with GPS

/// Records runs, HUD trips and tracks. Goes on in the background while a session is active.
@MainActor
@Observable
final class Tracker {
    enum Mode: String { case run, hud, track
        var title: String { self == .run ? "Lauf" : self == .hud ? "Fahrt" : "Strecke" }
    }
    private(set) var mode = Mode.run
    private(set) var active = false
    private(set) var paused = false
    private(set) var autoPaused = false
    private(set) var stats = TrackStats()
    private(set) var points: [GeoPoint] = []
    private(set) var speeds: [Double] = []
    private(set) var splits: [Double] = []
    private(set) var rejected = 0
    private(set) var ghost: Ghost?
    private(set) var chase = 0.0            // head start against a pursuer, m
    private(set) var plan: IntervalPlan?
    private(set) var step = ""
    var autoPause = UserDefaults.standard.bool(forKey: "autoPause") { didSet { UserDefaults.standard.set(autoPause, forKey: "autoPause") } }
    /// Minutes between coaching messages, 0 = only kilometres
    var coaching = UserDefaults.standard.object(forKey: "coaching") as? Int ?? 5 { didSet { UserDefaults.standard.set(coaching, forKey: "coaching") } }
    @ObservationIgnored var onSession: (Bool, Activity?) -> Void = { _, _ in }
    @ObservationIgnored private var builder = TrackBuilder()
    @ObservationIgnored private var filter = GpsFilter()
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var running = 0.0
    @ObservationIgnored private var resumed: Date?
    @ObservationIgnored private var lastCoach = 0.0
    @ObservationIgnored private var still = 0.0
    @ObservationIgnored private var timer: Timer?
    private let locator: Locator
    private let speaker: Speaker

    init(locator: Locator, speaker: Speaker) { self.locator = locator; self.speaker = speaker }

    /// Time without pauses.
    var elapsed: Double { running + (resumed.map { -$0.timeIntervalSinceNow } ?? 0) }
    /// Distance to the ghost: positive = you are ahead. nil without ghost.
    var lead: (metres: Double, seconds: Double)? { ghost.map { let l = $0.lead(distance: stats.distance, time: elapsed); return (l.metres + chase, l.seconds) } }

    func start(_ m: Mode, ghost g: Ghost? = nil, chase c: Double = 0, plan p: IntervalPlan? = nil) {
        guard !active else { return }
        mode = m; ghost = g; chase = c; plan = p; step = ""
        stats = TrackStats(); points = []; speeds = []; splits = []; rejected = 0
        builder = TrackBuilder()
        filter = GpsFilter(maxSpeed: m == .run ? 12 : 90, maxAcceleration: m == .run ? 8 : 12)
        started = Date(); running = 0; resumed = Date(); lastCoach = 0; still = 0
        active = true; paused = false; autoPaused = false
        locator.start("tracker", background: true) { [weak self] in self?.add($0) }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.second() } }
        onSession(true, nil)
    }

    func pause() { guard active, !paused else { return }; running = elapsed; resumed = nil; paused = true }
    func resume() {
        guard active, paused else { return }
        paused = false; autoPaused = false; resumed = Date()
        builder.breakTrack()        // the way during the pause does not count
    }

    @discardableResult
    func stop() -> Activity? {
        guard active else { return nil }
        pause()
        active = false; paused = false
        timer?.invalidate()
        locator.stop("tracker")
        guard elapsed >= 5, points.count >= 2 else { onSession(false, nil); return nil }
        let a = Activity(kind: mode.rawValue, title: "\(mode.title) \(Show.metres(stats.distance))", start: started, duration: elapsed, distance: stats.distance,
                         value: stats.top, count: splits.count, note: ghost.map { "Vergleich: \($0.name)" } ?? "")
        a.track = Files.saveTrack(points)
        a.store(Detail(stats: stats, splits: splits, rejected: rejected))
        onSession(false, a)
        return a
    }
    struct Detail: Codable { var stats: TrackStats; var splits: [Double]; var rejected: Int }

    private func add(_ p: GeoPoint) {
        guard active else { return }
        if autoPause, mode == .run, p.speed >= 0, p.accuracy > 0, p.accuracy < 20 {
            if p.speed < 0.5 { still = still == 0 ? p.time : still } else { still = 0 }
            if !paused, still > 0, p.time - still > 8 { pause(); autoPaused = true }
            if autoPaused, p.speed > 1.2 { resume() }
        }
        guard !paused else { return }
        guard filter.check(p) == .accepted else { rejected += 1; return }
        builder.add(p)
        stats = builder.stats
        points.append(p)
        speeds.append(max(p.speed, 0))
        if speeds.count > 300 { speeds.removeFirst() }
        if mode == .run, Int(stats.distance / 1000) > splits.count { kilometre() }
    }

    private func kilometre() {
        splits = Splits.perKilometre(points)
        guard let s = splits.last else { return }
        var t = "Kilometer \(splits.count). \(Self.spoken(s)). Schnitt \(Self.spoken(elapsed / max(stats.distance / 1000, 0.001)))."
        if let l = lead { t += " " + Self.leadText(l.metres) }
        speaker.say(t, .coaching, key: "km", expires: 20)
        lastCoach = elapsed
    }

    private func second() {
        guard active, !paused, mode == .run else { return }
        if let p = plan {
            let now = p.step(at: elapsed)?.title ?? (elapsed > 0 ? "Plan beendet" : "")
            if now != step {
                step = now
                let length = p.step(at: elapsed).map { Int($0.end - $0.start) }
                speaker.say(now + (length.map { ", \($0) Sekunden." } ?? "."), .important, key: "interval", expires: 5)
            }
        }
        if coaching > 0, elapsed - lastCoach >= Double(coaching) * 60 {
            lastCoach = elapsed
            guard stats.distance > 50 else { return }
            speaker.say("\(Show.metres(stats.distance)). Schnitt \(Self.spoken(elapsed / (stats.distance / 1000))). " + (lead.map { Self.leadText($0.metres) } ?? ""), .coaching, key: "coach", expires: 20)
        }
    }

    static func leadText(_ m: Double) -> String {
        abs(m) < 10 ? "Du bist gleichauf." : m > 0 ? "Etwa \(Show.int(m)) Meter Vorsprung." : "Etwa \(Show.int(-m)) Meter Rückstand."
    }
    static func spoken(_ s: Double) -> String { let n = Int(s.rounded()); return n < 60 ? "\(n) Sekunden" : "\(n / 60) Minuten \(n % 60)" }
}

// MARK: bus stop alarm

@MainActor
@Observable
final class Transit {
    struct Log: Identifiable { let id = UUID(); var date = Date(); var text: String }
    private(set) var stops: [TransitAlarmLogic.Stop] = []
    private(set) var current = 0
    private(set) var active = false
    private(set) var distance: Double?
    private(set) var accuracy: Double?
    private(set) var ringing = false
    private(set) var log: [Log] = []
    @ObservationIgnored var onSession: (Bool) -> Void = { _ in }
    @ObservationIgnored var onHistory: (Activity) -> Void = { _ in }
    @ObservationIgnored private var logic: TransitAlarmLogic?
    @ObservationIgnored private var lastFix = Date()
    @ObservationIgnored private var warned = false
    @ObservationIgnored private var repeater: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Timer?
    private let locator: Locator
    private let speaker: Speaker

    init(locator: Locator, speaker: Speaker) {
        self.locator = locator; self.speaker = speaker
        locator.onRegion = { [weak self] _ in self?.region() }
    }
    var stop_: TransitAlarmLogic.Stop? { stops.indices.contains(current) ? stops[current] : nil }

    func start(_ items: [Item]) {
        let list = items.map { TransitAlarmLogic.Stop(name: $0.title, lat: Double($0["lat"]) ?? 0, lon: Double($0["lon"]) ?? 0, radius: max($0.number, 0) > 0 ? $0.number : 300) }
            .filter { $0.lat != 0 || $0.lon != 0 }
        guard !list.isEmpty else { return }
        if active { stop() }
        stops = list; current = 0; active = true; log = []; warned = false
        arm()
        Task { _ = await Notifier.allow() }
        locator.start("transit", background: true) { [weak self] in self?.add($0) }
        watchdog = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        onSession(true)
    }

    private func arm() {
        guard let s = stop_ else { return }
        logic = TransitAlarmLogic(stop: s)
        distance = nil
        lastFix = Date()
        locator.unwatch()
        locator.watch(id: "stop", lat: s.lat, lon: s.lon, radius: s.radius)
        note("Wecker aktiv: \(s.name), \(Show.int(s.radius)) m")
    }

    func stop() {
        guard active else { return }
        acknowledge()
        active = false
        watchdog?.invalidate()
        locator.stop("transit")
        locator.unwatch()
        onSession(false)
    }
    func rearm() { acknowledge(); logic?.rearm(); note("Wecker wieder scharf") }
    /// Next stop of the route.
    func next() { acknowledge(); if current + 1 < stops.count { current += 1; arm() } else { stop() } }
    func acknowledge() { ringing = false; repeater?.cancel(); repeater = nil }

    private func add(_ p: GeoPoint) {
        guard active, var l = logic, let s = stop_ else { return }
        let o = l.update(p)
        logic = l
        accuracy = p.accuracy
        if o != .poorSignal {
            lastFix = Date(); warned = false
            distance = GeoMath.distance(p.lat, p.lon, s.lat, s.lon)
        }
        if case .alarm(let d, let why) = o { ring(d, why) }
    }
    private func region() {
        guard active, var l = logic else { return }
        let o = l.regionEntered(distance: distance)
        logic = l
        if case .alarm(let d, let why) = o { ring(d, why) }
    }

    private func check() {
        guard active, !ringing, logic?.fired == false, -lastFix.timeIntervalSinceNow > 90, !warned else { return }
        warned = true
        note("Seit 90 Sekunden kein brauchbares GPS")
        speaker.say("Achtung, kein GPS. Der Haltestellen-Wecker ist gerade unsicher.", .alarm, key: "nogps", cooldown: 120)
        Notifier.now(title: "Haltestellen-Wecker", text: "Kein brauchbares GPS. Bitte selbst auf die Haltestelle achten.")
    }

    private func ring(_ d: Double, _ why: TransitAlarmLogic.Outcome.Reason) {
        guard let s = stop_ else { return }
        let text = TransitAlarmLogic.message(s.name, distance: d)
        note("Alarm bei \(Show.int(d)) m, Auslöser: \(why.rawValue), GPS ±\(Show.int(accuracy ?? 0)) m")
        ringing = true
        Notifier.now(title: "Aussteigen", text: text)
        let a = Activity(kind: "transit", title: s.name, distance: d, note: why.rawValue)
        a.value = accuracy ?? 0
        onHistory(a)
        repeater = Task { [weak self] in
            for _ in 0..<3 {
                guard let self, self.ringing, !Task.isCancelled else { return }
                self.speaker.say(text, .alarm)
                Haptic.warning()
                try? await Task.sleep(for: .seconds(9))
            }
        }
    }
    private func note(_ t: String) { log.insert(Log(text: t), at: 0); if log.count > 60 { log.removeLast() } }
}
