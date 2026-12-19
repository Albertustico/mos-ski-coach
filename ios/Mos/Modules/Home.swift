import Charts
import MosCore
import MosStore
import SwiftData
import SwiftUI

enum HomeCard: String, CaseIterable, Identifiable {
    case day, tasks, learning, sport, ski, finance, projects, documents, weekly, notices
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "Stundenplan und Termine"
        case .tasks: "Aufgaben"
        case .learning: "Lernen"
        case .sport: "Sport"
        case .ski: "Ski"
        case .finance: "Finanzen"
        case .projects: "Projekte"
        case .documents: "Dokumente"
        case .weekly: "Wochenziele"
        case .notices: "Hinweise"
        }
    }
}

struct HomeView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Query(sort: \LessonItem.start) private var lessons: [LessonItem]
    @Query(sort: \Item.created, order: .reverse) private var items: [Item]
    @Query(sort: \Activity.start, order: .reverse) private var activities: [Activity]
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @Query(sort: \Doc.created, order: .reverse) private var docs: [Doc]
    @Query private var cards: [Flashcard]
    @Query(sort: \Booking.date, order: .reverse) private var bookings: [Booking]
    @State private var customise = false

    private var order: [HomeCard] {
        let saved = router.cardOrder.compactMap(HomeCard.init)
        return (saved + HomeCard.allCases.filter { !saved.contains($0) }).filter { !router.hiddenCards.contains($0.rawValue) }
    }
    private func of(_ k: Kind) -> [Item] { items.filter { $0.kind == k.rawValue } }
    private var open: [Item] {
        items.filter { ($0.kind == Kind.task.rawValue || $0.kind == Kind.homework.rawValue) && !$0.done }.sorted { ($0.moment ?? .distantFuture) < ($1.moment ?? .distantFuture) }
    }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: "Guten Morgen"
        case 11..<17: "Hallo"
        case 17..<23: "Guten Abend"
        default: "Noch wach"
        }
    }

    var body: some View {
        Screen(title: greeting) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE"))))
                .font(MosFont.of(17)).foregroundStyle(MosColor.secondary)
            Button { router.switcher = true } label: {
                Label("Suchen in allen Sub-Apps", systemImage: "magnifyingglass").font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, 16)
                    .background(MosColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search")
            jarvis
            quick
            ForEach(order) { card($0) }
            Button("Startseite anpassen") { customise = true }.buttonStyle(SmallButtonStyle())
            Button("Einstellungen") { router.open("settings") }.buttonStyle(SmallButtonStyle())
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $customise) { CustomiseView() }
    }

    private var jarvis: some View {
        Card {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(MosColor.mint)
                Text("JARVIS").font(MosFont.of(17, .bold))
                Spacer()
                Menu {
                    ForEach(ContextKind.allCases) { c in Button(c.title) { suite.set(context: c) } }
                } label: { Label("Profil \(suite.context.title)", systemImage: "chevron.up.chevron.down").font(MosFont.of(14, .medium)).frame(minHeight: 44) }
            }
            Text(suite.briefing(evening: Calendar.current.component(.hour, from: Date()) >= 17)).font(MosFont.of(17))
            HStack {
                Button { suite.speaker.speaking ? suite.speaker.stop() : suite.brief() } label: {
                    Label(suite.speaker.speaking ? "Stopp" : "Vorlesen", systemImage: suite.speaker.speaking ? "stop.fill" : "play.fill")
                }
                .buttonStyle(SmallButtonStyle(filled: true)).disabled(suite.speaker.muted)
                Button { suite.speaker.muted.toggle() } label: { Image(systemName: suite.speaker.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                    .buttonStyle(SmallButtonStyle()).accessibilityLabel(suite.speaker.muted ? "Ansagen einschalten" : "Ansagen stumm schalten")
            }
        }
    }

    private var quick: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(router.favorites.compactMap(Feature.find)) { f in
                    Button { router.open(f.id) } label: {
                        VStack(spacing: 8) {
                            Image(systemName: f.icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(f.module.tint)
                            Text(f.title).font(MosFont.of(13, .medium)).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                        }
                        .frame(width: 104, height: 92)
                        .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func card(_ c: HomeCard) -> some View {
        switch c {
        case .day: day
        case .tasks: tasks
        case .learning:
            let due = cards.filter { $0.due <= Date() }.count
            link("cards", "Lernen", cards.isEmpty ? "Noch keine Lernkarten" : due == 0 ? "Heute ist alles wiederholt" : "\(due) Karten sind fällig", "rectangle.on.rectangle.angled", .academy)
        case .sport:
            let a = activities.first { ["run", "hud", "strength", "reps", "jump"].contains($0.kind) }
            link(a == nil ? "run" : "sportarchive", "Sport", a.map { "Zuletzt: \($0.title), \(Show.ago($0.start))" } ?? "Noch kein Training aufgezeichnet", "figure.run", .athlete)
        case .ski:
            link("skihistory", "Ski", runs.first.map { "Letzte Abfahrt \(Show.date($0.start)): \($0.msi.map { "MSI \($0)" } ?? "\(Show.int($0.descent)) Höhenmeter")" } ?? "Noch keine Abfahrt", "mountain.2.fill", .alpine)
        case .finance: finance
        case .projects:
            let r = of(.report).first
            link("projects", "Projekte", r.map { "\($0["project"]): \($0.title)" } ?? "\(of(.idea).filter { !$0.done }.count) offene Ideen", "lightbulb.fill", .operations)
        case .documents:
            if docs.isEmpty { link("documents", "Dokumente", "Scanne dein erstes Blatt", "folder.fill", .academy) } else {
                Card {
                    Text("Dokumente").font(MosFont.of(18, .semibold))
                    ForEach(docs.prefix(3)) { d in
                        Button { router.show(.doc(d.id)) } label: { Row(icon: "doc.text", title: d.title, detail: Show.ago(d.created), tint: Module.academy.tint) }.buttonStyle(.plain)
                    }
                }
            }
        case .weekly: weekly
        case .notices:
            if !suite.automationLog.isEmpty || !suite.speaker.log.isEmpty {
                Card {
                    Text("Letzte Hinweise").font(MosFont.of(18, .semibold))
                    ForEach(suite.speaker.log.suffix(3).reversed(), id: \.date) { l in Text("\(Show.clock(l.date)) · \(l.text)").font(MosFont.of(15)).foregroundStyle(MosColor.secondary).lineLimit(2) }
                }
            }
        }
    }

    private func link(_ id: String, _ title: String, _ text: String, _ icon: String, _ m: Module) -> some View {
        Button { router.open(id) } label: { Card { Row(icon: icon, title: title, detail: text, tint: m.tint) { Image(systemName: "chevron.right").foregroundStyle(MosColor.secondary) } } }.buttonStyle(.plain)
    }

    private var day: some View {
        let now = Date(), c = Calendar.current
        let table = Timetable(lessons.map(\.lesson), evenIsA: UserDefaults.standard.object(forKey: "evenIsA") as? Bool ?? true)
        let today = table.lessons(on: now, calendar: c)
        let current = table.current(at: now, calendar: c)
        let events = CalendarBridge.events(on: now)
        return Card {
            HStack {
                Text("Heute").font(MosFont.of(18, .semibold))
                Spacer()
                Button("Planen") { router.open("planner") }.buttonStyle(SmallButtonStyle())
            }
            if today.isEmpty && events.isEmpty {
                Text(lessons.isEmpty ? "Trage deinen Stundenplan ein, dann siehst du hier die Stunden des Tages." : "Heute steht nichts im Plan.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
                if lessons.isEmpty { Button("Stundenplan anlegen") { router.open("timetable") }.buttonStyle(SmallButtonStyle()) }
            }
            ForEach(today) { l in
                HStack {
                    Text(Show.minuteText(l.start)).font(MosFont.number(15)).frame(width: 54, alignment: .leading)
                    Text(l.subject).font(MosFont.of(16, l == current ? .bold : .regular))
                    Spacer()
                    Text(l.room).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }
                .foregroundStyle(l == current ? MosColor.mint : MosColor.text)
            }
            ForEach(Array(events.prefix(5).enumerated()), id: \.offset) { _, e in
                HStack {
                    Text(e.allDay ? "Tag" : Show.clock(e.start)).font(MosFont.number(15)).frame(width: 54, alignment: .leading)
                    Text(e.title).font(MosFont.of(16))
                }
            }
        }
    }

    private var tasks: some View {
        Card {
            HStack {
                Text("Aufgaben").font(MosFont.of(18, .semibold))
                Spacer()
                Button { router.open("homework") } label: { Label("Heft scannen", systemImage: "camera.fill") }.buttonStyle(SmallButtonStyle())
            }
            if open.isEmpty { Text("Alles erledigt.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
            ForEach(open.prefix(4)) { i in ItemRow(item: i, form: i.kind == Kind.homework.rawValue ? .homework : .task) { router.open(i.kind == Kind.homework.rawValue ? "homework" : "tasks") } }
            if open.count > 4 { Text("und \(open.count - 4) weitere").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
        }
    }

    private var finance: some View {
        let c = Calendar.current
        let month = bookings.filter { c.isDate($0.date, equalTo: Date(), toGranularity: .month) }
        let r = MonthReport(month.map { ($0.cents, $0.category) })
        return Button { router.open("report") } label: {
            Card {
                Row(icon: "chart.line.uptrend.xyaxis", title: "Finanzen", detail: month.isEmpty ? "Diesen Monat ist nichts gebucht" : "Dieser Monat", tint: Module.finance.tint)
                if !month.isEmpty { StatGrid(stats: [Stat("Einnahmen", Money.text(r.income)), Stat("Ausgaben", Money.text(r.expenses))], size: 20) }
                ForEach(of(.goal).filter { !$0.done }.prefix(2)) { g in
                    let p = Savings.plan(target: g.amount, saved: Int(g.number), due: g.due, now: Date())
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(g.title) · \(Int(p.progress * 100)) %").font(MosFont.of(14))
                        ProgressView(value: p.progress)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var weekly: some View {
        let g = of(.balance)
        return Button { router.open("balance") } label: {
            Card {
                Row(icon: "scalemass", title: "Wochenziele", detail: g.isEmpty ? "Setze dir ein Ziel, das gut tut" : "Diese Woche", tint: Module.life.tint)
                ForEach(g.prefix(3)) { i in
                    let n = BalanceView.count(i, activities)
                    Text("\(i.title): \(n) von \(Int(max(i.number, 1)))").font(MosFont.of(15))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct CustomiseView: View {
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var order: [HomeCard] = []
    @State private var hidden: Set<String> = []
    var body: some View {
        NavigationStack {
            List {
                Section("Karten: antippen zum Ein- und Ausblenden, ziehen zum Ordnen") {
                    ForEach(order) { c in
                        Button { if hidden.contains(c.rawValue) { hidden.remove(c.rawValue) } else { hidden.insert(c.rawValue) } } label: {
                            Label(c.title, systemImage: hidden.contains(c.rawValue) ? "eye.slash" : "eye").foregroundStyle(hidden.contains(c.rawValue) ? MosColor.secondary : MosColor.text)
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                }
                .listRowBackground(MosColor.card)
                Section("Schnellzugriff entfernen") {
                    ForEach(router.favorites.compactMap(Feature.find)) { f in Button { router.toggleFavorite(f.id) } label: { Label(f.title, systemImage: "star.slash") } }
                }
                .listRowBackground(MosColor.card)
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(MosColor.background)
            .navigationTitle("Startseite")
            .toolbar { Button("Fertig") { router.setCards(order: order.map(\.rawValue), hidden: hidden); dismiss() } }
        }
        .onAppear {
            let saved = router.cardOrder.compactMap(HomeCard.init)
            order = saved + HomeCard.allCases.filter { !saved.contains($0) }
            hidden = router.hiddenCards
        }
    }
}

// MARK: sub-app start page

/// One honest line from the stored data of a module.
struct ModuleLine: View {
    var module: Module
    @Environment(\.modelContext) private var context
    var body: some View {
        let s = ModuleStats.of(module, context)
        if !s.isEmpty { StatGrid(stats: Array(s.prefix(3)), size: 18) }
    }
}

@MainActor
enum ModuleStats {
    static func of(_ m: Module, _ c: ModelContext) -> [Stat] {
        let cal = Calendar.current, now = Date()
        func week(_ kinds: [String]) -> [Activity] { c.all(Activity.self).filter { kinds.contains($0.kind) && cal.isDate($0.start, equalTo: now, toGranularity: .weekOfYear) } }
        switch m {
        case .home: return []
        case .alpine:
            let r = c.all(Run.self)
            guard !r.isEmpty else { return [] }
            return [Stat("Abfahrten", "\(r.count)"), Stat("Höhenmeter", Show.int(r.map(\.descent).reduce(0, +))), Stat("Bester MSI", r.compactMap(\.msi).max().map(String.init) ?? "–"), Stat("Top", Show.speed(r.map(\.topSpeed).max() ?? 0))]
        case .athlete:
            let w = week(["run", "strength", "reps", "jump"])
            let runs = c.activities("run")
            guard !w.isEmpty || !runs.isEmpty else { return [] }
            return [Stat("Woche", "\(w.count) ×"), Stat("Laufen", Show.km(w.filter { $0.kind == "run" }.map(\.distance).reduce(0, +))), Stat("Längster Lauf", Show.km(runs.map(\.distance).max() ?? 0))]
        case .audio:
            let d = c.all(Doc.self).filter { $0.type == "audio" }
            return d.isEmpty ? [] : [Stat("Memos", "\(d.count)"), Stat("Messungen", "\(c.activities("level").count)")]
        case .academy:
            let h = c.items(.homework).filter { !$0.done }.count, k = c.all(Flashcard.self)
            return [Stat("Offen", "\(h)"), Stat("Karten fällig", "\(k.filter { $0.due <= now }.count)"), Stat("Dokumente", "\(c.all(Doc.self).count)")]
        case .finance:
            let r = MonthReport(c.all(Booking.self).filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }.map { ($0.cents, $0.category) })
            return [Stat("Ausgaben", Money.text(r.expenses)), Stat("Einnahmen", Money.text(r.income)), Stat("Sparziele", "\(c.items(.goal).filter { !$0.done }.count)")]
        case .explore:
            return [Stat("Haltestellen", "\(c.items(.stop).count)"), Stat("Orte", "\(c.items(.place).count)"), Stat("Strecken", "\(c.activities("track").count)")]
        case .life:
            let t = c.items(.task).filter { !$0.done }.count
            return [Stat("Aufgaben", "\(t)"), Stat("Produkte", "\(c.items(.product).count)"), Stat("Routinen", "\(c.items(.routine).count)")]
        case .shield: return [Stat("Kontakte", "\(c.items(.contact).count)")]
        case .cognitive:
            let w = week(["cognitive"])
            return w.isEmpty ? [] : [Stat("Woche", "\(w.count) Übungen")]
        case .legal:
            return [Stat("Verträge", "\(c.items(.contract).count)"), Stat("Fristen", "\(c.items(.deadline).filter { !$0.done }.count)"), Stat("Fragen", "\(c.items(.question).filter { !$0.done }.count)")]
        case .operations:
            return [Stat("Ideen", "\(c.items(.idea).filter { !$0.done }.count)"), Stat("Berichte", "\(c.items(.report).count)")]
        }
    }
}

struct ModuleView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    var module: Module

    private var commands: [String] {
        switch module {
        case .home: ["Was steht heute an?"]
        case .alpine: ["Starte Ski", "Wie schnell bin ich?"]
        case .athlete: ["Starte meinen Lauf", "Starte Ghost Runner"]
        case .audio: ["Öffne Sprachmemos"]
        case .academy: ["Was habe ich heute auf?", "Wann ist die nächste Arbeit?", "Lies mein Dokument vor"]
        case .finance: ["Wie viel habe ich heute ausgegeben?", "Wie steht es um meine Sparziele?"]
        case .explore: ["Aktiviere den Haltestellen-Wecker"]
        case .life: ["Was steht heute an?"]
        case .shield: ["Öffne Tresor"]
        case .cognitive: ["Öffne Reaktion"]
        case .legal: ["Öffne Fristen"]
        case .operations: ["Projektstatus"]
        }
    }

    var body: some View {
        let stats = ModuleStats.of(module, context)
        Screen(title: module.title) {
            Text(module.summary).font(MosFont.of(17)).foregroundStyle(MosColor.secondary)
            if !stats.isEmpty { Card { StatGrid(stats: stats) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                ForEach(module.features) { f in FeatureRow(feature: f) { router.show(.feature(f.id)) } }
            }
            SectionTitle("Frag JARVIS")
            ForEach(commands, id: \.self) { c in
                Button { suite.router.jarvis = true; suite.ask(c) } label: { Label(c, systemImage: "sparkles").frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(SmallButtonStyle())
            }
        }
        .tint(module.tint)
    }
}
