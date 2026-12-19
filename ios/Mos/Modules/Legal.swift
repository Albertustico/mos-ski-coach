import MosCore
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum PDFText {
    static func read(_ d: Data) -> String { pages(d).joined(separator: "\n\n") }
    static func pages(_ d: Data) -> [String] { PDFDocument(data: d).map { p in (0..<p.pageCount).map { p.page(at: $0)?.string ?? "" } } ?? [] }
}

/// Findings with original text. Used for contracts and for pages of the browser.
struct TermsResult: View {
    @Environment(\.modelContext) private var context
    var title: String
    var text: String
    var source: String
    var date: Date
    var version: String?
    var old: String?
    var pages: [String] = []
    @State private var marked: Finding?
    @State private var all = false
    @State private var saved: Set<String> = []

    var body: some View {
        let f = TermsGuard.analyse(text), kinds = Dictionary(grouping: f, by: \.kind).sorted { ($0.key.weight, $0.value.count) > ($1.key.weight, $1.value.count) }
        Card {
            Text(title).font(MosFont.of(19, .semibold))
            Text("Quelle: \(source)").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).lineLimit(3)
            Text("Abgerufen am \(Show.date(date))\(version.map { ", \($0)" } ?? "")").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            Text(f.isEmpty ? "Die Regeln haben keine bekannte Klausel erkannt." : "\(f.count) Stellen zu \(kinds.count) Themen, \(kinds.filter { $0.key.weight > 1 }.count) davon besonders wichtig.").font(MosFont.of(16))
            Hint("Automatische Suche nach Formulierungen. Sie kann etwas übersehen oder falsch einordnen und ersetzt keine Rechtsberatung.")
        }
        if let old {
            let c = TermsGuard.compare(old: old, new: text)
            if !c.added.isEmpty || !c.removed.isEmpty {
                Card {
                    Text("Geändert seit dem letzten Abruf").font(MosFont.of(17, .semibold)).foregroundStyle(MosColor.warning)
                    ForEach(Array(c.added.prefix(15).enumerated()), id: \.offset) { _, s in Label(s, systemImage: "plus").font(MosFont.of(14)) }
                    ForEach(Array(c.removed.prefix(15).enumerated()), id: \.offset) { _, s in Label(s, systemImage: "minus").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
                }
            }
        }
        ForEach(kinds, id: \.key) { k, l in
            Card {
                Label(k.title, systemImage: k.weight > 1 ? "exclamationmark.triangle.fill" : "info.circle").font(MosFont.of(17, .semibold)).foregroundStyle(k.weight > 1 ? MosColor.warning : MosColor.mint)
                Text(k.hint).font(MosFont.of(15))
                ForEach(l.prefix(all ? 50 : 3)) { x in
                    Button { marked = marked == x ? nil : x } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let s = x.section { Text(s).font(MosFont.of(12, .semibold)).foregroundStyle(MosColor.secondary) }
                            Text("„\(x.quote)“").font(MosFont.of(15)).italic().multilineTextAlignment(.leading)
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityHint("Zeigt die Stelle im Text")
                    if marked == x { Text(around(x)).font(MosFont.of(14)).textSelection(.enabled) }
                }
                if l.count > 3 && !all { Button("Alle \(l.count) Stellen zeigen") { all = true }.font(MosFont.of(14)) }
                Button(saved.contains(k.rawValue) ? "Frage gespeichert" : "Als Frage merken") {
                    let i = Item(.question, title: "\(k.title): Was bedeutet das für mich?", text: l.first?.quote ?? "")
                    i["contract"] = title; i["for"] = "Eltern oder Beratung"
                    context.add(i); saved.insert(k.rawValue)
                }.buttonStyle(SmallButtonStyle()).disabled(saved.contains(k.rawValue))
            }
        }
        dates
        if !pages.isEmpty {
            let p = TermsGuard.check(pages: pages)
            Card {
                Text("Seiten").font(MosFont.of(17, .semibold))
                Text("\(p.count) Seiten").font(MosFont.of(15))
                ForEach(p.filter { $0.signature || $0.blanks > 0 }, id: \.number) { x in Text("Seite \(x.number): \([x.signature ? "mögliches Unterschriftsfeld" : "", x.blanks > 0 ? "\(x.blanks) leere Felder" : ""].filter { !$0.isEmpty }.joined(separator: ", "))").font(MosFont.of(15)) }
                let empty = pages.indices.filter { pages[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { "\($0 + 1)" }
                if !empty.isEmpty { Text("Ohne lesbaren Text: Seite \(empty.joined(separator: ", "))").font(MosFont.of(15)).foregroundStyle(MosColor.warning) }
            }
        }
    }
    @ViewBuilder private var dates: some View {
        let d = TermsGuard.deadlines(text, now: Date(), calendar: .current)
        if !d.isEmpty {
            SectionTitle("Mögliche Fristen")
            ForEach(Array(d.prefix(20).enumerated()), id: \.offset) { _, x in
                let key = "\(x.date.timeIntervalSince1970)" + x.quote
                Card {
                    Text(Show.date(x.date)).font(MosFont.of(17, .semibold))
                    Text("„\(x.quote)“").font(MosFont.of(14)).italic()
                    if !x.certain { Hint("Dieses Datum liegt in der Vergangenheit.") }
                    Button(saved.contains(key) ? "Übernommen" : "Geprüft, als Frist übernehmen") {
                        let i = Item(.deadline, title: title, text: x.quote, due: x.date)
                        i["checked"] = "ja"; i["art"] = x.quote.lowercased().contains("kündig") ? "Kündigung" : "Sonstiges"
                        context.add(i); Notifier.remind(i); saved.insert(key)
                    }.buttonStyle(SmallButtonStyle()).disabled(saved.contains(key))
                }
            }
        }
    }
    private func around(_ f: Finding) -> AttributedString {
        let ns = text as NSString, a = max(f.location - 500, 0), e = min(f.location + f.length + 500, ns.length)
        guard f.location + f.length <= ns.length else { return AttributedString(f.quote) }
        var hit = AttributedString(ns.substring(with: NSRange(location: f.location, length: f.length)))
        hit.backgroundColor = MosColor.warning.opacity(0.35)
        return AttributedString(ns.substring(with: NSRange(location: a, length: f.location - a))) + hit + AttributedString(ns.substring(with: NSRange(location: f.location + f.length, length: e - f.location - f.length)))
    }
}

struct TermsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "contract" }, sort: \Item.created, order: .reverse) private var contracts: [Item]
    @Query(sort: \Doc.created, order: .reverse) private var docs: [Doc]
    @State private var open: Open?
    @State private var paste = ""
    @State private var link = ""
    @State private var pick = false
    @State private var busy = false
    @State private var problem: String?
    @State private var records: [TermsRecord] = []

    struct Open { var title, text, source: String; var date = Date(); var version: String?; var old: String?; var pages: [String] = []; var item: Item? }

    var body: some View {
        Screen(title: "Vertrag prüfen") {
            if let o = open {
                Button("Zur Übersicht") { open = nil }.buttonStyle(SmallButtonStyle())
                if let i = o.item { ContractNotes(item: i) } else { Button("Im Vertragsarchiv speichern") { keep(o) }.buttonStyle(BigButtonStyle(filled: true)) }
                TermsResult(title: o.title, text: o.text, source: o.source, date: o.date, version: o.version, old: o.old, pages: o.pages)
            } else { inputs }
        }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.pdf, .plainText, .html, .image]) { r in
            problem = nil
            do {
                let u = try r.get(), d = try ImportFile.data(u, limit: 50_000_000), n = u.deletingPathExtension().lastPathComponent
                if d.starts(with: Data("%PDF".utf8)) { pdf(d, n) } else if let i = UIImage(data: d) { scan([i]) } else { show(Open(title: n, text: u.pathExtension.hasPrefix("htm") ? HTMLText.plain(String(decoding: d, as: UTF8.self)) : try ImportFile.text(u), source: u.lastPathComponent)) }
            } catch { problem = error.localizedDescription }
        }
        .onAppear {
            records = TermsRecord.all
            if let id = UserDefaults.standard.string(forKey: "termsDoc").flatMap(UUID.init) { UserDefaults.standard.removeObject(forKey: "termsDoc"); if let d = docs.first(where: { $0.id == id }) { show(doc: d) } }
        }
    }
    @ViewBuilder private var inputs: some View {
        ImageSource(title: "Vertrag scannen") { scan($0) }
        HStack {
            Button("Datei") { pick = true }.buttonStyle(SmallButtonStyle())
            PasteButton(payloadType: String.self) { s in DispatchQueue.main.async { paste = s.joined(separator: "\n") } }
        }
        if busy { ProgressView("Text wird gelesen") }
        if let problem { ErrorNote(text: problem) }
        Field("Text einfügen", text: $paste, lines: 8)
        Button("Text prüfen") { show(Open(title: "Eingefügter Text", text: paste, source: "Eingabe")); paste = "" }.buttonStyle(SmallButtonStyle(filled: true)).disabled(paste.count < 20)
        HStack { Field("Adresse der AGB", text: $link, keyboard: .URL).textInputAutocapitalization(.never).autocorrectionDisabled(); Button("Laden") { load() }.buttonStyle(SmallButtonStyle()).disabled(link.isEmpty || busy) }
        if !contracts.isEmpty { SectionTitle("Vertragsarchiv"); ForEach(contracts) { c in Button { show(item: c) } label: { Card { Row(icon: "doc.text.fill", title: c.title, detail: Show.date(c.created), tint: Module.legal.tint) { EmptyView() } } }.buttonStyle(.plain) } }
        if !records.isEmpty { SectionTitle("Im Browser gelesen"); ForEach(records.prefix(15)) { r in Button { show(Open(title: r.title, text: r.text, source: r.url, date: r.fetched, version: r.version, old: r.old)) } label: { Row(icon: "globe", title: r.title, detail: URL(string: r.url)?.host ?? r.url, tint: Module.legal.tint) { EmptyView() } }.buttonStyle(.plain) } }
        let d = docs.filter { $0.text.count > 100 }
        if !d.isEmpty { SectionTitle("Deine Dokumente"); ForEach(d.prefix(10)) { x in Button { show(doc: x) } label: { Row(icon: "doc", title: x.title, detail: Show.date(x.created), tint: Module.legal.tint) { EmptyView() } }.buttonStyle(.plain) } }
        Hint("MO'S kann die Bedingungen anderer Apps nicht mitlesen. Mache dort einen Screenshot oder kopiere den Text und prüfe ihn hier. Verträge unterschreibst du nur selbst, unter 18 meist mit deinen Eltern.")
    }
    private func show(_ o: Open) { if o.text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 { problem = "Hier ist zu wenig lesbarer Text." } else { problem = nil; open = o } }
    private func show(doc d: Doc, item: Item? = nil) {
        let p = d.type == "pdf" ? d.file.flatMap { try? Data(contentsOf: Files.url($0)) }.map(PDFText.pages) ?? [] : []
        show(Open(title: d.title, text: d.text, source: d.source.isEmpty ? "Eigenes Dokument" : d.source, date: d.created, pages: p, item: item))
    }
    private func show(item: Item) { if let d = docs.first(where: { $0.id.uuidString == item["doc"] }) { show(doc: d, item: item) } else { problem = "Das Dokument zu diesem Vertrag wurde gelöscht. Deine Notizen bleiben in der Suche." } }
    private func pdf(_ d: Data, _ name: String, source: String? = nil) {
        let p = PDFText.pages(d), t = p.joined(separator: "\n\n")
        if t.trimmingCharacters(in: .whitespacesAndNewlines).count > 20 { show(Open(title: name, text: t, source: source ?? name + ".pdf", pages: p)); return }
        // scanned PDF without text
        guard let doc = PDFDocument(data: d) else { problem = "Die PDF-Datei ist nicht lesbar."; return }
        scan((0..<min(doc.pageCount, 40)).compactMap { doc.page(at: $0)?.thumbnail(of: CGSize(width: 1600, height: 2200), for: .mediaBox) }, name: name)
    }
    private func scan(_ i: [UIImage], name: String = "Gescannter Vertrag") {
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do {
                var p: [String] = []
                for x in i { p.append(try await OCR.text([x])) }
                show(Open(title: name, text: p.joined(separator: "\n\n"), source: "Texterkennung, bitte mit dem Original vergleichen", pages: p))
            } catch { problem = error.localizedDescription }
        }
    }
    private func load() {
        guard let u = BrowserModel.address(link), u.host != "duckduckgo.com" else { problem = "Das ist keine vollständige Adresse."; return }
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do {
                let d = try await Net.shared.fetch(u, limit: 10_000_000)
                if d.starts(with: Data("%PDF".utf8)) { pdf(d, u.lastPathComponent, source: u.absoluteString); return }
                let r = TermsRecord.merged(url: u.absoluteString, title: u.host ?? "Bedingungen", text: HTMLText.plain(String(decoding: d, as: UTF8.self)))
                guard r.text.count > 200 else { problem = "Die Seite liefert ohne Browser keinen Text. Öffne sie im MO'S Browser und tippe dort auf die Lupe."; return }
                r.save()
                show(Open(title: r.title, text: r.text, source: r.url, date: r.fetched, version: r.version, old: r.old))
            } catch { problem = error.localizedDescription }
        }
    }
    private func keep(_ o: Open) {
        let d = Doc(title: o.title, type: "text", text: o.text, source: o.source, folder: "Verträge")
        context.insert(d)
        let i = Item(.contract, title: o.title)
        i["doc"] = d.id.uuidString
        context.add(i)
        open?.item = i
    }
}

private struct ContractNotes: View {
    @Environment(\.modelContext) private var context
    @Bindable var item: Item
    @State private var duty = ""
    @State private var confirm = false
    private static let list = ["Vollständig gelesen", "Kosten und Laufzeit verstanden", "Kündigung notiert", "Mit Eltern oder Beratung besprochen", "Kopie gespeichert"]
    var body: some View {
        let done = Set(item["checks"].split(separator: "|").map(String.init))
        Card {
            TextField("Titel", text: $item.title).font(MosFont.of(18, .semibold))
            Field("Deine Notizen", text: $item.text, lines: 8)
            ForEach(Self.list, id: \.self) { c in
                Button { var d = done; if d.contains(c) { d.remove(c) } else { d.insert(c) }; item["checks"] = d.sorted().joined(separator: "|"); try? context.save() } label: { Label(c, systemImage: done.contains(c) ? "checkmark.circle.fill" : "circle").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }.buttonStyle(.plain)
            }
            HStack { Field("Verpflichtung hinzufügen", text: $duty); Button("Anlegen") { let i = Item(.duty, title: duty); i["contract"] = item.title; context.add(i); duty = "" }.buttonStyle(SmallButtonStyle()).disabled(duty.isEmpty) }
            Button("Aus dem Archiv entfernen", role: .destructive) { confirm = true }.buttonStyle(SmallButtonStyle())
        }
        .font(MosFont.of(16))
        .confirmationDialog("Eintrag löschen? Das Dokument bleibt bei den Dokumenten.", isPresented: $confirm, titleVisibility: .visible) { Button("Löschen", role: .destructive) { context.delete(item); try? context.save() } }
    }
}

struct KnowledgeView: View {
    @State private var own = false
    @State private var search = ""
    static let words: [(String, String)] = [
        ("AGB", "Vorformulierte Vertragsbedingungen für viele Verträge. Überraschende oder unfair benachteiligende Klauseln können unwirksam sein (§§ 305 bis 310 BGB)."),
        ("Beschränkte Geschäftsfähigkeit", "Zwischen 7 und 17 Jahren brauchen die meisten Verträge die Zustimmung der Eltern (§§ 106 bis 108 BGB)."),
        ("Datenschutzerklärung", "Erklärt, welche Daten jemand warum speichert und an wen sie gehen (Art. 13 DSGVO)."),
        ("Garantie", "Freiwilliges Versprechen des Herstellers oder Händlers. Sie kommt zur gesetzlichen Gewährleistung dazu (§ 443 BGB)."),
        ("Gerichtsstand", "Ort des Gerichts, das bei Streit zuständig ist. Gegenüber Verbrauchern sind Vereinbarungen dazu stark eingeschränkt (§ 38 ZPO)."),
        ("Gewährleistung", "Gesetzliche Rechte bei Mängeln. Bei neuer Ware vom Händler verjähren sie in der Regel nach zwei Jahren (§ 438 BGB)."),
        ("Haftungsausschluss", "Klausel, mit der jemand nicht für Schäden einstehen will. Für Vorsatz und grobe Fahrlässigkeit geht das in AGB nicht (§ 309 Nr. 7 BGB)."),
        ("Kündigungsfrist", "Zeit zwischen Kündigung und Ende des Vertrags. Viele Verbraucherverträge sind nach der ersten Laufzeit monatlich kündbar (§ 309 Nr. 9 BGB)."),
        ("Mindestlaufzeit", "Zeit, in der du nicht ordentlich kündigen kannst."),
        ("Nutzungsrechte", "Erlauben anderen, deine Werke zu verwenden. Achte darauf, wofür, wie lange und ob kostenlos (§ 31 UrhG)."),
        ("Recht am eigenen Bild", "Fotos von Personen darf man meist nur mit Einwilligung veröffentlichen (§ 22 KunstUrhG)."),
        ("Schriftform und Textform", "Schriftform heißt Unterschrift auf Papier, Textform heißt lesbar gespeichert, zum Beispiel per E-Mail (§§ 126 und 126b BGB)."),
        ("Taschengeldparagraf", "Ein Kauf ist gültig, wenn du ihn vollständig mit Geld bezahlst, das dir dafür oder zur freien Verfügung überlassen wurde. Ratenkäufe und Abos fallen meist nicht darunter (§ 110 BGB)."),
        ("Widerruf", "Bei Käufen im Internet kannst du meist 14 Tage lang ohne Grund widerrufen. Es gibt Ausnahmen (§§ 312g und 355 BGB)."),
    ]
    var body: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $own) { Text("Glossar").tag(false); Text("Eigene Quellen").tag(true) }.pickerStyle(.segmented).padding(16)
            if own { ItemList(form: .source) } else {
                Screen(title: "Rechtswissen") {
                    Field("Begriff suchen", text: $search)
                    ForEach(Self.words.filter { Search.matches(search, $0.0, $0.1) }, id: \.0) { w in Card { Text(w.0).font(MosFont.of(18, .semibold)); Text(w.1).font(MosFont.of(16)) } }
                    Link("Gesetze im Originaltext: gesetze-im-internet.de", destination: URL(string: "https://www.gesetze-im-internet.de")!).font(MosFont.of(16))
                    Hint("Allgemeine Orientierung zum deutschen Recht, vereinfacht und ohne Gewähr für Aktualität. Im Einzelfall helfen Eltern, Verbraucherzentrale oder Anwältin.")
                }
            }
        }.background(MosColor.background)
    }
}
