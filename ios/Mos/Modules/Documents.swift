import MosCore
import PDFKit
import QuickLook
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum PDFMaker {
    static func make(_ images: [UIImage]) -> Data {
        let d = PDFDocument()
        for (n, i) in images.enumerated() { if let p = PDFPage(image: i) { d.insert(p, at: n) } }
        return d.dataRepresentation() ?? Data()
    }
    static func text(_ d: PDFDocument) -> String { (0..<d.pageCount).compactMap { d.page(at: $0)?.string }.joined(separator: "\n\n") }
    static func images(_ d: PDFDocument, limit: Int = 40) -> [UIImage] {
        (0..<min(d.pageCount, limit)).compactMap { n in d.page(at: n).map { p in let b = p.bounds(for: .mediaBox); return p.thumbnail(of: CGSize(width: b.width * 2.5, height: b.height * 2.5), for: .mediaBox) } }
    }
}

struct DocumentsView: View {
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Doc> { $0.type != "audio" }, sort: \Doc.created, order: .reverse) private var docs: [Doc]
    @State private var search = ""
    @State private var folder = "Alle"
    @State private var pick = false
    @State private var busy = false
    @State private var problem: String?
    @State private var paste = ""

    var body: some View {
        Screen(title: "Dokumente") {
            ImageSource(title: "Dokument scannen") { add($0) }
            HStack {
                Button { pick = true } label: { Label("Datei importieren", systemImage: "square.and.arrow.down") }.buttonStyle(SmallButtonStyle())
                if busy { ProgressView() }
            }
            if let problem { ErrorNote(text: problem) }
            Field("Volltextsuche", text: $search)
            let f = ["Alle"] + Set(docs.map(\.folder)).filter { !$0.isEmpty }.sorted()
            if f.count > 1 { Chips(options: f, title: { $0 }, selection: $folder) }
            let l = docs.filter { (folder == "Alle" || $0.folder == folder) && Search.matches(search, $0.title, $0.text, $0.tags, $0.folder) }
            if l.isEmpty { EmptyNote(icon: "folder", title: search.isEmpty ? "Noch keine Dokumente" : "Nichts gefunden", text: "Scans werden durchsuchbar und lassen sich vorlesen, bearbeiten oder als Vertrag prüfen.") }
            ForEach(l) { d in
                Button { router.show(.doc(d.id)) } label: { Card { Row(icon: d.type == "pdf" ? "doc.richtext" : "doc.text", title: d.title, detail: [d.folder, Show.due(d.created), d.text.isEmpty ? "ohne Text" : ""].filter { !$0.isEmpty }.joined(separator: " · "), tint: Module.academy.tint) { if d.favorite { Image(systemName: "star.fill").foregroundStyle(MosColor.mint) } } } }.buttonStyle(.plain)
            }
            Card {
                Text("Text einfügen").font(MosFont.of(17, .semibold))
                Field("Artikel oder Notiz", text: $paste, lines: 6)
                Button("Als Dokument speichern") { context.add(Doc(title: OrderQueue.title(from: paste), type: "text", text: paste, source: "Eingabe")); paste = "" }.buttonStyle(SmallButtonStyle()).disabled(paste.isEmpty)
            }
        }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.pdf, .plainText, .image]) { r in
            do { try load(r.get()) } catch { problem = "Die Datei ließ sich nicht öffnen: \(error.localizedDescription)" }
        }
    }
    private func add(_ i: [UIImage]) {
        busy = true; problem = nil
        Task {
            do {
                let t = try await OCR.text(i)
                let d = Doc(title: t.isEmpty ? "Scan \(Show.date(Date()))" : OrderQueue.title(from: t), type: "pdf", text: t, file: try Files.save(PDFMaker.make(i), ext: "pdf"), source: "Scan")
                context.add(d)
                router.show(.doc(d.id))
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
    private func load(_ u: URL) throws {
        let d = try ImportFile.data(u), name = u.deletingPathExtension().lastPathComponent
        let type = UTType(filenameExtension: u.pathExtension)
        if type?.conforms(to: .pdf) == true {
            guard let p = PDFDocument(data: d) else { problem = "Das ist kein lesbares PDF."; return }
            if p.isLocked { problem = "Dieses PDF ist mit einem Passwort geschützt."; return }
            context.add(Doc(title: name, type: "pdf", text: PDFMaker.text(p), file: try Files.save(d, ext: "pdf"), source: "Import"))
        } else if type?.conforms(to: .image) == true, let i = UIImage(data: d) { add([i]) } else {
            context.add(Doc(title: name, type: "text", text: try ImportFile.text(u), source: "Import"))
        }
    }
}

/// One document with everything that other modules can do with it.
struct DocView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var found: [Doc]
    @State private var busy = false
    @State private var problem: String?
    @State private var confirm = false
    @State private var edit = false
    @State private var pdf: PDFTool?
    @State private var moved = false
    struct PDFTool: Identifiable { var id: UUID { doc.id }; var doc: Doc }
    init(id: UUID) { _found = Query(filter: #Predicate<Doc> { $0.id == id }) }

    var body: some View {
        if let d = found.first {
            @Bindable var doc = d
            Screen(title: d.title) {
                if let problem { ErrorNote(text: problem) }
                if d.type == "audio" { MemoPlayer(doc: d) }
                if d.type == "pdf", let f = d.file { PDFPreview(url: Files.url(f)).frame(height: 420).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                    action("Vorlesen", "headphones", !d.text.isEmpty) { suite.reader.open(d); router.open("reader") }
                    action(d.queued == nil ? "In die Warteschlange" : "Aus der Warteschlange", "text.badge.plus", !d.text.isEmpty) { d.queued = d.queued == nil ? (suite.queuedDocs.compactMap(\.queued).max() ?? 0) + 1 : nil; save() }
                    action("Vertrag prüfen", "text.magnifyingglass", !d.text.isEmpty) { UserDefaults.standard.set(d.id.uuidString, forKey: "termsDoc"); router.open("terms") }
                    action("Lernkarten", "rectangle.on.rectangle", !d.text.isEmpty) { cards(d) }
                    if d.type == "pdf" { action("PDF bearbeiten", "doc.on.doc", true) { pdf = PDFTool(doc: d) } }
                    if d.file != nil, d.type != "audio" { action("Text erkennen", "text.viewfinder", !busy) { recognise(d) } }
                    action("In den Tresor", "lock.fill", true) { protect(d) }
                    action(d.favorite ? "Kein Favorit" : "Favorit", d.favorite ? "star.slash" : "star", true) { d.favorite.toggle(); save() }
                }
                if busy { ProgressView("Text wird erkannt") }
                Card {
                    Field("Titel", text: $doc.title)
                    Field("Ordner", text: $doc.folder)
                    Field("Schlagwörter", text: $doc.tags)
                    Text("Quelle: \(d.source.isEmpty ? "unbekannt" : d.source), \(Show.date(d.created))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                }
                Card {
                    HStack { Text("Text").font(MosFont.of(18, .semibold)); Spacer(); Button(edit ? "Fertig" : "Bearbeiten") { edit.toggle(); save() }.buttonStyle(SmallButtonStyle()) }
                    if edit { TextEditor(text: $doc.text).font(MosFont.of(16)).frame(minHeight: 320).scrollContentBackground(.hidden) } else if d.text.isEmpty { Text("Kein Text vorhanden.").foregroundStyle(MosColor.secondary) } else { Text(d.text.prefix(20_000)).font(MosFont.of(16)).textSelection(.enabled) }
                }
                if let f = d.file { ShareLink(item: Files.url(f)) { Label("Datei teilen", systemImage: "square.and.arrow.up") }.buttonStyle(SmallButtonStyle()) }
                if !d.text.isEmpty { ExportButton("Text exportieren") { try Files.write(d.text, as: d.title + ".txt") } }
                Button("Dokument löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            }
            .onDisappear { save() }
            .sheet(item: $pdf) { PDFWorkshop(doc: $0.doc) }
            .confirmationDialog("Dokument endgültig löschen?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) { Files.delete(d.file); if suite.reader.doc === d { suite.reader.close() }; context.delete(d); save(); dismiss() }
            }
        } else if moved { EmptyNote(icon: "lock.fill", title: "Im Tresor", text: "Das Dokument liegt jetzt verschlüsselt im Tresor.") } else { EmptyNote(icon: "doc", title: "Nicht mehr vorhanden", text: "Dieses Dokument wurde gelöscht.") }
    }
    private func action(_ t: String, _ i: String, _ on: Bool, _ f: @escaping () -> Void) -> some View { Button(action: f) { Label(t, systemImage: i).frame(maxWidth: .infinity) }.buttonStyle(SmallButtonStyle()).disabled(!on) }
    private func save() { try? context.save() }
    private func recognise(_ d: Doc) {
        guard let f = d.file, let p = PDFDocument(url: Files.url(f)) else { return }
        busy = true; problem = nil
        Task {
            do { let t = try await OCR.text(PDFMaker.images(p)); if t.isEmpty { problem = "Kein Text gefunden." } else { d.text = t; save() } } catch { problem = error.localizedDescription }
            busy = false
        }
    }
    /// Lines like "Begriff: Erklärung" become cards. Nothing is invented.
    private func cards(_ d: Doc) {
        let p = d.text.components(separatedBy: .newlines).compactMap { l -> (String, String)? in
            for s in [" = ", ": ", " – ", " - "] { let x = l.components(separatedBy: s); if x.count == 2, (2...60).contains(x[0].count), (2...200).contains(x[1].count) { return (x[0], x[1]) } }
            return nil
        }
        for (a, b) in p { context.insert(Flashcard(deck: d.title, front: a, back: b, language: "de")) }
        save()
        problem = p.isEmpty ? "Keine Zeilen der Form „Begriff: Erklärung“ gefunden." : nil
        if !p.isEmpty { router.open("cards") }
    }
    private func protect(_ d: Doc) {
        Task {
            do {
                try await suite.vault.unlock()
                let data = try d.file.map { try Data(contentsOf: Files.url($0)) }
                try suite.vault.add(VaultEntry(kind: d.type == "audio" ? .audio : d.file == nil ? .note : .document, title: d.title, text: d.text, folder: d.folder), file: data, ext: d.file.map { ($0 as NSString).pathExtension } ?? "")
                if suite.reader.doc === d { suite.reader.close() }
                Files.delete(d.file); moved = true; context.delete(d); save()
            } catch { problem = error.localizedDescription }
        }
    }
}

struct PDFPreview: UIViewRepresentable {
    var url: URL
    var version = 0
    func makeUIView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.document = PDFDocument(url: url); return v }
    func updateUIView(_ v: PDFView, context: Context) { if context.coordinator.version != version { context.coordinator.version = version; v.document = PDFDocument(url: url) } }
    final class C { var version = 0 }
    func makeCoordinator() -> C { C() }
}

// MARK: PDF workshop

struct PDFPickView: View {
    @Query(filter: #Predicate<Doc> { $0.type == "pdf" }, sort: \Doc.created, order: .reverse) private var docs: [Doc]
    @Environment(Router.self) private var router
    @State private var open: DocView.PDFTool?
    var body: some View {
        Screen(title: "PDF-Werkstatt") {
            if docs.isEmpty { EmptyNote(icon: "doc.on.doc", title: "Noch kein PDF", text: "Scanne oder importiere zuerst ein Dokument."); Button("Zu den Dokumenten") { router.show(.feature("documents")) }.buttonStyle(BigButtonStyle(filled: true)) }
            ForEach(docs) { d in Button { open = .init(doc: d) } label: { Card { Row(icon: "doc.richtext", title: d.title, detail: Show.due(d.created), tint: Module.academy.tint) } }.buttonStyle(.plain) }
        }
        .sheet(item: $open) { PDFWorkshop(doc: $0.doc) }
    }
}

struct PDFWorkshop: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let doc: Doc
    @Query(filter: #Predicate<Doc> { $0.type == "pdf" }) private var others: [Doc]
    @State private var pdf: PDFDocument?
    @State private var thumbs: [UIImage] = []
    @State private var picked: Set<Int> = []
    @State private var search = ""
    @State private var message: String?
    @State private var note = ""
    @State private var changed = false
    @State private var bookmarks: Set<Int> = []

    var body: some View {
        Screen(title: "PDF bearbeiten") {
            Text("\(pdf?.pageCount ?? 0) Seiten. Tippe Seiten an, dann wähle eine Aktion.").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 12) {
                ForEach(Array(thumbs.enumerated()), id: \.offset) { n, i in
                    Button { if picked.contains(n) { picked.remove(n) } else { picked.insert(n) } } label: {
                        VStack {
                            Image(uiImage: i).resizable().scaledToFit().frame(height: 120).overlay(RoundedRectangle(cornerRadius: 4).stroke(picked.contains(n) ? MosColor.mint : .clear, lineWidth: 4))
                                .overlay(alignment: .topTrailing) { if bookmarks.contains(n) { Image(systemName: "bookmark.fill").foregroundStyle(MosColor.warning).padding(4) } }
                            Text("\(n + 1)").font(MosFont.of(13))
                        }
                    }
                    .buttonStyle(.plain).accessibilityLabel("Seite \(n + 1)").accessibilityAddTraits(picked.contains(n) ? .isSelected : [])
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                tool("Drehen", "rotate.right") { for n in picked { pdf?.page(at: n)?.rotation += 90 } }
                tool("Nach vorn", "arrow.left") { move(-1) }
                tool("Nach hinten", "arrow.right") { move(1) }
                tool("Löschen", "trash", enabled: picked.count < (pdf?.pageCount ?? 0)) { for n in picked.sorted(by: >) { pdf?.removePage(at: n) }; picked = [] }
                tool("Als neues PDF", "doc.badge.plus") { extract() }
                tool("Lesezeichen", "bookmark") { for n in picked { if bookmarks.contains(n) { bookmarks.remove(n) } else { bookmarks.insert(n) } } }
            }
            Menu { ForEach(others.filter { $0 !== doc }) { o in Button(o.title) { merge(o) } } } label: { Label("Anderes PDF anhängen", systemImage: "plus.rectangle.on.rectangle") }.buttonStyle(SmallButtonStyle()).disabled(others.count < 2)
            Card {
                Text("Suchen und markieren").font(MosFont.of(17, .semibold))
                Field("Wort oder Satz", text: $search)
                HStack {
                    Button("Alle Treffer markieren") { mark(.highlight) }.buttonStyle(SmallButtonStyle())
                    Button("Unterstreichen") { mark(.underline) }.buttonStyle(SmallButtonStyle())
                }.disabled(search.count < 2)
                Field("Notiz auf der gewählten Seite", text: $note)
                Button("Notiz einfügen") { addNote() }.buttonStyle(SmallButtonStyle()).disabled(note.isEmpty || picked.isEmpty)
            }
            if let message { Text(message).font(MosFont.of(15)) }
            Button("Änderungen speichern") { save() }.buttonStyle(BigButtonStyle(filled: true)).disabled(!changed)
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear {
            if let f = doc.file { pdf = PDFDocument(url: Files.url(f)) }
            bookmarks = Set((try? JSONDecoder().decode([Int].self, from: doc.marks)) ?? [])
            refresh()
        }
    }
    private func tool(_ t: String, _ i: String, enabled: Bool = true, _ f: @escaping () -> Void) -> some View {
        Button { f(); changed = true; refresh() } label: { Label(t, systemImage: i).frame(maxWidth: .infinity) }.buttonStyle(SmallButtonStyle()).disabled(picked.isEmpty || !enabled)
    }
    private func refresh() { thumbs = pdf.map { p in (0..<p.pageCount).compactMap { p.page(at: $0)?.thumbnail(of: CGSize(width: 180, height: 240), for: .mediaBox) } } ?? [] }
    private func move(_ d: Int) {
        guard let pdf else { return }
        var new: Set<Int> = []
        for n in picked.sorted(by: { d < 0 ? $0 < $1 : $0 > $1 }) {
            let to = n + d
            if to >= 0, to < pdf.pageCount, !new.contains(to), let p = pdf.page(at: n) { pdf.removePage(at: n); pdf.insert(p, at: to); new.insert(to) } else { new.insert(n) }
        }
        picked = new
    }
    private func extract() {
        let d = PDFDocument()
        for (k, n) in picked.sorted().enumerated() { if let p = pdf?.page(at: n)?.copy() as? PDFPage { d.insert(p, at: k) } }
        if let data = d.dataRepresentation(), let f = try? Files.save(data, ext: "pdf") { context.add(Doc(title: doc.title + " (Auszug)", type: "pdf", text: PDFMaker.text(d), file: f, source: "PDF-Werkstatt", folder: doc.folder)); message = "Auszug gespeichert." }
    }
    private func merge(_ o: Doc) {
        guard let f = o.file, let b = PDFDocument(url: Files.url(f)), let pdf else { return }
        for n in 0..<b.pageCount { if let p = b.page(at: n)?.copy() as? PDFPage { pdf.insert(p, at: pdf.pageCount) } }
        changed = true; refresh(); message = "\(b.pageCount) Seiten angehängt."
    }
    private func mark(_ t: PDFAnnotationSubtype) {
        let hits = pdf?.findString(search, withOptions: .caseInsensitive) ?? []
        for h in hits { for l in h.selectionsByLine() { for p in l.pages { let a = PDFAnnotation(bounds: l.bounds(for: p), forType: t, withProperties: nil); a.color = t == .highlight ? UIColor.yellow.withAlphaComponent(0.5) : .red; p.addAnnotation(a) } } }
        message = hits.isEmpty ? "Nicht gefunden. Gescannte Seiten enthalten im PDF selbst keinen Text." : "\(hits.count) Treffer markiert."
        if !hits.isEmpty { changed = true; refresh() }
    }
    private func addNote() {
        for n in picked { if let p = pdf?.page(at: n) {
            let b = p.bounds(for: .mediaBox), a = PDFAnnotation(bounds: CGRect(x: 30, y: b.maxY - 90, width: b.width - 60, height: 60), forType: .freeText, withProperties: nil)
            a.contents = note; a.font = .systemFont(ofSize: 14); a.fontColor = .red; a.color = UIColor.white.withAlphaComponent(0.8); p.addAnnotation(a)
        } }
        note = ""; changed = true; refresh()
    }
    private func save() {
        guard let d = pdf?.dataRepresentation(), let f = try? Files.save(d, ext: "pdf") else { message = "Speichern hat nicht geklappt."; return }
        Files.delete(doc.file)
        doc.file = f
        doc.marks = (try? JSONEncoder().encode(bookmarks.sorted())) ?? Data()
        if let p = pdf { let t = PDFMaker.text(p); if t.count > 20 { doc.text = t } }
        try? context.save(); changed = false; message = "Gespeichert."
    }
}

// MARK: reader

struct ReaderView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    @Query(sort: \Doc.created, order: .reverse) private var docs: [Doc]
    var body: some View {
        @Bindable var r = suite.reader
        let queue = docs.filter { $0.queued != nil }.sorted { ($0.queued ?? 0) < ($1.queued ?? 0) }
        Screen(title: "Vorleser") {
            if let p = r.problem { ErrorNote(text: p) }
            if let d = r.doc {
                Card {
                    Text(d.title).font(MosFont.of(19, .semibold))
                    ScrollViewReader { s in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(r.sentences.enumerated()), id: \.offset) { n, t in
                                    Text(t).font(MosFont.of(19)).foregroundStyle(n == r.index ? MosColor.background : MosColor.text).padding(6)
                                        .background(n == r.index ? MosColor.mint : .clear, in: RoundedRectangle(cornerRadius: 8)).id(n).onTapGesture { r.jump(to: n) }.accessibilityAddTraits(.isButton)
                                }
                            }
                        }
                        .frame(height: 360)
                        .onChange(of: r.index) { _, i in withAnimation { s.scrollTo(i, anchor: .center) } }
                        .onAppear { s.scrollTo(r.index, anchor: .center) }
                    }
                    if !r.sentences.isEmpty { Slider(value: Binding(get: { Double(r.index) }, set: { r.jump(to: Int($0)) }), in: 0...Double(max(r.sentences.count - 1, 1))).accessibilityLabel("Position") }
                    HStack {
                        Button { r.jump(to: r.index - 1) } label: { Image(systemName: "backward.fill") }.buttonStyle(BigButtonStyle()).accessibilityLabel("Satz zurück")
                        Button { r.playing ? r.pause() : r.play() } label: { Image(systemName: r.playing ? "pause.fill" : "play.fill") }.buttonStyle(BigButtonStyle(filled: true)).accessibilityLabel(r.playing ? "Pause" : "Abspielen")
                        Button { r.jump(to: r.index + 1) } label: { Image(systemName: "forward.fill") }.buttonStyle(BigButtonStyle()).accessibilityLabel("Satz vor")
                    }
                    HStack { Text("Tempo").font(MosFont.of(15)); Slider(value: $r.rate, in: 0.35...0.65).accessibilityLabel("Tempo") }
                    Picker("Stimme", selection: $r.voice) { Text("Automatisch").tag(""); ForEach(Speaker.germanVoices, id: \.identifier) { Text($0.name).tag($0.identifier) } }.font(MosFont.of(15))
                    Button("Schließen") { r.close() }.buttonStyle(SmallButtonStyle())
                }
            }
            if !queue.isEmpty {
                SectionTitle("Warteschlange")
                ForEach(queue) { d in
                    Card { Row(icon: "text.line.first.and.arrowtriangle.forward", title: d.title, detail: d.position > 0 ? "Ab Satz \(d.position + 1)" : "", tint: Module.academy.tint) { HStack { Button { r.open(d) } label: { Image(systemName: "play.fill").frame(width: 44, height: 44) }.accessibilityLabel("Abspielen"); Button { d.queued = nil; try? context.save() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Entfernen") } } }
                }
            }
            SectionTitle("Bibliothek")
            let l = docs.filter { !$0.text.isEmpty && $0.type != "audio" }
            if l.isEmpty { EmptyNote(icon: "headphones", title: "Noch nichts zum Vorlesen", text: "Scanne eine Buchseite, importiere ein PDF oder speichere einen Artikel aus dem Browser.") }
            ForEach(l.prefix(30)) { d in Button { r.open(d) } label: { Card { Row(icon: "doc.text", title: d.title, detail: "etwa \(max(d.text.split(separator: " ").count / 150, 1)) Minuten", tint: Module.academy.tint) { Image(systemName: "play.circle.fill").font(.system(size: 26)).foregroundStyle(MosColor.mint) } } }.buttonStyle(.plain) }
            Button("Dokument hinzufügen") { router.show(.feature("documents")) }.buttonStyle(SmallButtonStyle())
            Hint("Läuft im Hintergrund und lässt sich über AirPods und Sperrbildschirm steuern.")
        }
    }
}
