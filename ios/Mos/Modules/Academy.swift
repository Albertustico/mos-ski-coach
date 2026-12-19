import MosCore
import PhotosUI
import SwiftData
import SwiftUI
import Vision
import VisionKit

// MARK: text recognition

enum OCR {
    struct Line: Sendable, Equatable { var text: String; var confidence: Double; var box: CGRect }
    /// Lines from top to bottom. Runs on the device.
    static func read(_ image: UIImage) async throws -> [Line] {
        guard let cg = image.cgImage else { return [] }
        let o = CGImagePropertyOrientation(image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = .accurate
            r.recognitionLanguages = ["de-DE", "en-US"]
            r.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: cg, orientation: o).perform([r])
            return (r.results ?? []).compactMap { x in x.topCandidates(1).first.map { Line(text: $0.string, confidence: Double($0.confidence), box: x.boundingBox) } }
                .sorted { abs($0.box.midY - $1.box.midY) > 0.012 ? $0.box.midY > $1.box.midY : $0.box.minX < $1.box.minX }
        }.value
    }
    static func text(_ images: [UIImage]) async throws -> String {
        var s: [String] = []
        for i in images { s.append(try await read(i).map(\.text).joined(separator: "\n")) }
        return s.joined(separator: "\n\n")
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// Document camera of iOS with edge detection.
struct ScanCamera: UIViewControllerRepresentable {
    var done: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss
    static var supported: Bool { VNDocumentCameraViewController.isSupported }
    func makeCoordinator() -> C { C(self) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController { let v = VNDocumentCameraViewController(); v.delegate = context.coordinator; return v }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let p: ScanCamera
        init(_ p: ScanCamera) { self.p = p }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith s: VNDocumentCameraScan) { p.done((0..<s.pageCount).map { s.imageOfPage(at: $0) }); p.dismiss() }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { p.dismiss() }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { p.dismiss() }
    }
}

/// Camera and photo buttons that give pictures back.
struct ImageSource: View {
    var title = "Scannen"
    var done: ([UIImage]) -> Void
    @State private var camera = false
    @State private var photos: [PhotosPickerItem] = []
    var body: some View {
        HStack {
            if ScanCamera.supported { Button { camera = true } label: { Label(title, systemImage: "doc.viewfinder") }.buttonStyle(BigButtonStyle(filled: true)) }
            PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .images) { Label("Aus Fotos", systemImage: "photo") }.buttonStyle(BigButtonStyle(filled: !ScanCamera.supported))
        }
        .fullScreenCover(isPresented: $camera) { ScanCamera(done: done).ignoresSafeArea() }
        .onChange(of: photos) { _, p in
            guard !p.isEmpty else { return }
            Task {
                var i: [UIImage] = []
                for x in p { if let d = try? await x.loadTransferable(type: Data.self), let u = UIImage(data: d) { i.append(u) } }
                photos = []
                if !i.isEmpty { done(i) }
            }
        }
    }
}

// MARK: homework

struct HomeworkView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "homework" }, sort: \Item.created, order: .reverse) private var tasks: [Item]
    @State private var drafts: [HomeworkDraft] = []
    @State private var busy = false
    @State private var message: String?
    @State private var problem: String?
    @State private var edit: Item?
    @State private var typed = ""
    @State private var last: [UUID] = []
    @State private var image: UIImage?
    @State private var lines: [OCR.Line] = []
    @State private var picked: Set<Int> = []
    @AppStorage("autoCalendar") private var auto = false
    @AppStorage("homeworkBlock") private var block = false

    private var open: [Item] { tasks.filter { !$0.done }.sorted { ($0.moment ?? .distantFuture) < ($1.moment ?? .distantFuture) } }

    var body: some View {
        Screen(title: "Hausaufgaben") {
            ImageSource(title: "Heft scannen") { read($0) }
            HStack {
                Field("Oder tippen: Mathe S. 45 Nr. 3 bis Freitag", text: $typed)
                Button("Los") { parse([(typed, 1)]); typed = "" }.buttonStyle(SmallButtonStyle(filled: true)).disabled(typed.isEmpty)
            }
            if busy { ProgressView("Text wird erkannt") }
            if let problem { ErrorNote(text: problem) }
            if let message {
                Card {
                    Text(message).font(MosFont.of(16, .medium))
                    if !last.isEmpty { Button("Rückgängig") { undo() }.buttonStyle(SmallButtonStyle()) }
                }
            }
            if let image { source(image) }
            ForEach($drafts) { $d in DraftCard(draft: $d, subjects: subjects) { drafts.removeAll { $0.id == d.id } } }
            if !drafts.isEmpty {
                Toggle("In den Kalender eintragen", isOn: $auto).font(MosFont.of(16))
                Toggle("Lernzeit am Tag davor einplanen", isOn: $block).font(MosFont.of(16))
                Button("\(drafts.count) übernehmen") { Task { await keep() } }.buttonStyle(BigButtonStyle(filled: true)).accessibilityIdentifier("accept")
                Button("Verwerfen") { drafts = []; image = nil }.buttonStyle(SmallButtonStyle())
            }
            if open.isEmpty && drafts.isEmpty { EmptyNote(icon: "checklist", title: "Keine offenen Hausaufgaben", text: "Fotografiere dein Hausaufgabenheft. MO'S erkennt Fach, Aufgabe und Abgabe und zeigt dir, wo es unsicher ist.") }
            ForEach(open) { i in ItemRow(item: i, form: .homework) { edit = i } }
            let done = tasks.filter(\.done)
            if !done.isEmpty { SectionTitle("Erledigt"); ForEach(done.prefix(8)) { i in ItemRow(item: i, form: .homework) { edit = i } } }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .homework) }
    }

    private var subjects: [String] { Array(Set(context.all(LessonItem.self).map(\.subject)).union(HomeworkParser.subjects.keys)).sorted() }

    /// The photo with the found lines. Lines can be switched off when they do not belong to the task.
    private func source(_ i: UIImage) -> some View {
        Card {
            Text("Erkannte Zeilen").font(MosFont.of(16, .semibold))
            Image(uiImage: i).resizable().scaledToFit().overlay {
                GeometryReader { g in
                    ForEach(Array(lines.enumerated()), id: \.offset) { n, l in
                        Rectangle().stroke(picked.contains(n) ? MosColor.mint : MosColor.secondary.opacity(0.5), lineWidth: 2)
                            .background(Color.white.opacity(0.001))
                            .frame(width: l.box.width * g.size.width, height: l.box.height * g.size.height)
                            .position(x: l.box.midX * g.size.width, y: (1 - l.box.midY) * g.size.height)
                            .onTapGesture { if picked.contains(n) { picked.remove(n) } else { picked.insert(n) }; parse(lines.enumerated().filter { picked.contains($0.offset) }.map { ($0.element.text, $0.element.confidence) }) }
                            .accessibilityLabel(l.text)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            Hint("Tippe auf eine Zeile, um sie auszulassen oder wieder dazuzunehmen. Das Foto wird nicht gespeichert.")
        }
    }

    private func read(_ images: [UIImage]) {
        busy = true; problem = nil; message = nil
        Task {
            do {
                var all: [OCR.Line] = []
                for i in images { all += try await OCR.read(i) }
                if images.count == 1 { image = images[0]; lines = all; picked = Set(all.indices) } else { image = nil }
                parse(all.map { ($0.text, $0.confidence) })
            } catch { problem = "Die Texterkennung hat nicht geklappt: \(error.localizedDescription)" }
            busy = false
        }
    }
    private func parse(_ l: [(String, Double)]) {
        drafts = HomeworkParser.parse(l.map { (text: $0.0, confidence: $0.1) }, timetable: context.timetable, now: Date(), calendar: .current)
        problem = drafts.isEmpty ? "Keine Aufgabe erkannt. Fotografiere näher und mit gutem Licht oder tippe die Aufgabe ein." : nil
    }

    private func keep() async {
        var new = 0, same = 0
        last = []
        for d in drafts {
            if tasks.contains(where: { HomeworkParser.same($0["subject"], $0.title, $0.due, d.subject, d.task, d.due) }) { same += 1; continue }
            let i = Item(.homework, title: d.task, text: d.source, due: d.due, minutes: d.dueMinutes)
            i["subject"] = d.subject ?? ""
            i["log"] = "Erkannt am \(Show.date(Date())) mit \(Show.int(d.confidence * 100)) % Sicherheit"
            context.insert(i)
            last.append(i.id); new += 1
            if d.due != nil { _ = await Notifier.allow(); Notifier.remind(i) }
            if auto, let due = d.due {
                do { i["event"] = try await CalendarBridge.add(title: "Abgabe: \([d.subject ?? "", d.task].filter { !$0.isEmpty }.joined(separator: ", "))", notes: d.source, date: due, minutes: d.dueMinutes) } catch { problem = error.localizedDescription }
            }
            if block, let due = d.due, let day = Calendar.current.date(byAdding: .day, value: -1, to: due), day >= Calendar.current.startOfDay(for: Date()) {
                let t = Item(.task, title: "\(d.subject ?? "Schule"): \(d.task)", due: day, minutes: 16 * 60)
                t["minutes"] = "40"; t["homework"] = i.id.uuidString
                context.insert(t); last.append(t.id)
            }
        }
        try? context.save()
        message = "\(new) \(new == 1 ? "Aufgabe" : "Aufgaben") gespeichert." + (same > 0 ? " \(same) gab es schon." : "")
        drafts = []; image = nil
        if new > 0 { Haptic.success(); suite.speaker.say(message ?? "", .normal, key: "homework") }
    }
    private func undo() {
        for i in context.all(Item.self) where last.contains(i.id) {
            if !i["event"].isEmpty { CalendarBridge.remove(i["event"]) }
            Notifier.cancel(i.id.uuidString)
            context.delete(i)
        }
        try? context.save()
        last = []; message = "Rückgängig gemacht."
    }
}

struct DraftCard: View {
    @Binding var draft: HomeworkDraft
    var subjects: [String]
    var remove: () -> Void
    var body: some View {
        Card {
            HStack {
                Picker("Fach", selection: Binding(get: { draft.subject ?? "" }, set: { draft.subject = $0.isEmpty ? nil : $0; draft.doubts.removeAll { $0.rawValue.lowercased().contains("fach") } })) {
                    Text("Fach wählen").tag("")
                    ForEach(subjects.contains(draft.subject ?? "") || draft.subject == nil ? subjects : subjects + [draft.subject ?? ""], id: \.self) { Text($0).tag($0) }
                }
                Spacer()
                Button(action: remove) { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Entfernen")
            }
            Field("Aufgabe", text: $draft.task, lines: 4)
            Toggle("Abgabe", isOn: Binding(get: { draft.due != nil }, set: { draft.due = $0 ? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) : nil }))
            if let d = draft.due { DatePicker("Tag", selection: Binding(get: { d }, set: { draft.due = $0 }), displayedComponents: .date) }
            ForEach(draft.doubts, id: \.self) { Label($0.rawValue, systemImage: "questionmark.circle.fill").font(MosFont.of(14)).foregroundStyle(MosColor.warning) }
            Text("Original: \(draft.source)").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
        .font(MosFont.of(16))
    }
}

// MARK: timetable

struct TimetableView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \LessonItem.start) private var lessons: [LessonItem]
    @AppStorage("evenIsA") private var evenIsA = true
    @State private var day = min(max(Calendar.current.component(.weekday, from: Date()), 2), 6)
    @State private var edit: LessonItem?
    private static let names = [2: "Mo", 3: "Di", 4: "Mi", 5: "Do", 6: "Fr", 7: "Sa", 1: "So"]

    var body: some View {
        let t = Timetable(lessons.map(\.lesson), evenIsA: evenIsA)
        Screen(title: "Stundenplan") {
            Chips(options: [2, 3, 4, 5, 6, 7], title: { Self.names[$0] ?? "" }, selection: $day)
            if lessons.contains(where: { $0.week != "every" }) {
                Text("Diese Woche ist \(t.kind(of: Date()) == .a ? "A" : "B")-Woche").font(MosFont.of(16, .medium))
                Toggle("Gerade Kalenderwochen sind A-Wochen", isOn: $evenIsA).font(MosFont.of(15))
            }
            let l = lessons.filter { $0.weekday == day }
            if l.isEmpty { EmptyNote(icon: "calendar.day.timeline.left", title: "Keine Stunden", text: "Mit Stundenplan weiß MO'S, wann „bis zur nächsten Stunde“ ist.") }
            ForEach(l) { x in
                Button { edit = x } label: { Card { Row(icon: "clock", title: x.subject, detail: "\(Show.minuteText(x.start)) bis \(Show.minuteText(x.end))\(x.room.isEmpty ? "" : ", Raum \(x.room)")\(x.week == "every" ? "" : ", \(x.week.uppercased())-Woche")", tint: Module.academy.tint) } }.buttonStyle(.plain)
            }
            Button("Stunde hinzufügen") {
                let s = l.last?.end ?? 480
                edit = LessonItem(subject: "", weekday: day, start: s, end: s + 45, room: "", week: .every)
            }.buttonStyle(BigButtonStyle(filled: true))
        }
        .sheet(item: $edit) { LessonEditor(lesson: $0) }
    }
}

struct LessonEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let lesson: LessonItem
    @State private var subject = ""
    @State private var room = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var week = WeekKind.every
    var body: some View {
        Screen(title: "Schulstunde") {
            Field("Fach", text: $subject)
            Field("Raum", text: $room)
            DatePicker("Beginn", selection: $start, displayedComponents: .hourAndMinute)
            DatePicker("Ende", selection: $end, displayedComponents: .hourAndMinute)
            Picker("Woche", selection: $week) { Text("Jede").tag(WeekKind.every); Text("A-Woche").tag(WeekKind.a); Text("B-Woche").tag(WeekKind.b) }.pickerStyle(.segmented)
            Button("Speichern") {
                lesson.subject = subject.trimmingCharacters(in: .whitespaces); lesson.room = room; lesson.week = week.rawValue
                lesson.start = minutes(start); lesson.end = max(minutes(end), minutes(start) + 5)
                if lesson.modelContext == nil { context.insert(lesson) }
                try? context.save(); dismiss()
            }.buttonStyle(BigButtonStyle(filled: true)).disabled(subject.trimmingCharacters(in: .whitespaces).isEmpty)
            if lesson.modelContext != nil { Button("Stunde löschen", role: .destructive) { context.delete(lesson); try? context.save(); dismiss() }.buttonStyle(BigButtonStyle()) }
            Button("Abbrechen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear {
            let d = Calendar.current.startOfDay(for: Date())
            subject = lesson.subject; room = lesson.room; week = WeekKind(rawValue: lesson.week) ?? .every
            start = d.addingTimeInterval(Double(lesson.start) * 60); end = d.addingTimeInterval(Double(lesson.end) * 60)
        }
    }
    private func minutes(_ d: Date) -> Int { let c = Calendar.current; return c.component(.hour, from: d) * 60 + c.component(.minute, from: d) }
}

// MARK: grades

struct GradesView: View {
    @Query(filter: #Predicate<Item> { $0.kind == "grade" }, sort: \Item.created, order: .reverse) private var grades: [Item]
    @State private var edit: Item?
    @AppStorage("gradeWeights") private var raw = "Klassenarbeit=50;Mündlich=50;Test=0;Projekt=0"
    private var weights: [String: Double] {
        Dictionary(raw.split(separator: ";").compactMap { p in let x = p.split(separator: "="); return x.count == 2 ? (String(x[0]), Double(x[1]) ?? 0) : nil }, uniquingKeysWith: { $1 })
    }
    private func entry(_ i: Item) -> GradeEntry { GradeEntry(value: i.number, kind: i["art"], factor: MoneyText.number(i["factor"]) ?? 1) }

    var body: some View {
        let groups = Dictionary(grouping: grades) { $0["subject"].isEmpty ? "Ohne Fach" : $0["subject"] }.sorted { $0.key < $1.key }
        Screen(title: "Noten") {
            Button("Note eintragen") { edit = Item(.grade, title: "", due: Calendar.current.startOfDay(for: Date())) }.buttonStyle(BigButtonStyle(filled: true))
            if grades.isEmpty { EmptyNote(icon: "percent", title: "Noch keine Noten", text: "Trage Noten ein, dann siehst du deinen Stand pro Fach.") }
            ForEach(groups, id: \.key) { s, l in
                Card {
                    HStack { Text(s).font(MosFont.of(18, .semibold)); Spacer(); Text(Grades.average(l.map(entry), weights: weights).map { String(format: "%.2f", locale: Locale(identifier: "de_DE"), $0) } ?? "–").font(MosFont.number(28)).foregroundStyle(MosColor.mint) }
                    ForEach(l) { i in Button { edit = i } label: { HStack { Text("\(i["art"]): \(i.title)").lineLimit(1); Spacer(); Text(i.number.formatted(.number.locale(Locale(identifier: "de_DE")))).font(MosFont.number(16)) }.font(MosFont.of(15)).frame(minHeight: 32) }.buttonStyle(.plain) }
                }
            }
            Card {
                Text("Gewichtung").font(MosFont.of(18, .semibold))
                ForEach(["Klassenarbeit", "Mündlich", "Test", "Projekt"], id: \.self) { k in
                    Stepper("\(k): \(Show.int(weights[k] ?? 0)) %", value: Binding(get: { weights[k] ?? 0 }, set: { v in var w = weights; w[k] = v; raw = w.map { "\($0.key)=\(Int($0.value))" }.sorted().joined(separator: ";") }), in: 0...100, step: 5).font(MosFont.of(16))
                }
                Hint("Nur Arten mit Noten zählen mit. Jede Schule rechnet anders. Gültig ist, was deine Lehrkraft sagt.")
            }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .grade) }
    }
}

// MARK: cards

struct CardsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Flashcard.due) private var cards: [Flashcard]
    @State private var deck = ""
    @State private var front = ""
    @State private var back = ""
    @State private var language = "en"
    @State private var learn: Session?
    @State private var pick = false
    @State private var message: String?
    @State private var paste = ""
    struct Session: Identifiable { let id = UUID(); var cards: [Flashcard]; var reverse: Bool; var title: String }

    var body: some View {
        let due = cards.filter { $0.due <= Date() }
        let decks = Dictionary(grouping: cards, by: \.deck).sorted { $0.key < $1.key }
        Screen(title: "Vokabeln und Karten") {
            Card {
                StatGrid(stats: [Stat("Fällig", "\(due.count)"), Stat("Karten", "\(cards.count)"), Stat("Schwierig", "\(cards.filter { $0.lapses >= 2 }.count)")])
                Button("Fällige lernen") { learn = Session(cards: Array(due.prefix(30)), reverse: false, title: "Fällige") }.buttonStyle(BigButtonStyle(filled: true)).disabled(due.isEmpty)
                Button("Fehlerkartei üben") { learn = Session(cards: Array(cards.filter { $0.lapses >= 2 }.shuffled().prefix(20)), reverse: false, title: "Fehlerkartei") }.buttonStyle(SmallButtonStyle()).disabled(!cards.contains { $0.lapses >= 2 })
            }
            ForEach(decks, id: \.key) { d, l in
                Card {
                    Text(d).font(MosFont.of(18, .semibold))
                    Text("\(l.count) Karten, \(l.filter { $0.interval >= 21 }.count) sicher").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    ProgressView(value: Double(l.filter { $0.interval >= 21 }.count), total: Double(max(l.count, 1)))
                    HStack {
                        Button("Üben") { learn = Session(cards: l.shuffled(), reverse: false, title: d) }.buttonStyle(SmallButtonStyle())
                        Button("Andere Richtung") { learn = Session(cards: l.shuffled(), reverse: true, title: d) }.buttonStyle(SmallButtonStyle())
                        Menu { Button("Stapel löschen", role: .destructive) { l.forEach(context.delete); try? context.save() } } label: { Image(systemName: "ellipsis") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Mehr")
                    }
                }
            }
            SectionTitle("Neue Karten")
            Card {
                Field("Stapel, zum Beispiel Unit 3", text: $deck)
                Field("Vorderseite", text: $front)
                Field("Rückseite", text: $back)
                Picker("Sprache der Rückseite", selection: $language) { ForEach(TranslateView.languages, id: \.0) { Text($0.1).tag($0.0) } }.font(MosFont.of(16))
                Button("Karte speichern") { context.add(Flashcard(deck: name, front: front, back: back, language: language)); front = ""; back = "" }.buttonStyle(BigButtonStyle(filled: true)).disabled(front.isEmpty || back.isEmpty)
            }
            Card {
                Text("Liste einfügen").font(MosFont.of(17, .semibold))
                Field("Pro Zeile: Haus = house", text: $paste, lines: 8)
                HStack {
                    Button("Übernehmen") { add(paste.split(separator: "\n").compactMap { l in ["=", "\t", ";", " - ", " – "].lazy.compactMap { s -> (String, String)? in let p = l.components(separatedBy: s); return p.count >= 2 ? (p[0], p[1]) : nil }.first }); paste = "" }.buttonStyle(SmallButtonStyle(filled: true)).disabled(paste.isEmpty)
                    Button("CSV-Datei") { pick = true }.buttonStyle(SmallButtonStyle())
                }
                if let message { Text(message).font(MosFont.of(15)) }
            }
        }
        .sheet(item: $learn) { LearnView(session: $0) }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.commaSeparatedText, .plainText]) { r in
            if let t = try? ImportFile.text(r.get()) { add(CSV.parse(t).compactMap { $0.count >= 2 ? ($0[0], $0[1]) : nil }) } else { message = "Die Datei ließ sich nicht lesen." }
        }
    }
    private var name: String { deck.trimmingCharacters(in: .whitespaces).isEmpty ? "Allgemein" : deck }
    private func add(_ p: [(String, String)]) {
        let known = Set(cards.map { $0.deck + "|" + $0.front })
        var n = 0
        for (a, b) in p.map({ ($0.trimmingCharacters(in: .whitespaces), $1.trimmingCharacters(in: .whitespaces)) }) where !a.isEmpty && !b.isEmpty && !known.contains(name + "|" + a) { context.insert(Flashcard(deck: name, front: a, back: b, language: language)); n += 1 }
        try? context.save()
        message = "\(n) Karten übernommen."
    }
}

enum ImportFile {
    /// Text of a file from the Files app. Banks often still use Latin-1.
    static func text(_ u: URL) throws -> String {
        let d = try data(u)
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
    }
    static func data(_ u: URL, limit: Int = 200_000_000) throws -> Data {
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        let n = try u.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard n <= limit else { throw NetError.tooLarge }
        return try Data(contentsOf: u)
    }
}

struct LearnView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var session: CardsView.Session
    @State private var index = 0
    @State private var answer = ""
    @State private var shown = false
    @State private var check: AnswerCheck.Result?
    @State private var right = 0
    @State private var began = Date()

    var body: some View {
        Screen(title: session.title) {
            if index < session.cards.count {
                let c = session.cards[index], q = session.reverse ? c.back : c.front, a = session.reverse ? c.front : c.back
                ProgressView(value: Double(index), total: Double(session.cards.count))
                Card {
                    Text(q).font(MosFont.of(30, .bold)).frame(maxWidth: .infinity, minHeight: 110)
                    if session.reverse { listen(c.back, c.language) }
                }
                if !shown {
                    Field("Deine Antwort", text: $answer).onSubmit { reveal(a) }
                    HStack {
                        Button("Prüfen") { reveal(a) }.buttonStyle(BigButtonStyle(filled: true))
                        Button { suite.listener.listening ? suite.listener.stop() : { Task { await suite.listener.start(language: session.reverse ? "de-DE" : c.language) { answer = $0; reveal(a) } } }() } label: { Image(systemName: suite.listener.listening ? "stop.fill" : "mic.fill") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Antwort sprechen")
                    }
                } else {
                    Card {
                        Text(a).font(MosFont.of(26, .semibold)).foregroundStyle(MosColor.mint)
                        if !session.reverse { listen(c.back, c.language) }
                        if let check, !answer.isEmpty { Text(check == .right ? "Richtig" : check == .almost ? "Fast. Achte auf die Schreibweise." : "Nicht ganz: \(answer)").font(MosFont.of(16)) }
                    }
                    Text("Wie gut wusstest du es?").font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
                    HStack {
                        grade("Nochmal", .again, c); grade("Schwer", .hard, c); grade("Gut", .good, c); grade("Leicht", .easy, c)
                    }
                }
            } else {
                EmptyNote(icon: "checkmark.seal.fill", title: "Geschafft", text: "\(right) von \(session.cards.count) gewusst.")
            }
            Button("Beenden") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onDisappear {
            suite.listener.cancel()
            if index > 0 { context.add(Activity(kind: "learning", title: "\(session.title): \(right) von \(index)", start: began, duration: -began.timeIntervalSinceNow, value: Double(right) / Double(index), count: index)) }
        }
    }
    private func reveal(_ a: String) { check = AnswerCheck.check(answer, solution: a); shown = true; if check == .right { Haptic.success() } }
    private func listen(_ t: String, _ l: String) -> some View { Button { TextVoice.shared.say(t, language: l) } label: { Label("Anhören", systemImage: "speaker.wave.2") }.buttonStyle(SmallButtonStyle()) }
    private func grade(_ t: String, _ g: CardState.Answer, _ c: Flashcard) -> some View {
        Button(t) { c.answer(g); if g != .again { right += 1 }; try? context.save(); index += 1; shown = false; answer = ""; check = nil }.buttonStyle(SmallButtonStyle(filled: (check == .right && g == .good) || (check == .wrong && g == .again)))
    }
}
