import Charts
import MosCore
import SwiftData
import SwiftUI

struct BookingsView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(sort: \Booking.date, order: .reverse) private var all: [Booking]
    @State private var input = ""
    @State private var draft: ParsedBooking?
    @State private var edit: Booking?
    @State private var search = ""
    @State private var category = "Alle"
    @State private var problem: String?

    var body: some View {
        let l = all.filter { (category == "Alle" || $0.category == category) && Search.matches(search, $0.note, $0.category, $0.project) }
        Screen(title: "Buchungen") {
            HStack {
                Field("4,80 Euro für Essen ausgegeben", text: $input).onSubmit(parse)
                Button { input.isEmpty ? listen() : parse() } label: { Image(systemName: suite.listener.listening ? "stop.fill" : input.isEmpty ? "mic.fill" : "arrow.up") }.buttonStyle(SmallButtonStyle(filled: true)).accessibilityLabel(input.isEmpty ? "Buchung sprechen" : "Erkennen")
            }
            if let problem { ErrorNote(text: problem) }
            if let d = draft {
                Card {
                    Text(Money.text(d.cents)).font(MosFont.number(34)).foregroundStyle(d.cents < 0 ? MosColor.text : MosColor.mint)
                    Text("\(d.category), \(Show.due(d.date))").font(MosFont.of(16))
                    if !d.uncertain.isEmpty { Label("Bitte prüfen: \(d.uncertain.joined(separator: ", "))", systemImage: "questionmark.circle").font(MosFont.of(14)).foregroundStyle(MosColor.warning) }
                    HStack {
                        Button("Speichern") { context.add(Booking(date: d.date, cents: d.cents, category: d.category, note: d.note, source: "Sprache")); draft = nil; Haptic.success() }.buttonStyle(SmallButtonStyle(filled: true))
                        Button("Anpassen") { edit = Booking(date: d.date, cents: d.cents, category: d.category, note: d.note); draft = nil }.buttonStyle(SmallButtonStyle())
                        Button("Verwerfen") { draft = nil }.buttonStyle(SmallButtonStyle())
                    }
                }
            }
            Button("Buchung von Hand") { edit = Booking(date: Date(), cents: 0, category: "Essen", note: "") }.buttonStyle(BigButtonStyle()).accessibilityIdentifier("add-booking")
            Field("Suchen", text: $search)
            Chips(options: ["Alle"] + BookingParser.categories, title: { $0 }, selection: $category)
            if l.isEmpty { EmptyNote(icon: "eurosign.circle", title: "Keine Buchungen", text: "Tippe oder sage zum Beispiel: Ich habe 4,80 Euro für Essen ausgegeben.") }
            ForEach(l.prefix(200)) { b in
                Button { edit = b } label: {
                    Card { Row(icon: b.cents < 0 ? "arrow.up.right" : "arrow.down.left", title: b.note.isEmpty ? b.category : b.note, detail: "\(Show.due(b.date)) · \(b.category)\(b.project.isEmpty ? "" : " · \(b.project)")", tint: b.cents < 0 ? MosColor.secondary : MosColor.mint) { Text(Money.text(b.cents)).font(MosFont.number(17)) } }
                }.buttonStyle(.plain)
            }
            if !all.isEmpty { ExportButton("Buchungen als CSV") { try Files.write(CSV.line(["Datum", "Betrag", "Kategorie", "Notiz", "Projekt", "Quelle"]) + "\n" + l.map { b in CSV.line([String(ISO8601DateFormatter().string(from: b.date).prefix(10)), String(format: "%.2f", locale: Locale(identifier: "de_DE"), Double(b.cents) / 100), b.category, b.note, b.project, b.source]) }.joined(separator: "\n"), as: "Buchungen.csv") } }
        }
        .sheet(item: $edit) { BookingEditor(booking: $0) }
        .onDisappear { suite.listener.cancel() }
    }
    private func parse() {
        draft = BookingParser.parse(input, now: Date(), calendar: .current)
        problem = draft == nil ? "Kein Betrag erkannt. Nenne eine Zahl mit Euro." : nil
        if draft != nil { input = "" }
    }
    private func listen() { if suite.listener.listening { suite.listener.stop() } else { Task { await suite.listener.start { input = $0; parse() }; problem = suite.listener.problem } } }
}

struct BookingEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let booking: Booking
    @State private var amount = ""
    @State private var income = false
    @State private var category = ""
    @State private var note = ""
    @State private var project = ""
    @State private var date = Date()
    @State private var currency = "EUR"
    @State private var problem: String?
    var body: some View {
        Screen(title: "Buchung") {
            Picker("Art", selection: $income) { Text("Ausgabe").tag(false); Text("Einnahme").tag(true) }.pickerStyle(.segmented)
            Field("Betrag", text: $amount, keyboard: .decimalPad)
            Picker("Währung", selection: $currency) { ForEach(["EUR", "CHF", "USD", "GBP", "PLN", "CZK"], id: \.self) { Text($0) } }
            Chips(options: BookingParser.categories, title: { $0 }, selection: $category)
            Field("Notiz", text: $note)
            Field("Projekt, zum Beispiel Roblox", text: $project)
            DatePicker("Datum", selection: $date, displayedComponents: .date)
            if let problem { ErrorNote(text: problem) }
            Button("Speichern") { Task { await save() } }.buttonStyle(BigButtonStyle(filled: true))
            if booking.modelContext != nil { Button("Löschen", role: .destructive) { context.delete(booking); try? context.save(); dismiss() }.buttonStyle(BigButtonStyle()) }
            Button("Abbrechen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear {
            if booking.cents != 0 { amount = String(format: "%.2f", locale: Locale(identifier: "de_DE"), Double(abs(booking.cents)) / 100) }
            income = booking.cents > 0; category = booking.category; note = booking.note; project = booking.project; date = booking.date
        }
    }
    private func save() async {
        guard var c = MoneyText.parse(amount).map(abs), c > 0 else { problem = "Gib einen Betrag ein."; return }
        if currency != "EUR" {
            guard let r = await Rates.load().first(where: { $0.id.uppercased().contains(currency) }) else { problem = "Für \(currency) ist kein Kurs da. Trage den Betrag in Euro ein."; return }
            note += (note.isEmpty ? "" : ", ") + "\(amount) \(currency)"
            c = Int((Double(c) * r.price).rounded())
        }
        booking.cents = income ? c : -c; booking.category = category; booking.note = note; booking.project = project; booking.date = date
        if booking.modelContext == nil { context.insert(booking) }
        try? context.save(); dismiss()
    }
}

/// Euro value of one unit of the foreign currency, from the ECB rates.
enum Rates {
    static func load() async -> [Quote] {
        guard let u = URL(string: "https://api.frankfurter.dev/v1/latest?base=EUR"), let l = try? await Net.shared.get(u, cache: "frankfurter", maxAge: 43200) else { return [] }
        return MarketParser.frankfurter(l.data, calendar: .current)
    }
}

// MARK: import

struct BankImportView: View {
    @Environment(\.modelContext) private var context
    @Query private var all: [Booking]
    @Query(filter: #Predicate<Activity> { $0.kind == "import" }, sort: \Activity.start, order: .reverse) private var history: [Activity]
    @State private var pick = false
    @State private var table: [[String]] = []
    @State private var map = BankImport.Mapping()
    @State private var result: BankImport.Result?
    @State private var message: String?
    @State private var name = ""

    var body: some View {
        Screen(title: "CSV-Import") {
            Text("Exportiere deine Umsätze bei der Bank als CSV und wähle die Datei hier aus. MO'S greift nicht auf dein Konto zu.").font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
            Button("CSV-Datei wählen") { pick = true }.buttonStyle(BigButtonStyle(filled: table.isEmpty))
            if let message { Card { Text(message).font(MosFont.of(16, .medium)) } }
            if let head = table.first {
                Card {
                    Text("Spalten zuordnen").font(MosFont.of(18, .semibold))
                    column("Datum", \.date, head); column("Betrag", \.amount, head); column("Text", \.text, head); column("Kategorie", \.category, head)
                }
            }
            if let r = result {
                let new = r.rows.filter { !$0.duplicate }
                Card {
                    StatGrid(stats: [Stat("Neu", "\(new.count)"), Stat("Schon da", "\(r.rows.count - new.count)"), Stat("Fehler", "\(r.problems.count)")])
                    ForEach(Array(r.rows.prefix(8).enumerated()), id: \.offset) { _, x in
                        HStack { Text(Show.date(x.date)).font(MosFont.of(13)); Text(x.text).lineLimit(1).font(MosFont.of(14)); Spacer(); Text(Money.text(x.cents)).font(MosFont.number(14)) }.opacity(x.duplicate ? 0.4 : 1)
                    }
                    ForEach(Array(r.problems.prefix(5).enumerated()), id: \.offset) { _, p in Text("Zeile \(p.line): \(p.reason)").font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
                }
                Button("\(new.count) Buchungen übernehmen") { take(new) }.buttonStyle(BigButtonStyle(filled: true)).disabled(new.isEmpty)
            }
            if !history.isEmpty { SectionTitle("Frühere Importe"); ForEach(history.prefix(10)) { h in HStack { VStack(alignment: .leading) { Text(h.title).font(MosFont.of(15)); Text(Show.date(h.start)).font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }; Spacer(); Button("Zurücknehmen") { undo(h) }.buttonStyle(SmallButtonStyle()) } } }
        }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.commaSeparatedText, .plainText]) { r in
            do {
                let u = try r.get()
                table = CSV.parse(try ImportFile.text(u)).filter { $0.contains { !$0.isEmpty } }
                // some banks write account data above the table
                if let h = table.firstIndex(where: { BankImport.suggest(header: $0).complete }) { table.removeFirst(h) }
                name = u.lastPathComponent
                map = BankImport.suggest(header: table.first ?? [])
                message = nil; preview()
            } catch { message = "Die Datei ließ sich nicht lesen." }
        }
    }
    private func column(_ t: String, _ k: WritableKeyPath<BankImport.Mapping, Int?>, _ head: [String]) -> some View {
        Picker(t, selection: Binding(get: { map[keyPath: k] ?? -1 }, set: { map[keyPath: k] = $0 < 0 ? nil : $0; preview() })) { Text("keine").tag(-1); ForEach(Array(head.enumerated()), id: \.offset) { Text($0.element.isEmpty ? "Spalte \($0.offset + 1)" : $0.element).tag($0.offset) } }.font(MosFont.of(16))
    }
    private func preview() {
        guard map.complete else { result = nil; return }
        var known: [String: Int] = [:]
        for b in all { known[BankImport.key(b.date, b.cents, b.note, .current), default: 0] += 1 }
        result = BankImport.run(table, mapping: map, known: known, calendar: .current)
    }
    private func take(_ rows: [BankImport.Row]) {
        let id = UUID().uuidString
        for r in rows { context.insert(Booking(date: r.date, cents: r.cents, category: r.category, note: r.text, source: "Import " + id)) }
        context.insert(Activity(kind: "import", title: "\(name): \(rows.count) Buchungen", count: rows.count, note: id))
        try? context.save()
        message = "\(rows.count) Buchungen übernommen."; table = []; result = nil
    }
    private func undo(_ h: Activity) {
        for b in all where b.source == "Import " + h.note { context.delete(b) }
        context.delete(h); try? context.save(); message = "Import zurückgenommen."
    }
}

// MARK: overview

struct FinanceReportView: View {
    @Environment(Suite.self) private var suite
    @Query(sort: \Booking.date) private var all: [Booking]
    @Query(filter: #Predicate<Activity> { $0.kind == "balance" }, sort: \Activity.start) private var balances: [Activity]
    @Query(filter: #Predicate<Item> { $0.kind == "account" }) private var accounts: [Item]
    @State private var month = Date()
    @State private var year = false
    @AppStorage("budgets") private var raw = ""

    private var budgets: [String: Int] { Dictionary(raw.split(separator: ";").compactMap { let p = $0.split(separator: "="); return p.count == 2 ? (String(p[0]), Int(p[1]) ?? 0) : nil }, uniquingKeysWith: { $1 }) }
    private struct Bar: Identifiable { var id: String { "\(month)-\(kind)" }; var month: Date; var kind: String; var euro: Double }

    var body: some View {
        let c = Calendar.current
        let l = all.filter { c.isDate($0.date, equalTo: month, toGranularity: year ? .year : .month) }
        let r = MonthReport(l.map { ($0.cents, $0.category) })
        Screen(title: "Übersicht") {
            Picker("Zeitraum", selection: $year) { Text("Monat").tag(false); Text("Jahr").tag(true) }.pickerStyle(.segmented)
            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Zurück")
                Text(month.formatted(year ? .dateTime.year() : .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE")))).font(MosFont.of(18, .semibold)).frame(maxWidth: .infinity)
                Button { step(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Weiter")
            }
            Card { StatGrid(stats: [Stat("Einnahmen", Money.text(r.income)), Stat("Ausgaben", Money.text(r.expenses)), Stat("Übrig", Money.text(r.income - r.expenses)), Stat("Sparquote", r.savingsRate.map { "\(Show.int($0 * 100)) %" } ?? "–")], size: 20) }
            if r.categories.isEmpty { EmptyNote(icon: "chart.pie", title: "Keine Daten", text: "In diesem Zeitraum ist nichts gebucht.") } else {
                Card {
                    Text("Ausgaben nach Kategorie").font(MosFont.of(17, .semibold))
                    ForEach(r.categories, id: \.name) { x in
                        let b = budgets[x.name] ?? 0
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(x.name); Spacer(); Text(Money.text(x.cents) + (b > 0 && !year ? " von \(Money.text(b))" : "")).font(MosFont.number(15)) }.font(MosFont.of(15))
                            ProgressView(value: min(Double(x.cents) / Double(max(b > 0 && !year ? b : r.categories.first?.cents ?? 1, 1)), 1)).tint(b > 0 && !year && x.cents > b ? MosColor.warning : MosColor.mint)
                        }
                    }
                }
            }
            Card {
                Text("Verlauf").font(MosFont.of(17, .semibold))
                let bars = (0..<6).reversed().flatMap { n -> [Bar] in
                    guard let m = c.date(byAdding: .month, value: -n, to: month) else { return [] }
                    let x = MonthReport(all.filter { c.isDate($0.date, equalTo: m, toGranularity: .month) }.map { ($0.cents, $0.category) })
                    return [Bar(month: m, kind: "Einnahmen", euro: Double(x.income) / 100), Bar(month: m, kind: "Ausgaben", euro: Double(x.expenses) / 100)]
                }
                Chart(bars) { BarMark(x: .value("Monat", $0.month, unit: .month), y: .value("Euro", $0.euro)).foregroundStyle(by: .value("Art", $0.kind)).position(by: .value("Art", $0.kind)) }
                    .chartForegroundStyleScale(["Einnahmen": MosColor.mint, "Ausgaben": MosColor.violet]).frame(height: 180)
            }
            if !accounts.isEmpty {
                Card {
                    Value(title: "Vermögen, von Hand gepflegt", value: Money.text(accounts.map(\.amount).reduce(0, +)), size: 28)
                    if balances.count > 1 { Chart(balances) { LineMark(x: .value("Tag", $0.start), y: .value("Euro", $0.value)).foregroundStyle(by: .value("Konto", $0.title)) }.frame(height: 150) }
                }
            }
            let p = Dictionary(grouping: l.filter { !$0.project.isEmpty }, by: \.project).sorted { $0.key < $1.key }
            if !p.isEmpty {
                Card { Text("Projekte").font(MosFont.of(17, .semibold)); ForEach(p, id: \.key) { k, v in HStack { Text(k); Spacer(); Text(Money.text(v.map(\.cents).reduce(0, +))).font(MosFont.number(16)) }.font(MosFont.of(16)) } }
            }
            Card {
                Text("Monatsbudgets").font(MosFont.of(17, .semibold))
                ForEach(["Essen", "Transport", "Freizeit", "Kleidung", "Technik"], id: \.self) { k in
                    Stepper("\(k): \((budgets[k] ?? 0) == 0 ? "ohne" : Money.text(budgets[k] ?? 0))", value: Binding(get: { budgets[k] ?? 0 }, set: { v in var b = budgets; b[k] = v; raw = b.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ";") }), in: 0...50000, step: 500).font(MosFont.of(15))
                }
            }
            Button("Zusammenfassung vorlesen") { suite.speaker.say("Einnahmen \(Money.text(r.income)), Ausgaben \(Money.text(r.expenses)).", .important) }.buttonStyle(SmallButtonStyle())
        }
    }
    private func step(_ n: Int) { month = Calendar.current.date(byAdding: year ? .year : .month, value: n, to: month) ?? month }
}

struct GoalsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "goal" }, sort: \Item.created) private var goals: [Item]
    @State private var edit: Item?
    @State private var amount: [UUID: String] = [:]
    var body: some View {
        Screen(title: "Sparziele") {
            Button("Neues Sparziel") { edit = Item(.goal, title: "") }.buttonStyle(BigButtonStyle(filled: true))
            if goals.isEmpty { EmptyNote(icon: "target", title: "Noch kein Ziel", text: "Lege fest, wofür du sparst. MO'S rechnet aus, wie viel pro Woche nötig ist.") }
            ForEach(goals) { g in
                let p = Savings.plan(target: g.amount, saved: Int(g.number), due: g.due, now: Date())
                Card {
                    Button { edit = g } label: {
                        HStack { Ring(progress: p.progress, text: "\(Int(p.progress * 100)) %"); VStack(alignment: .leading, spacing: 4) {
                            Text(g.title).font(MosFont.of(19, .semibold))
                            Text("\(Money.text(Int(g.number))) von \(Money.text(g.amount))").font(MosFont.number(15))
                            Text(p.remaining == 0 ? "Erreicht" : p.overdue ? "Das Datum ist vorbei, es fehlen \(Money.text(p.remaining))" : p.perWeek.map { "\(Money.text($0)) pro Woche nötig" } ?? "Noch \(Money.text(p.remaining))").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                        }; Spacer() }
                    }.buttonStyle(.plain)
                    HStack {
                        Field("Betrag", text: Binding(get: { amount[g.id] ?? "" }, set: { amount[g.id] = $0 }), keyboard: .decimalPad)
                        Button("Dazu") { change(g, 1) }.buttonStyle(SmallButtonStyle(filled: true))
                        Button("Weg") { change(g, -1) }.buttonStyle(SmallButtonStyle())
                    }
                }
            }
            Hint("MO'S führt nur Buch. Es wird kein Geld bewegt.")
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .goal) }
    }
    private func change(_ g: Item, _ s: Int) {
        guard let a = MoneyText.parse(amount[g.id] ?? "") else { return }
        g.number = max(g.number + Double(a * s), 0); amount[g.id] = ""
        if Int(g.number) >= g.amount { Haptic.success() }
        try? context.save()
    }
}

struct RecurringView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "recurring" }) private var items: [Item]
    @State private var message: String?
    private var due: [Item] { items.filter { ($0.due ?? .distantFuture) <= Date() } }
    var body: some View {
        let year = items.map { $0.amount * (["monatlich": 12, "wöchentlich": 52, "jährlich": 1][$0["rhythm"]] ?? 12) }.reduce(0, +)
        VStack(spacing: 0) {
            if !items.isEmpty {
                HStack { Value(title: "Pro Monat", value: Money.text(year / 12)); Value(title: "Pro Jahr", value: Money.text(year)) }.padding(16)
            }
            if !due.isEmpty { Button("\(due.count) fällige buchen") { book() }.buttonStyle(BigButtonStyle(filled: true)).padding(.horizontal, 16) }
            if let message { Text(message).font(MosFont.of(15)) }
            ItemList(form: .recurring)
        }.background(MosColor.background).foregroundStyle(MosColor.text)
    }
    private func book() {
        var n = 0
        for i in due {
            let unit: Calendar.Component = i["rhythm"] == "jährlich" ? .year : i["rhythm"] == "wöchentlich" ? .weekOfYear : .month
            while let d = i.due, d <= Date(), n < 200 { context.insert(Booking(date: d, cents: i.amount, category: i["category"].isEmpty ? "Sonstiges" : i["category"], note: i.title, source: "Wiederkehrend")); i.due = Calendar.current.date(byAdding: unit, value: 1, to: d); n += 1 }
        }
        try? context.save(); message = "\(n) Buchungen angelegt."
    }
}

// MARK: markets

struct MarketsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "coin" }, sort: \Item.created) private var coins: [Item]
    @Query(filter: #Predicate<Item> { $0.kind == "share" }, sort: \Item.created) private var shares: [Item]
    @State private var quotes: [Quote] = []
    @State private var rates: [Quote] = []
    @State private var fetched: Date?
    @State private var stale = false
    @State private var problem: String?
    @State private var new = ""
    @State private var chart: Item?
    @State private var pick: Item?
    @State private var importing = false
    @State private var compare = false
    static let popular = ["bitcoin": "Bitcoin", "ethereum": "Ethereum", "solana": "Solana", "ripple": "XRP", "cardano": "Cardano", "dogecoin": "Dogecoin"]

    var body: some View {
        Screen(title: "Märkte") {
            if let problem { ErrorNote(text: problem) }
            if let fetched { Text("Stand \(Show.clock(fetched)) Uhr\(stale ? ", veraltet" : "") · Daten bereitgestellt von CoinGecko").font(MosFont.of(13)).foregroundStyle(stale ? MosColor.warning : MosColor.secondary) }
            SectionTitle("Krypto")
            ForEach(coins) { i in
                let q = quotes.first { $0.id == i["id"] }
                Button { chart = i } label: { Card { Row(icon: "bitcoinsign.circle", title: i.title, detail: q?.change24h.map { String(format: "%+.1f %% in 24 Stunden", locale: Locale(identifier: "de_DE"), $0) } ?? "Kein Kurs geladen", tint: Module.finance.tint) { Text(q.map { Self.price($0.price) } ?? "–").font(MosFont.number(18)) } } }.buttonStyle(.plain)
            }
            Menu { ForEach(Self.popular.sorted { $0.value < $1.value }.filter { p in !coins.contains { $0["id"] == p.key } }, id: \.key) { p in Button(p.value) { let i = Item(.coin, title: p.value); i["id"] = p.key; context.add(i); Task { await load() } } } } label: { Label("Hinzufügen", systemImage: "plus") }.buttonStyle(SmallButtonStyle())
            SectionTitle("Aktien und ETFs")
            Hint("Es gibt keine kostenlose, offene Quelle für Aktienkurse ohne Konto. Trage Kurse selbst ein oder importiere eine CSV-Datei mit Datum und Kurs.")
            ForEach(shares) { i in
                let h = Self.history(i)
                Button { chart = i } label: { Card { Row(icon: "building.columns", title: i.title, detail: h.last.map { "Von Hand, \(Show.date($0.time))" } ?? "Noch kein Kurs", tint: Module.finance.tint) { Text(h.last.map { Self.price($0.price) } ?? "–").font(MosFont.number(18)) } } }.buttonStyle(.plain)
            }
            HStack { Field("Name der Aktie", text: $new); Button("Dazu") { context.add(Item(.share, title: new)); new = "" }.buttonStyle(SmallButtonStyle()).disabled(new.isEmpty) }
            if coins.count + shares.count > 1 { Button("Kursverläufe vergleichen") { compare = true }.buttonStyle(SmallButtonStyle()) }
            SectionTitle("Wechselkurse")
            if rates.isEmpty { Text("Keine Kurse geladen.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) } else {
                Card {
                    ForEach(rates.filter { r in ["USD", "CHF", "GBP", "PLN", "CZK", "JPY"].contains { r.id.uppercased().contains($0) } }) { r in HStack { Text(r.name); Spacer(); Text(String(format: "%.4f €", locale: Locale(identifier: "de_DE"), r.price)).font(MosFont.number(16)) }.font(MosFont.of(16)) }
                    if let t = rates.first?.time { Text("Referenzkurse der EZB vom \(Show.date(t)), über Frankfurter").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
                }
            }
            Hint("Nur zum Beobachten und Lernen. Keine Empfehlung und kein Handel.")
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $chart) { QuoteView(item: $0, quote: quotes.first { [i = $0] q in q.id == i["id"] }) }
        .sheet(isPresented: $compare) { CompareQuotes(items: coins + shares) }
    }

    static func price(_ p: Double) -> String { String(format: p < 1 ? "%.4f €" : "%.2f €", locale: Locale(identifier: "de_DE"), p) }
    static func history(_ i: Item) -> [MarketParser.PricePoint] { i["history"].data(using: .utf8).flatMap { try? JSONDecoder().decode([MarketParser.PricePoint].self, from: $0) } ?? [] }

    private func load() async {
        rates = await Rates.load()
        let ids = coins.map { $0["id"] }.filter { !$0.isEmpty }.sorted().joined(separator: ",")
        guard !ids.isEmpty, let u = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=\(ids)&vs_currencies=eur&include_24hr_change=true&include_last_updated_at=true") else { return }
        do {
            let l = try await Net.shared.get(u, cache: "cg-" + ids, maxAge: 120)
            let now = MarketParser.coinGecko(l.data)
            quotes = now; fetched = l.fetched; stale = l.stale; problem = l.problem
            for i in coins {
                guard let q = now.first(where: { $0.id == i["id"] }), let limit = MoneyText.number(i["limit"]), limit > 0 else { continue }
                if PriceAlert(limit: limit, above: i["above"] != "nein").fires(previous: Double(i["last"]), now: q.price) { Notifier.now(title: "Kursalarm", text: "\(i.title) liegt bei \(Self.price(q.price)).") }
                i["last"] = "\(q.price)"
            }
        } catch { problem = error.localizedDescription }
    }
}

struct QuoteView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: Item
    var quote: Quote?
    @State private var points: [MarketParser.PricePoint] = []
    @State private var days = 30
    @State private var problem: String?
    @State private var price = ""
    @State private var pick = false
    @State private var limit = ""
    @State private var above = true
    private var isCoin: Bool { item.kind == Kind.coin.rawValue }

    var body: some View {
        Screen(title: item.title) {
            if let quote { Text(MarketsView.price(quote.price)).font(MosFont.number(40)).foregroundStyle(MosColor.mint); Text("Stand \(Show.date(quote.time)) \(Show.clock(quote.time))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            if isCoin { Picker("Zeitraum", selection: $days) { Text("7 Tage").tag(7); Text("30 Tage").tag(30); Text("1 Jahr").tag(365) }.pickerStyle(.segmented) }
            if let problem { ErrorNote(text: problem) }
            if points.count > 1 {
                let lo = points.map(\.price).min() ?? 0, hi = points.map(\.price).max() ?? 1
                Card {
                    Chart(Array(points.enumerated()), id: \.offset) { LineMark(x: .value("Zeit", $0.element.time), y: .value("Euro", $0.element.price)).foregroundStyle(MosColor.mint) }.chartYScale(domain: lo...max(hi, lo + 0.0001)).frame(height: 220)
                    StatGrid(stats: [Stat("Tief", MarketsView.price(lo)), Stat("Hoch", MarketsView.price(hi)), Stat("Änderung", String(format: "%+.1f %%", locale: Locale(identifier: "de_DE"), ((points.last?.price ?? 1) / max(points.first?.price ?? 1, 1e-9) - 1) * 100))], size: 18)
                }
            }
            if isCoin {
                Card {
                    Text("Kursalarm").font(MosFont.of(17, .semibold))
                    Picker("Richtung", selection: $above) { Text("steigt über").tag(true); Text("fällt unter").tag(false) }.pickerStyle(.segmented)
                    Field("Grenze in Euro", text: $limit, keyboard: .decimalPad)
                    Button("Alarm speichern") { item["limit"] = limit; item["above"] = above ? "ja" : "nein"; item["last"] = quote.map { "\($0.price)" } ?? ""; try? context.save(); Task { _ = await Notifier.allow() } }.buttonStyle(SmallButtonStyle(filled: true))
                    Hint("Geprüft wird, wenn du die Seite Märkte öffnest. Einen Server für Alarme im Hintergrund gibt es nicht.")
                }
            } else {
                Card {
                    Field("Kurs heute in Euro", text: $price, keyboard: .decimalPad)
                    Button("Kurs eintragen") { if let p = MoneyText.number(price) { points.append(.init(time: Date(), price: p)); store(); price = "" } }.buttonStyle(SmallButtonStyle(filled: true)).disabled(MoneyText.number(price) == nil)
                    Button("Verlauf aus CSV laden") { pick = true }.buttonStyle(SmallButtonStyle())
                }
            }
            Button("Von der Liste nehmen", role: .destructive) { context.delete(item); try? context.save(); dismiss() }.buttonStyle(BigButtonStyle())
            Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear { limit = item["limit"]; above = item["above"] != "nein" }
        .task(id: days) { await load() }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.commaSeparatedText, .plainText]) { r in
            if let t = try? ImportFile.text(r.get()) { let h = MarketParser.history(csv: t, calendar: .current); if h.isEmpty { problem = "In der Datei wurden keine Kurse gefunden." } else { points = h; store(); problem = nil } }
        }
    }
    private func store() { item["history"] = (try? JSONEncoder().encode(Array(points.suffix(1000)))).map { String(decoding: $0, as: UTF8.self) } ?? ""; try? context.save() }
    private func load() async {
        guard isCoin else { points = MarketsView.history(item); return }
        do { points = try await Self.chart(item["id"], days); problem = nil } catch { problem = error.localizedDescription }
    }
    static func chart(_ id: String, _ days: Int) async throws -> [MarketParser.PricePoint] {
        guard let u = URL(string: "https://api.coingecko.com/api/v3/coins/\(id)/market_chart?vs_currency=eur&days=\(days)") else { return [] }
        return MarketParser.chart(try await Net.shared.get(u, cache: "cgc-\(id)-\(days)", maxAge: 3600).data)
    }
}

struct CompareQuotes: View {
    @Environment(\.dismiss) private var dismiss
    var items: [Item]
    private struct P: Identifiable { var id: String { name + "\(time)" }; var name: String; var time: Date; var value: Double }
    @State private var p: [P] = []
    @State private var problem: String?
    var body: some View {
        Screen(title: "Vergleich") {
            Text("Alle starten vor 30 Tagen bei 100.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            if p.isEmpty && problem == nil { ProgressView() }
            if let problem { ErrorNote(text: problem) }
            if !p.isEmpty { Card { Chart(p) { LineMark(x: .value("Tag", $0.time), y: .value("Index", $0.value)).foregroundStyle(by: .value("Wert", $0.name)) }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 280) } }
            Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .task {
            let from = Date().addingTimeInterval(-30 * 86400)
            for i in items.prefix(6) {
                let h = i.kind == Kind.coin.rawValue ? (try? await QuoteView.chart(i["id"], 30)) ?? [] : MarketsView.history(i).filter { $0.time > from }
                guard let a = h.first?.price, a > 0, h.count > 1 else { continue }
                p += h.map { P(name: i.title, time: $0.time, value: $0.price / a * 100) }
            }
            if p.isEmpty { problem = "Keine Kursverläufe verfügbar." }
        }
    }
}

// MARK: learning portfolio

struct PaperView: View {
    @AppStorage("paper") private var raw = Data()
    @State private var quotes: [Quote] = []
    @State private var units = ""
    @State private var coin = "bitcoin"
    @State private var message: String?
    @State private var search = ""
    private var p: PaperPortfolio { (try? JSONDecoder().decode(PaperPortfolio.self, from: raw)) ?? PaperPortfolio() }
    static let glossary: [(String, String)] = [
        ("Aktie", "Ein Anteil an einem Unternehmen. Der Wert kann steigen und fallen, bis hin zum Totalverlust."), ("ETF", "Ein Fonds, der viele Wertpapiere eines Index nachbildet. Das verteilt das Risiko, hebt es aber nicht auf."),
        ("Dividende", "Ein Teil des Gewinns, den ein Unternehmen an Aktionäre auszahlt."), ("KGV", "Kurs geteilt durch Gewinn je Aktie. Es zeigt, wie viel für einen Euro Jahresgewinn bezahlt wird."),
        ("Volatilität", "Wie stark ein Kurs schwankt. Hohe Volatilität heißt höheres Risiko."), ("Diversifikation", "Geld auf verschiedene Anlagen verteilen, damit ein einzelner Verlust weniger schadet."),
        ("Inflation", "Preise steigen im Schnitt. Für denselben Betrag bekommst du weniger."), ("Zinseszins", "Auch die Zinsen bringen wieder Zinsen. Bei 5 % verdoppelt sich ein Betrag in etwa 14 Jahren."),
        ("Marktkapitalisierung", "Kurs mal Anzahl der Aktien, also der Börsenwert."), ("Spread", "Der Unterschied zwischen Kauf- und Verkaufspreis. Er kostet bei jedem Handel Geld."),
        ("Liquidität", "Wie leicht sich etwas schnell zu Geld machen lässt."), ("Cashflow", "Das Geld, das tatsächlich herein- und hinausfließt."),
    ]
    var body: some View {
        Screen(title: "Lernportfolio") {
            Card {
                Text("Spielgeld, kein echter Handel").font(MosFont.of(14, .medium)).foregroundStyle(MosColor.warning)
                let v = p.value(Dictionary(quotes.map { ($0.id, $0.price) }, uniquingKeysWith: { a, _ in a }))
                StatGrid(stats: [Stat("Gesamt", MarketsView.price(v)), Stat("Frei", MarketsView.price(p.cash)), Stat("Ergebnis", String(format: "%+.1f %%", locale: Locale(identifier: "de_DE"), (v / 10_000 - 1) * 100))], size: 20)
                ForEach(p.units.filter { $0.value > 0 }.sorted { $0.key < $1.key }, id: \.key) { k, n in Text("\(MarketsView.popular[k] ?? k): \(n.formatted(.number.precision(.fractionLength(0...6)).locale(Locale(identifier: "de_DE"))))").font(MosFont.of(15)) }
            }
            Card {
                Picker("Wert", selection: $coin) { ForEach(MarketsView.popular.sorted { $0.value < $1.value }, id: \.key) { Text($0.value).tag($0.key) } }
                Text(quotes.first { $0.id == coin }.map { "Kurs \(MarketsView.price($0.price)), \(Show.clock($0.time))" } ?? "Kein Kurs geladen").font(MosFont.of(15))
                Field("Anzahl", text: $units, keyboard: .decimalPad)
                HStack { Button("Kaufen") { trade(true) }.buttonStyle(SmallButtonStyle(filled: true)); Button("Verkaufen") { trade(false) }.buttonStyle(SmallButtonStyle()); Button("Neu beginnen") { raw = Data(); message = "Zurückgesetzt." }.buttonStyle(SmallButtonStyle()) }
                if let message { Text(message).font(MosFont.of(15)) }
            }
            SectionTitle("Begriffe")
            Field("Begriff suchen", text: $search)
            ForEach(Self.glossary.filter { Search.matches(search, $0.0, $0.1) }, id: \.0) { g in Card { Text(g.0).font(MosFont.of(17, .semibold)); Text(g.1).font(MosFont.of(15)) } }
        }
        .task {
            let ids = MarketsView.popular.keys.sorted().joined(separator: ",")
            guard let u = URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=\(ids)&vs_currencies=eur&include_24hr_change=true&include_last_updated_at=true") else { return }
            do { quotes = MarketParser.coinGecko(try await Net.shared.get(u, cache: "cg-" + ids, maxAge: 300).data) } catch { message = error.localizedDescription }
        }
    }
    private func trade(_ buy: Bool) {
        guard let n = MoneyText.number(units), let q = quotes.first(where: { $0.id == coin })?.price else { message = "Gib eine Anzahl ein. Ohne Kurs ist kein Übungshandel möglich."; return }
        var x = p
        do { if buy { try x.buy(coin, units: n, price: q) } else { try x.sell(coin, units: n, price: q) }; raw = (try? JSONEncoder().encode(x)) ?? raw; units = ""; message = buy ? "Gekauft." : "Verkauft." }
        catch PaperPortfolio.TradeError.notEnoughCash { message = "So viel Spielgeld hast du nicht." } catch PaperPortfolio.TradeError.notEnoughUnits { message = "So viel besitzt du nicht." } catch { message = "Die Anzahl ist ungültig." }
    }
}

// MARK: deals

struct DealsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "deal" }, sort: \Item.created, order: .reverse) private var deals: [Item]
    @State private var edit: Item?
    @State private var price: [UUID: String] = [:]
    var body: some View {
        Screen(title: "Deal-Radar") {
            Button("Wunsch anlegen") { edit = Item(.deal, title: "", due: Calendar.current.date(byAdding: .day, value: 7, to: Date())) }.buttonStyle(BigButtonStyle(filled: true))
            if deals.isEmpty { EmptyNote(icon: "tag", title: "Keine Wünsche", text: "Lege Wunsch und Preisgrenze fest. Trage Preise ein, die du siehst, dann erkennst du echte Angebote.") }
            ForEach(deals) { d in
                let h = MarketsView.history(d), last = h.last?.price
                Card {
                    Button { edit = d } label: { Row(icon: "tag.fill", title: d.title, detail: [d.amount > 0 ? "Grenze \(Money.text(d.amount))" : "", (d.due ?? .distantPast) > Date() ? "Wartefrist bis \(Show.due(d.due ?? Date()))" : "Wartefrist vorbei"].filter { !$0.isEmpty }.joined(separator: " · "), tint: last.map { $0 * 100 <= Double(d.amount) } ?? false ? MosColor.mint : MosColor.secondary) { Text(last.map(MarketsView.price) ?? "–").font(MosFont.number(18)) } }.buttonStyle(.plain)
                    if let last, d.amount > 0, last * 100 <= Double(d.amount) { Label("Unter deiner Preisgrenze", systemImage: "checkmark.seal.fill").font(MosFont.of(15, .medium)).foregroundStyle(MosColor.mint) }
                    if let last, d.number > 0 { Text(unit(d, last)).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
                    if h.count > 1 { LiveLine(values: h.map(\.price)).frame(height: 50); Text("Tiefster Preis \(MarketsView.price(h.map(\.price).min() ?? 0))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
                    HStack {
                        Field("Gesehener Preis", text: Binding(get: { price[d.id] ?? "" }, set: { price[d.id] = $0 }), keyboard: .decimalPad)
                        Button("Eintragen") { add(d) }.buttonStyle(SmallButtonStyle()).disabled(MoneyText.number(price[d.id] ?? "") == nil)
                        if let u = URL(string: d["url"]), ["http", "https"].contains(u.scheme ?? "") { Link(destination: u) { Image(systemName: "safari") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Angebot öffnen") }
                    }
                }
            }
            Hint("MO'S liest keine Shops automatisch aus. Viele Shops verbieten das, deshalb trägst du Preise selbst ein.")
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .deal) }
    }
    private func unit(_ d: Item, _ p: Double) -> String { d["unit"] == "Stück" ? "\(MarketsView.price(p / d.number)) pro Stück" : "\(MarketsView.price(p / d.number * 1000)) pro \(d["unit"] == "ml" ? "Liter" : "Kilogramm")" }
    private func add(_ d: Item) {
        guard let p = MoneyText.number(price[d.id] ?? "") else { return }
        var h = MarketsView.history(d); h.append(.init(time: Date(), price: p))
        d["history"] = (try? JSONEncoder().encode(h)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        try? context.save(); price[d.id] = ""
    }
}
