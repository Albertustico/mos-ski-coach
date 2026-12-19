import MosCore
import SwiftData
import SwiftUI
import Vision
import VisionKit

// MARK: planner

struct PlannerView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "task" || $0.kind == "homework" || $0.kind == "exam" }) private var items: [Item]
    @Query private var lessons: [LessonItem]
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var plan: [PlannedBlock] = []
    @State private var left: [PlanItem] = []
    @State private var message: String?
    @State private var week = false
    @State private var calendarOn = CalendarBridge.allowed
    @AppStorage("dayStart") private var start = 15 * 60
    @AppStorage("dayEnd") private var end = 20 * 60 + 30
    @AppStorage("planPause") private var pause = 10

    private struct Fixed: Identifiable { var id: String; var title: String; var slot: Slot; var allDay = false; var own = false }
    private var cal: Calendar { .current }

    private func fixed(_ d: Date) -> [Fixed] {
        var f = Timetable(lessons.map(\.lesson), evenIsA: UserDefaults.standard.object(forKey: "evenIsA") as? Bool ?? true).lessons(on: d, calendar: cal).map { Fixed(id: $0.id.uuidString, title: $0.subject, slot: Slot($0.start, $0.end)) }
        for (n, e) in CalendarBridge.events(on: d).enumerated() {
            let a = max(Int(e.start.timeIntervalSince(d) / 60), 0), b = min(Int(e.end.timeIntervalSince(d) / 60), 1440)
            f.append(Fixed(id: "event\(n)", title: e.title, slot: Slot(a, max(b, a)), allDay: e.allDay))
        }
        for i in items where !i.done { if let due = i.due, let m = i.minutes, cal.isDate(due, inSameDayAs: d) { f.append(Fixed(id: i.id.uuidString, title: i.title, slot: Slot(m, m + (Int(i["minutes"]) ?? 30)), own: true)) } }
        return f.sorted { $0.slot.start < $1.slot.start }
    }

    var body: some View {
        let f = fixed(day), timed = f.filter { !$0.allDay }
        let bad = DayPlanner.conflicts(timed.map { ($0.id, $0.slot) })
        Screen(title: "Tagesplaner") {
            Picker("Ansicht", selection: $week) { Text("Tag").tag(false); Text("Woche").tag(true) }.pickerStyle(.segmented)
            if week { weekView } else {
                DatePicker("Tag", selection: $day, displayedComponents: .date).font(MosFont.of(17)).onChange(of: day) { _, d in day = cal.startOfDay(for: d); plan = []; left = [] }
                if !calendarOn { Button("Kalender einbeziehen") { Task { calendarOn = await CalendarBridge.ask() } }.buttonStyle(SmallButtonStyle()) }
                if !bad.isEmpty {
                    Card {
                        Label("Überschneidung", systemImage: "exclamationmark.triangle.fill").font(MosFont.of(17, .semibold)).foregroundStyle(MosColor.warning)
                        ForEach(Array(bad.enumerated()), id: \.offset) { _, b in Text("\(name(b.0, f)) und \(name(b.1, f))").font(MosFont.of(15)) }
                    }
                }
                if f.isEmpty { EmptyNote(icon: "calendar", title: "Freier Tag", text: "Nichts eingetragen. Lege unten deine offenen Aufgaben in die freie Zeit.") }
                ForEach(f) { x in block(x.allDay ? "Ganztägig" : "\(Show.minuteText(x.slot.start)) bis \(Show.minuteText(x.slot.end))", x.title, x.own ? MosColor.mint : MosColor.secondary) }
                if !plan.isEmpty {
                    SectionTitle("Vorschlag")
                    ForEach(plan) { b in block("\(Show.minuteText(b.slot.start)) bis \(Show.minuteText(b.slot.end))", b.title, MosColor.violet) }
                    if !left.isEmpty { Hint("Passt nicht mehr in den Tag: \(left.map(\.title).joined(separator: ", "))") }
                    Button("Plan übernehmen") { take() }.buttonStyle(BigButtonStyle(filled: true))
                }
                if let message { Text(message).font(MosFont.of(15)) }
                Button(plan.isEmpty ? "Offene Aufgaben einplanen" : "Neu planen") { make(timed) }.buttonStyle(BigButtonStyle(filled: plan.isEmpty))
                Card {
                    Stepper("Ab \(Show.minuteText(start)) Uhr", value: $start, in: 360...1200, step: 30)
                    Stepper("Bis \(Show.minuteText(end)) Uhr", value: $end, in: 720...1380, step: 30)
                    Stepper("Pause \(pause) Minuten", value: $pause, in: 0...30, step: 5)
                }.font(MosFont.of(16))
            }
        }
    }
    private func name(_ id: String, _ f: [Fixed]) -> String { f.first { $0.id == id }?.title ?? "" }
    private func block(_ time: String, _ title: String, _ c: Color) -> some View {
        HStack { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 5); VStack(alignment: .leading) { Text(time).font(MosFont.number(14)).foregroundStyle(MosColor.secondary); Text(title).font(MosFont.of(17, .medium)) }; Spacer() }.padding(12).background(MosColor.card, in: RoundedRectangle(cornerRadius: 16)).accessibilityElement(children: .combine)
    }
    private var weekView: some View {
        ForEach(0..<7, id: \.self) { n in
            let d = cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: Date())) ?? Date(), f = fixed(d), due = items.filter { !$0.done && $0.minutes == nil && ($0.due.map { cal.isDate($0, inSameDayAs: d) } ?? false) }
            Button { day = d; week = false; plan = [] } label: {
                Card {
                    Text(Show.day(d)).font(MosFont.of(17, .semibold))
                    Text(f.isEmpty ? "Keine Termine" : "\(f.count) Termine, frei \(Show.int(Double(DayPlanner.free(in: Slot(start, end), busy: f.filter { !$0.allDay }.map(\.slot)).map { $0.end - $0.start }.reduce(0, +)) / 60)) h").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    ForEach(due) { Text("Fällig: \($0.title)").font(MosFont.of(15)) }
                }
            }.buttonStyle(.plain)
        }
    }
    private func make(_ f: [Fixed]) {
        // exams get a learning block on each of the three days before
        let open = items.filter { !$0.done && $0.minutes == nil }.map { i in PlanItem(id: i.id.uuidString, title: i.kind == "exam" ? "Lernen: \(i.title)" : i.title, minutes: Int(i["minutes"]) ?? 30, priority: i.kind == "exam" ? 3 : i.priority, due: i.due) }
            + items.filter { i in i.kind == "exam" && !i.done && i.minutes != nil && (i.due.map { $0 > day && $0 < day.addingTimeInterval(4 * 86400) } ?? false) }.map { PlanItem(id: "learn" + $0.id.uuidString, title: "Lernen: \($0.title)", minutes: 45, priority: 3, due: $0.due) }
        guard !open.isEmpty else { message = "Es gibt keine offene Aufgabe ohne Uhrzeit."; return }
        var from = start
        if cal.isDateInToday(day) { from = max(start, cal.component(.hour, from: Date()) * 60 + cal.component(.minute, from: Date()) + 5) }
        guard from < end else { message = "Für heute ist das Zeitfenster vorbei."; return }
        let r = DayPlanner.plan(open, day: Slot(from, end), busy: f.map(\.slot), pause: pause, now: Date())
        plan = r.blocks; left = r.left
        message = plan.isEmpty ? "Keine freie Zeit gefunden." : nil
    }
    private func take() {
        for b in plan {
            let t = Item(.task, title: b.title, due: day, minutes: b.slot.start)
            t["minutes"] = "\(b.slot.end - b.slot.start)"; t["block"] = "ja"
            context.insert(t); Notifier.remind(t)
        }
        try? context.save()
        message = "\(plan.count) Blöcke gespeichert."; plan = []; left = []
    }
}

// MARK: routines

struct RoutinesView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "routine" }, sort: \Item.created) private var routines: [Item]
    @State private var edit: Item?
    private let today = String(ISO8601DateFormatter().string(from: Calendar.current.startOfDay(for: Date()).addingTimeInterval(43200)).prefix(10))

    var body: some View {
        Screen(title: "Routinen") {
            Button("Neue Routine") { edit = Item(.routine, title: "") }.buttonStyle(BigButtonStyle(filled: true))
            if routines.isEmpty { EmptyNote(icon: "repeat.circle", title: "Noch keine Routine", text: "Schreibe die Schritte untereinander, zum Beispiel Tasche packen, Wasser auffüllen, Handy laden.") }
            ForEach(routines) { r in
                let steps = r.text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let checked = r["day"] == today ? Set(r["checked"].split(separator: ",").compactMap { Int($0) }) : []
                let skipped = r["skip"] == today
                Card {
                    HStack {
                        Text(r.title).font(MosFont.of(19, .semibold)); Spacer()
                        Text(r["paused"] == "ja" ? "Pausiert" : skipped ? "Heute ausgelassen" : steps.isEmpty ? "" : "\(checked.count)/\(steps.count)").font(MosFont.number(15)).foregroundStyle(MosColor.secondary)
                    }
                    if r["paused"] != "ja" && !skipped {
                        ForEach(Array(steps.enumerated()), id: \.offset) { n, s in
                            Button { toggle(r, n, checked, steps.count) } label: { Label(s, systemImage: checked.contains(n) ? "checkmark.circle.fill" : "circle").font(MosFont.of(17)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }.buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Button(skipped ? "Doch machen" : "Heute auslassen") { r["skip"] = skipped ? "" : today; try? context.save() }.buttonStyle(SmallButtonStyle())
                        Button(r["paused"] == "ja" ? "Fortsetzen" : "Pausieren") { pause(r) }.buttonStyle(SmallButtonStyle())
                        Button("Bearbeiten") { edit = r }.buttonStyle(SmallButtonStyle())
                    }
                    let n = r["days"].split(separator: ",").count
                    if n > 0 { Text("An \(n) Tagen vollständig gemacht").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
                }
            }
            Hint("Es gibt keine Serien, die abreißen können. Auslassen ist in Ordnung.")
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .routine) }
    }
    private func toggle(_ r: Item, _ n: Int, _ c: Set<Int>, _ total: Int) {
        var s = c
        if s.contains(n) { s.remove(n) } else { s.insert(n) }
        r["day"] = today; r["checked"] = s.sorted().map(String.init).joined(separator: ",")
        if s.count == total, !r["days"].contains(today) { r["days"] = r["days"].isEmpty ? today : r["days"] + "," + today; Haptic.success() }
        try? context.save()
    }
    private func pause(_ r: Item) {
        let on = r["paused"] != "ja"
        r["paused"] = on ? "ja" : ""
        if on { Notifier.cancel("routine-" + r.id.uuidString) } else if let m = r.minutes { Notifier.daily("routine-" + r.id.uuidString, title: "Routine", text: r.title, minutes: m) }
        try? context.save()
    }
}

// MARK: products

struct CodeScanner: UIViewControllerRepresentable {
    var found: (String) -> Void
    static var supported: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }
    func makeCoordinator() -> C { C(found) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean8, .ean13, .upce, .qr])], isHighlightingEnabled: true)
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: DataScannerViewController, context: Context) { if !v.isScanning { try? v.startScanning() } }
    static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: C) { v.stopScanning() }
    final class C: NSObject, DataScannerViewControllerDelegate {
        private let f: (String) -> Void
        private var done = false
        init(_ f: @escaping (String) -> Void) { self.f = f }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let b) in items { if let p = b.payloadStringValue { done = true; f(p); return } }
        }
    }
}

struct ProductsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "product" }, sort: \Item.created, order: .reverse) private var all: [Item]
    @State private var scan = false
    @State private var code = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var link: URL?
    @State private var missing: String?
    @State private var open: Item?
    @State private var filter = "Alle"
    @State private var search = ""
    @State private var a: Item?
    @State private var b: Item?
    @AppStorage("allergies") private var allergies = ""

    var body: some View {
        Screen(title: "Produktscanner") {
            Button("Barcode scannen") { CodeScanner.supported ? scan = true : (problem = "Der Live-Scanner ist auf diesem Gerät nicht verfügbar oder die Kamera ist nicht erlaubt. Tippe die Nummer ein.") }.buttonStyle(BigButtonStyle(filled: true))
            HStack { Field("Nummer unter dem Barcode", text: $code, keyboard: .numberPad); Button("Suchen") { look(code) }.buttonStyle(SmallButtonStyle()).disabled(code.isEmpty || busy) }
            if busy { ProgressView("Datenbank wird gefragt") }
            if let problem { ErrorNote(text: problem) }
            if let link { Card { Text("QR-Code mit Link").font(MosFont.of(16, .semibold)); Text(link.absoluteString).font(MosFont.of(14)); Link("Nur öffnen, wenn du der Quelle vertraust", destination: link).font(MosFont.of(15)) } }
            if let m = missing {
                Card {
                    Text("Produkt nicht gefunden").font(MosFont.of(19, .semibold))
                    Text("Die Nummer \(m) steht nicht in den freien Datenbanken. Du kannst das Produkt selbst anlegen und die Zutatenliste fotografieren.").font(MosFont.of(15))
                    Button("Selbst anlegen") { let i = Item(.product, title: ""); i["code"] = m; i["source"] = "Eigene Eingabe"; open = i; missing = nil }.buttonStyle(SmallButtonStyle(filled: true))
                }
            }
            Field("Meine Allergene, mit Komma getrennt", text: $allergies)
            Chips(options: ["Alle", "Vorrat", "Favoriten", "Pflege"], title: { $0 }, selection: $filter)
            Field("Suchen", text: $search)
            let l = all.filter { i in Search.matches(search, i.title, i["brand"], i["ingredients"]) && (filter == "Alle" || (filter == "Vorrat" && i.number > 0) || (filter == "Favoriten" && i.favorite) || (filter == "Pflege" && i["area"] == "Pflege")) }
            if l.isEmpty { EmptyNote(icon: "barcode.viewfinder", title: "Keine Produkte", text: "Gescannte Produkte bleiben gespeichert und sind danach auch offline da.") }
            ForEach(l) { i in
                Button { open = i } label: { Card { Row(icon: i["area"] == "Pflege" ? "drop.fill" : "fork.knife", title: i.title, detail: [i["brand"], i.number > 0 ? "Vorrat \(Show.int(i.number))" : ""].filter { !$0.isEmpty }.joined(separator: " · "), tint: Self.hits(i, allergies).isEmpty ? Module.life.tint : MosColor.warning) { if i.favorite { Image(systemName: "star.fill").foregroundStyle(MosColor.mint) } } } }.buttonStyle(.plain)
            }
            if all.count > 1 {
                SectionTitle("Vergleichen")
                Card {
                    HStack { picker($a); picker($b) }
                    if let a, let b {
                        ForEach([("Marke", "brand"), ("Zutaten", "ingredients"), ("Allergene", "allergens"), ("Art", "categories")], id: \.0) { t, k in
                            Text(t).font(MosFont.of(14, .semibold)); HStack(alignment: .top) { Text(a[k].isEmpty ? "unbekannt" : a[k]).frame(maxWidth: .infinity, alignment: .leading); Text(b[k].isEmpty ? "unbekannt" : b[k]).frame(maxWidth: .infinity, alignment: .leading) }.font(MosFont.of(13))
                        }
                    }
                }
            }
            Hint("Daten: Open Food Facts und Open Beauty Facts, Lizenz ODbL. Freiwillige pflegen sie, deshalb können Angaben fehlen oder falsch sein. Bei Allergien zählt nur die Packung.")
        }
        .sheet(isPresented: $scan) { CodeScanner { c in scan = false; look(c) }.ignoresSafeArea() }
        .sheet(item: $open) { ProductDetail(item: $0, others: all) }
    }
    private func picker(_ s: Binding<Item?>) -> some View { Picker("Produkt", selection: s) { Text("Wählen").tag(Item?.none); ForEach(all) { Text($0.title).tag(Optional($0)) } }.frame(maxWidth: .infinity) }
    static func hits(_ i: Item, _ allergies: String) -> [String] {
        let have = Search.fold(i["allergens"] + " " + i["ingredients"])
        return allergies.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && have.contains(Search.fold($0)) }
    }
    private func look(_ raw: String) {
        let c = raw.trimmingCharacters(in: .whitespaces)
        problem = nil; missing = nil; link = nil; code = ""
        if let u = URL(string: c), ["http", "https"].contains(u.scheme ?? "") { link = u; return }
        guard ProductParser.validCode(c) else { problem = "Das ist keine gültige Produktnummer."; return }
        if let i = all.first(where: { $0["code"] == c }) { open = i; return }
        busy = true
        Task {
            defer { busy = false }
            var failed: String?
            for (host, name, area) in [("world.openfoodfacts.org", "Open Food Facts", "Lebensmittel"), ("world.openbeautyfacts.org", "Open Beauty Facts", "Pflege")] {
                guard let u = URL(string: "https://\(host)/api/v2/product/\(c)?fields=code,product_name,product_name_de,brands,ingredients_text,ingredients_text_de,allergens_tags,categories_tags") else { continue }
                do {
                    let l = try await Net.shared.get(u, cache: "product-\(area)-\(c)", maxAge: 30 * 86400)
                    if let p = ProductParser.parse(l.data, source: name) {
                        let i = Item(.product, title: p.name)
                        i.fields = ["code": c, "brand": p.brand, "ingredients": p.ingredients, "allergens": p.allergens.joined(separator: ", "), "categories": p.categories.joined(separator: ", "), "source": "\(name), \(Show.date(l.fetched))", "area": area].filter { !$0.value.isEmpty }
                        context.add(i); open = i
                        return
                    }
                } catch NetError.status(404) { continue } catch { failed = error.localizedDescription }
            }
            if let failed { problem = failed } else { missing = c }
        }
    }
}

struct ProductDetail: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: Item
    var others: [Item]
    @State private var title = ""
    @State private var fields: [String: String] = [:]
    @State private var stock = 0
    @State private var busy = false
    @State private var confirm = false
    @AppStorage("allergies") private var allergies = ""

    /// What an ingredient is for. No ratings into good or bad.
    static let explain: [(String, String)] = [
        ("citronensäure", "Säuert und macht haltbar."), ("ascorbinsäure", "Vitamin C, schützt vor Verfärben."), ("lecithin", "Verbindet Fett und Wasser."), ("pektin", "Geliert, kommt aus Obst."), ("guarkernmehl", "Macht Flüssigkeiten dicker."), ("johannisbrotkernmehl", "Macht Flüssigkeiten dicker."),
        ("glukosesirup", "Süßungsmittel aus Stärke, eine Form von Zucker."), ("dextrose", "Traubenzucker."), ("maltodextrin", "Kohlenhydrat aus Stärke, kaum süß."), ("palmöl", "Pflanzenfett, macht Produkte streichfähig."), ("sorbit", "Zuckeraustauschstoff. Größere Mengen können abführen."),
        ("natriumbenzoat", "Konservierungsstoff."), ("kaliumsorbat", "Konservierungsstoff."), ("carrageen", "Geliermittel aus Algen."), ("hefeextrakt", "Gibt würzigen Geschmack, enthält natürliches Glutamat."), ("koffein", "Macht wach. Für Jugendliche empfiehlt die EFSA höchstens 3 mg pro kg Körpergewicht am Tag."),
        ("glycerin", "Bindet Feuchtigkeit in der Haut."), ("niacinamide", "Vitamin B3 in Hautpflege."), ("salicylic acid", "Löst Hautschüppchen, kann reizen."), ("parfum", "Duftstoffe. Empfindliche Haut kann darauf reagieren."), ("panthenol", "Pflegt und bindet Feuchtigkeit."), ("sodium laureth sulfate", "Waschaktiver Stoff, schäumt."), ("titanium dioxide", "Weißer Farbstoff oder UV-Filter."), ("tocopherol", "Vitamin E, schützt Öle vor dem Ranzigwerden."),
    ]
    var body: some View {
        let hits = ProductsView.hits(item, allergies), text = (fields["ingredients"] ?? "").lowercased()
        Screen(title: item.modelContext == nil ? "Neues Produkt" : item.title) {
            if !hits.isEmpty { ErrorNote(text: "Enthält laut Datenbank: \(hits.joined(separator: ", "))") }
            Field("Name", text: $title)
            Field("Marke oder Hersteller", text: bind("brand"))
            Field("Zutaten", text: bind("ingredients"), lines: 12)
            ImageSource(title: "Zutatenliste fotografieren") { i in busy = true; Task { if let t = try? await OCR.text(i), !t.isEmpty { fields["ingredients"] = t.replacingOccurrences(of: "\n", with: " ") }; busy = false } }
            if busy { ProgressView("Text wird erkannt") }
            Field("Allergene", text: bind("allergens"))
            Chips(options: ["Lebensmittel", "Pflege"], title: { $0 }, selection: bind("area"))
            let known = Self.explain.filter { text.contains($0.0) }
            if !known.isEmpty { Card { Text("Wozu ist das drin?").font(MosFont.of(17, .semibold)); ForEach(known, id: \.0) { Text("\($0.0.capitalized): \($0.1)").font(MosFont.of(15)) } } }
            Stepper("Vorrat: \(stock)", value: $stock, in: 0...99).font(MosFont.of(17))
            let same = others.filter { $0 !== item && !$0["categories"].isEmpty && !Set($0["categories"].components(separatedBy: ", ")).isDisjoint(with: (fields["categories"] ?? "").components(separatedBy: ", ")) }
            if !same.isEmpty { Card { Text("Ähnliche aus deiner Liste").font(MosFont.of(17, .semibold)); ForEach(same.prefix(4)) { Text("\($0.title) \($0["brand"])").font(MosFont.of(15)) } } }
            Text("Quelle: \(fields["source"] ?? "unbekannt")").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            Button(item.favorite ? "Kein Favorit" : "Als Favorit merken") { item.favorite.toggle() }.buttonStyle(SmallButtonStyle())
            Button("Speichern") { item.title = title; item.fields = fields.filter { !$0.value.isEmpty }; item.number = Double(stock); if item.modelContext == nil { context.insert(item) }; try? context.save(); dismiss() }.buttonStyle(BigButtonStyle(filled: true)).disabled(title.isEmpty)
            if item.modelContext != nil { Button("Löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle()) }
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear { title = item.title; fields = item.fields; stock = Int(item.number) }
        .confirmationDialog("Produkt löschen?", isPresented: $confirm, titleVisibility: .visible) { Button("Löschen", role: .destructive) { context.delete(item); try? context.save(); dismiss() } }
    }
    private func bind(_ k: String) -> Binding<String> { Binding(get: { fields[k] ?? "" }, set: { fields[k] = $0 }) }
}

// MARK: outfits

struct OutfitsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "clothing" }, sort: \Item.title) private var clothes: [Item]
    @Query(filter: #Predicate<Item> { $0.kind == "outfit" }, sort: \Item.created, order: .reverse) private var outfits: [Item]
    @State private var picked: Set<UUID> = []
    @State private var name = ""
    @State private var plan = Date()
    @State private var season = "Alle"

    var body: some View {
        let l = clothes.filter { $0["state"] != "Wunschliste" && (season == "Alle" || $0["season"] == season || $0["season"] == "Ganzjährig") }
        Screen(title: "Outfits") {
            if clothes.isEmpty { EmptyNote(icon: "tshirt", title: "Garderobe ist leer", text: "Lege zuerst Kleidungsstücke in der Garderobe an.") } else {
                Chips(options: ["Alle", "Sommer", "Winter", "Übergang"], title: { $0 }, selection: $season)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 10) {
                    ForEach(l) { c in
                        Button { if picked.contains(c.id) { picked.remove(c.id) } else { picked.insert(c.id) } } label: {
                            VStack { if let f = c.file { Thumb(file: f, size: 84) } else { Image(systemName: "tshirt").font(.system(size: 36)).frame(width: 84, height: 84) }; Text(c.title).font(MosFont.of(13)).lineLimit(1) }
                                .padding(4).overlay(RoundedRectangle(cornerRadius: 14).stroke(picked.contains(c.id) ? MosColor.mint : .clear, lineWidth: 3)).opacity(c["state"] == "Wäsche" ? 0.45 : 1)
                        }.buttonStyle(.plain).accessibilityAddTraits(picked.contains(c.id) ? .isSelected : [])
                    }
                }
                Button("Zufällig kombinieren") { picked = Set(["Oberteil", "Hose", "Schuhe", "Jacke"].compactMap { t in l.filter { $0["type"] == t && $0["state"] != "Wäsche" }.randomElement()?.id }) }.buttonStyle(SmallButtonStyle())
                Field("Name des Outfits", text: $name)
                Button("Outfit speichern") { let i = Item(.outfit, title: name.isEmpty ? "Outfit \(outfits.count + 1)" : name); i["parts"] = picked.map(\.uuidString).joined(separator: ","); context.add(i); picked = []; name = "" }.buttonStyle(BigButtonStyle(filled: true)).disabled(picked.isEmpty)
            }
            if !outfits.isEmpty { DatePicker("Planen für", selection: $plan, displayedComponents: .date).font(MosFont.of(16)) }
            ForEach(outfits.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }) { o in
                let parts = Set(o["parts"].split(separator: ",").map(String.init))
                Card {
                    HStack { Text(o.title).font(MosFont.of(17, .semibold)); Spacer(); Text(o.due.map { Show.due($0) } ?? "").font(MosFont.of(14)) }
                    ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(clothes.filter { parts.contains($0.id.uuidString) }) { c in if let f = c.file { Thumb(file: f, size: 64) } else { Text(c.title).font(MosFont.of(14)) } } } }
                    HStack {
                        Button("Einplanen") { o.due = Calendar.current.startOfDay(for: plan); try? context.save() }.buttonStyle(SmallButtonStyle())
                        Button { o.favorite.toggle(); try? context.save() } label: { Image(systemName: o.favorite ? "star.fill" : "star") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Favorit")
                        Button { context.delete(o); try? context.save() } label: { Image(systemName: "trash") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Löschen")
                    }
                }
            }
        }
    }
}

// MARK: posture

struct PostureView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Activity> { $0.kind == "posture" }, sort: \Activity.start, order: .reverse) private var old: [Activity]
    @State private var feed = CameraFeed()
    @State private var pose: Pose?
    @State private var camera = false
    @State private var step = -1
    @State private var task: Task<Void, Never>?
    @AppStorage("moveReminder") private var reminder = false
    static let moves: [(String, String, Int)] = [
        ("Schultern kreisen", "Langsam nach hinten, locker bleiben.", 30), ("Nacken lang machen", "Aufrecht sitzen, Kinn leicht zurück, ruhig atmen.", 20), ("Brust öffnen", "Hände hinter dem Rücken, Schultern sanft zurück.", 30),
        ("Rücken rund und lang", "Im Vierfüßlerstand abwechselnd runden und strecken.", 40), ("Hüfte dehnen", "Ausfallschritt, Becken nach vorn. Danach die andere Seite.", 60), ("Waden dehnen", "An der Wand, Ferse bleibt am Boden.", 40),
    ]
    var body: some View {
        Screen(title: "Haltung und Pausen") {
            if step >= 0 {
                Card {
                    Text(Self.moves[step].0).font(MosFont.of(26, .bold)); Text(Self.moves[step].1).font(MosFont.of(17)); Text("Übung \(step + 1) von \(Self.moves.count)").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    Button("Abbrechen") { task?.cancel(); step = -1 }.buttonStyle(BigButtonStyle())
                }
            } else { Button("Bewegungspause, etwa 4 Minuten") { start() }.buttonStyle(BigButtonStyle(filled: true)) }
            Toggle("Nachmittags um 16 Uhr erinnern", isOn: $reminder).font(MosFont.of(16)).onChange(of: reminder) { _, on in Task { if on, await Notifier.allow() { Notifier.daily("move", title: "Kurze Bewegungspause?", text: "Vier Minuten lockern, wenn es gerade passt.", minutes: 960) } else { Notifier.cancel("move") } } }
            Button(camera ? "Kamera aus" : "Haltung ansehen") {
                if camera { camera = false; feed.stop(); return }
                camera = true
                Task { await feed.start(front: true) { b, _ in let p = PoseReader.read(b); DispatchQueue.main.async { pose = p } } }
            }.buttonStyle(BigButtonStyle())
            if camera {
                CameraStage(feed: feed) { if let pose { Skeleton(pose: pose) } }
                if let p = pose, let l = p.points[.ls], let r = p.points[.rs], min(l.confidence, r.confidence) > 0.4 {
                    let tilt = atan2(abs(l.y - r.y), max(abs(l.x - r.x) * p.aspect, 0.001)) * 57.3
                    Card { Value(title: "Schulterlinie", value: "\(Show.decimal(tilt))° geneigt", size: 26); Hint("Ein Bild von vorn, keine Diagnose. Kleine Unterschiede sind normal und hängen auch davon ab, wie das iPhone steht.") }
                }
            }
            Hint("Die Kamera läuft nur, solange du sie hier eingeschaltet hast. Es wird nichts gespeichert. Bei Schmerzen frage eine Ärztin oder einen Arzt.")
            if !old.isEmpty { SectionTitle("Verlauf"); ForEach(old.prefix(10)) { a in Text("\(Show.due(a.start)) \(Show.clock(a.start)): \(a.title)").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) } }
        }
        .onDisappear { task?.cancel(); feed.stop() }
    }
    private func start() {
        let began = Date()
        task = Task {
            for (n, m) in Self.moves.enumerated() {
                step = n
                suite.speaker.say("\(m.0). \(m.1)", .coaching, key: "move")
                try? await Task.sleep(for: .seconds(m.2))
                if Task.isCancelled { return }
            }
            step = -1
            context.add(Activity(kind: "posture", title: "Bewegungspause", start: began, duration: -began.timeIntervalSinceNow))
            suite.speaker.say("Fertig. Gut gemacht.", .coaching)
        }
    }
}

// MARK: balance

struct BalanceView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "balance" }, sort: \Item.created) private var goals: [Item]
    @Query private var activities: [Activity]
    @Query private var items: [Item]
    @State private var edit: Item?

    /// Sport is counted from real recordings, everything else from the marks of this week.
    static func count(_ item: Item, _ activities: [Activity]) -> Int {
        let c = Calendar.current
        let marks = item["marks"].split(separator: ",").compactMap { Double($0) }.filter { c.isDate(Date(timeIntervalSince1970: $0), equalTo: Date(), toGranularity: .weekOfYear) }.count
        guard item["area"] == "Sport" else { return marks }
        return marks + Set(activities.filter { ["run", "strength", "reps", "volleyball"].contains($0.kind) && c.isDate($0.start, equalTo: Date(), toGranularity: .weekOfYear) }.map { c.startOfDay(for: $0.start) }).count
    }
    var body: some View {
        let c = Calendar.current
        Screen(title: "Balance") {
            Button("Wochenziel anlegen") { edit = Item(.balance, title: "") }.buttonStyle(BigButtonStyle(filled: true))
            if goals.isEmpty { EmptyNote(icon: "scalemass", title: "Noch kein Wochenziel", text: "Zum Beispiel zweimal Freunde treffen oder dreimal Training. Auch Erholung ist ein gutes Ziel.") }
            ForEach(goals) { g in
                let n = Self.count(g, activities), goal = max(Int(g.number), 1)
                Card {
                    HStack {
                        Ring(progress: Double(n) / Double(goal), text: "\(n)/\(goal)", size: 72)
                        Button { edit = g } label: { VStack(alignment: .leading) { Text(g.title).font(MosFont.of(18, .semibold)); Text(g["area"]).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) } }.buttonStyle(.plain)
                        Spacer()
                        Button { g["marks"] = (g["marks"].split(separator: ",").suffix(60).map(String.init) + ["\(Int(Date().timeIntervalSince1970))"]).joined(separator: ","); try? context.save(); Haptic.success() } label: { Image(systemName: "plus") }.buttonStyle(SmallButtonStyle(filled: true)).accessibilityLabel("Einmal gemacht")
                    }
                }
            }
            let w = activities.filter { c.isDate($0.start, equalTo: Date(), toGranularity: .weekOfYear) }
            let done = items.filter { ["task", "homework"].contains($0.kind) && ($0.doneAt.map { c.isDate($0, equalTo: Date(), toGranularity: .weekOfYear) } ?? false) }
            Card {
                Text("Diese Woche").font(MosFont.of(18, .semibold))
                StatGrid(stats: [Stat("Erledigt", "\(done.count)"), Stat("Davon Schule", "\(done.filter { $0.kind == "homework" }.count)"), Stat("Bewegung", Show.time(w.filter { ["run", "strength", "posture", "volleyball"].contains($0.kind) }.map(\.duration).reduce(0, +))), Stat("Lernen", Show.time(w.filter { $0.kind == "learning" }.map(\.duration).reduce(0, +)))], size: 20)
            }
            let open = items.filter { $0.kind == "homework" && !$0.done }
            if open.count > 2 { Card { Text("Schulaufgaben bündeln").font(MosFont.of(17, .semibold)); ForEach(Dictionary(grouping: open) { $0["subject"].isEmpty ? "Ohne Fach" : $0["subject"] }.sorted { $0.key < $1.key }, id: \.key) { k, v in Text("\(k): \(v.count)").font(MosFont.of(15)) }; Hint("Mit dem Tagesplaner legst du sie in einen gemeinsamen Block und hast danach frei.") } }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .balance) }
    }
}
