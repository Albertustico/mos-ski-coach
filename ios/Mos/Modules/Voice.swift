import AVFoundation
import MosCore
import NaturalLanguage
import SwiftData
import SwiftUI
import Translation

// MARK: memos

struct Mark: Codable, Identifiable, Equatable { var id = UUID(); var time: Double; var title: String }

struct MemosView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Doc> { $0.type == "audio" }, sort: \Doc.created, order: .reverse) private var memos: [Doc]
    @State private var search = ""
    @State private var folder = "Alle"
    @State private var url: URL?
    @State private var began = Date()
    @State private var marks: [Mark] = []
    @State private var problem: String?

    private var folders: [String] { ["Alle"] + Set(memos.map(\.folder)).filter { !$0.isEmpty }.sorted() }
    private var recording: Bool { url != nil && suite.listener.listening }

    var body: some View {
        Screen(title: "Sprachmemos") {
            Button(recording ? "Aufnahme beenden" : "Memo aufnehmen") { recording ? suite.listener.stop() : start() }.buttonStyle(BigButtonStyle(filled: true))
            if recording {
                Card {
                    TimelineView(.periodic(from: .now, by: 1)) { c in Text(Show.time(c.date.timeIntervalSince(began))).font(MosFont.number(34)) }
                    ProgressView(value: min(suite.listener.level * 5, 1))
                    Text(suite.listener.text.isEmpty ? "Der Text erscheint beim Sprechen." : suite.listener.text).font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                    Button("Marke setzen") { marks.append(Mark(time: -began.timeIntervalSinceNow, title: "Marke \(marks.count + 1)")); Haptic.tap() }.buttonStyle(SmallButtonStyle())
                }
            }
            if let p = problem ?? suite.listener.problem { ErrorNote(text: p, settings: true) }
            Field("Suchen, auch im gesprochenen Text", text: $search)
            if folders.count > 1 { Chips(options: folders, title: { $0 }, selection: $folder) }
            let l = memos.filter { (folder == "Alle" || $0.folder == folder) && Search.matches(search, $0.title, $0.text, $0.tags) }
            if l.isEmpty { EmptyNote(icon: "recordingtape", title: "Keine Memos", text: "Deine Aufnahmen bleiben auf dem iPhone.") }
            ForEach(l) { d in Button { router.show(.doc(d.id)) } label: { Card { Row(icon: "waveform", title: d.title, detail: "\(Show.due(d.created)) · \(d.text.isEmpty ? "ohne Text" : d.text)", tint: Module.audio.tint) } }.buttonStyle(.plain) }
            Hint("Frage andere, bevor du sie aufnimmst. Für vertrauliche Memos gibt es den Tresor.")
        }
        .onDisappear { if recording { suite.listener.stop() } }
    }
    private func start() {
        problem = nil; marks = []; began = Date()
        let u = Files.temporary(UUID().uuidString + ".m4a")
        url = u
        Task {
            await suite.listener.start(autoStop: nil, record: u) { text in save(u, text) }
            if !suite.listener.listening { url = nil }
        }
    }
    private func save(_ u: URL, _ text: String) {
        url = nil
        guard let name = try? Files.adopt(u) else { problem = "Die Aufnahme ließ sich nicht speichern."; return }
        try? FileManager.default.removeItem(at: u)
        let d = Doc(title: text.isEmpty ? "Memo \(Show.clock(began))" : OrderQueue.title(from: text), type: "audio", text: text, file: name, source: "Aufnahme")
        d.marks = (try? JSONEncoder().encode(marks)) ?? Data()
        context.add(d)
    }
}

/// Player with marks for one memo, shown inside of DocView.
struct MemoPlayer: View {
    @Environment(\.modelContext) private var context
    let doc: Doc
    @State private var player = FilePlayer()
    @State private var rate: Float = 1
    @State private var busy = false
    @State private var problem: String?
    private var marks: [Mark] { (try? JSONDecoder().decode([Mark].self, from: doc.marks)) ?? [] }
    var body: some View {
        Card {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                VStack {
                    ProgressView(value: player.length > 0 ? min(player.time / player.length, 1) : 0)
                    HStack { Text(Show.time(player.time)); Spacer(); Text(Show.time(player.length)) }.font(MosFont.number(14))
                }
            }
            HStack {
                Button(player.playing ? "Stopp" : "Abspielen") { if let f = doc.file { player.toggle(f, rate: rate) } }.buttonStyle(SmallButtonStyle(filled: true))
                Menu("\(Show.decimal(Double(rate)))×") { ForEach([0.5, 0.8, 1, 1.2, 1.5, 2] as [Float], id: \.self) { r in Button("\(Show.decimal(Double(r)))×") { rate = r } } }.buttonStyle(SmallButtonStyle())
                Button("Marke") { var m = marks; m.append(Mark(time: player.time, title: "Marke \(m.count + 1)")); doc.marks = (try? JSONEncoder().encode(m)) ?? Data(); try? context.save() }.buttonStyle(SmallButtonStyle())
            }
            ForEach(marks) { m in Button { if let f = doc.file { player.toggle(f, at: m.time, rate: rate) } } label: { Label("\(m.title), \(Show.time(m.time))", systemImage: "bookmark.fill") }.font(MosFont.of(15)) }
            Button(busy ? "Text wird erkannt" : doc.text.isEmpty ? "In Text umwandeln" : "Text neu erkennen") {
                guard let f = doc.file else { return }
                busy = true; problem = nil
                Task {
                    do { doc.text = try await Listener.transcribe(Files.url(f)).text; try? context.save() } catch { problem = error.localizedDescription }
                    busy = false
                }
            }.buttonStyle(SmallButtonStyle()).disabled(busy)
            if let problem { ErrorNote(text: problem) }
        }
        .onDisappear { player.stop() }
    }
}

// MARK: translation

struct TranslateView: View {
    struct Line: Identifiable, Codable { var id = UUID(); var from: String; var to: String; var text: String; var result: String; var date = Date() }
    static let languages = [("de", "Deutsch"), ("en", "Englisch"), ("fr", "Französisch"), ("es", "Spanisch"), ("it", "Italienisch"), ("tr", "Türkisch"), ("pl", "Polnisch"), ("uk", "Ukrainisch"), ("ar", "Arabisch"), ("nl", "Niederländisch")]
    static func name(_ c: String) -> String { languages.first { $0.0 == c }?.1 ?? c }

    var body: some View {
        if #available(iOS 18.0, *) { Conversation() } else {
            Screen(title: "Übersetzung") { EmptyNote(icon: "character.bubble", title: "Braucht iOS 18", text: "Apple stellt die Übersetzung auf dem Gerät für Apps erst ab iOS 18 bereit. Alles andere in MO'S läuft ab iOS 17.") }
        }
    }
}

@available(iOS 18.0, *)
private struct Conversation: View {
    @Environment(Suite.self) private var suite
    @AppStorage("translateA") private var a = "de"
    @AppStorage("translateB") private var b = "en"
    @State private var lines: [TranslateView.Line] = (UserDefaults.standard.data(forKey: "translations").flatMap { try? JSONDecoder().decode([TranslateView.Line].self, from: $0) }) ?? []
    @State private var input = ""
    @State private var pending: TranslateView.Line?
    @State private var config: TranslationSession.Configuration?
    @State private var prepare = false
    @State private var status = ""
    @State private var problem: String?

    var body: some View {
        Screen(title: "Übersetzung") {
            HStack {
                language($a); Button { swap(&a, &b) } label: { Image(systemName: "arrow.left.arrow.right") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Sprachen tauschen"); language($b)
            }
            if !status.isEmpty { Text(status).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            HStack { speak(a, b); speak(b, a) }
            if suite.listener.listening { Text(suite.listener.text.isEmpty ? "Ich höre zu …" : suite.listener.text).font(MosFont.of(17)) }
            Field("Text in \(TranslateView.name(a))", text: $input, lines: 5)
            Button("Übersetzen") { run(input, a, b); input = "" }.buttonStyle(BigButtonStyle(filled: true)).disabled(input.isEmpty)
            Button("Sprachpaket für offline laden") { prepare = true; trigger(a, b) }.buttonStyle(SmallButtonStyle())
            if let p = problem ?? suite.listener.problem { ErrorNote(text: p) }
            ForEach(lines.reversed()) { l in
                Card {
                    Text(l.text).font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
                    Text(l.result).font(MosFont.of(21, .semibold)).frame(maxWidth: .infinity, alignment: l.from == a ? .leading : .trailing)
                    HStack {
                        Button { voice(l) } label: { Image(systemName: "speaker.wave.2.fill") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Vorlesen")
                        Button { UIPasteboard.general.string = l.result } label: { Image(systemName: "doc.on.doc") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Kopieren")
                    }
                }
            }
            if !lines.isEmpty { Button("Verlauf löschen", role: .destructive) { lines = []; store() }.buttonStyle(SmallButtonStyle()) }
            Hint("Apple übersetzt auf dem iPhone. Beim ersten Mal lädt iOS das Sprachpaket. Maschinelle Übersetzungen können Fehler enthalten.")
        }
        .translationTask(config) { s in
            do {
                if prepare { prepare = false; try await s.prepareTranslation(); await check(); return }
                guard var l = pending else { return }
                l.result = try await s.translate(l.text).targetText
                pending = nil
                lines.append(l); if lines.count > 100 { lines.removeFirst() }
                store(); voice(l)
            } catch { problem = "Die Übersetzung hat nicht geklappt: \(error.localizedDescription)" }
        }
        .task(id: a + b) { await check() }
        .onDisappear { suite.listener.cancel() }
    }
    private func language(_ s: Binding<String>) -> some View { Picker("Sprache", selection: s) { ForEach(TranslateView.languages, id: \.0) { Text($0.1).tag($0.0) } }.frame(maxWidth: .infinity) }
    private func speak(_ from: String, _ to: String) -> some View {
        Button {
            if suite.listener.listening { suite.listener.stop() } else { problem = nil; Task { await suite.listener.start(language: from, onDone: { run($0, from, to) }) } }
        } label: { Label(TranslateView.name(from), systemImage: "mic.fill") }.buttonStyle(BigButtonStyle(filled: from == a)).disabled(a == b)
    }
    private func run(_ t: String, _ from: String, _ to: String) {
        guard !t.isEmpty, from != to else { return }
        problem = nil
        pending = .init(from: from, to: to, text: t, result: "")
        trigger(from, to)
    }
    private func trigger(_ from: String, _ to: String) {
        let n = TranslationSession.Configuration(source: Locale.Language(identifier: from), target: Locale.Language(identifier: to))
        if config == n { config?.invalidate() } else { config = n }
    }
    private func check() async {
        switch await LanguageAvailability().status(from: Locale.Language(identifier: a), to: Locale.Language(identifier: b)) {
        case .installed: status = "Sprachpaket geladen, funktioniert offline."
        case .supported: status = "Sprachpaket noch nicht geladen."
        case .unsupported: status = "Diese Kombination bietet Apple nicht an."
        @unknown default: status = ""
        }
    }
    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(lines), forKey: "translations") }
    private func voice(_ l: TranslateView.Line) { TextVoice.shared.say(l.result, language: l.to) }
}

/// Speaks one text in any language: translations and vocabulary.
@MainActor
final class TextVoice: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = TextVoice()
    private let s = AVSpeechSynthesizer()
    private var held = false
    override init() { super.init(); s.delegate = self }
    func say(_ t: String, language: String, rate: Float = 0.45) {
        s.stopSpeaking(at: .immediate)
        if !held { guard (try? AudioHub.shared.acquire(.playback)) != nil else { return }; held = true }
        let u = AVSpeechUtterance(string: t)
        u.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language.prefix(2)) }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
        u.rate = rate
        s.speak(u)
    }
    nonisolated func speechSynthesizer(_ x: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { end() }
    nonisolated func speechSynthesizer(_ x: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { end() }
    nonisolated private func end() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.held, !self.s.isSpeaking else { return }
            self.held = false
            AudioHub.shared.release(.playback)
        }
    }
}

// MARK: rhetoric

struct RhetoricView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "speech" }, sort: \Item.created, order: .reverse) private var old: [Item]
    @State private var report: SpeechReport?
    @State private var began = Date()
    @State private var cards = ""
    @State private var target = 3
    @State private var mine = false

    var body: some View {
        Screen(title: "Rhetorik-Coach") {
            Card {
                Stepper("Zielzeit \(target) Minuten", value: $target, in: 1...30).font(MosFont.of(16))
                Field("Stichworte, eines pro Zeile", text: $cards, lines: 8)
            }
            if mine && suite.listener.listening {
                Card {
                    TimelineView(.periodic(from: .now, by: 1)) { c in
                        let t = c.date.timeIntervalSince(began)
                        Text("\(Show.time(t)) von \(target):00").font(MosFont.number(30)).foregroundStyle(t > Double(target) * 60 ? MosColor.warning : MosColor.mint)
                    }
                    ForEach(cards.split(separator: "\n").map(String.init), id: \.self) { Text("· " + $0).font(MosFont.of(20, .medium)) }
                }
            }
            Button(mine && suite.listener.listening ? "Vortrag beenden" : "Vortrag üben") {
                if suite.listener.listening { suite.listener.stop() } else {
                    report = nil; began = Date(); mine = true
                    Task { await suite.listener.start(autoStop: nil) { t in finish(t) } }
                }
            }.buttonStyle(BigButtonStyle(filled: true))
            if let p = suite.listener.problem { ErrorNote(text: p, settings: true) }
            if let report { result(report) }
            if !old.isEmpty {
                SectionTitle("Frühere Übungen")
                ForEach(old.prefix(10)) { i in Card { Text(i.title).font(MosFont.of(16, .semibold)); Text(i.text).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) } }
            }
            Hint("Ausgewertet werden Tempo, Pausen und Füllwörter. Ob dein Vortrag überzeugt, kann eine App nicht messen. Apple begrenzt die Spracherkennung, bei langen Vorträgen übst du am besten in Abschnitten.")
        }
        .onDisappear { if mine { suite.listener.cancel() } }
    }
    private func result(_ r: SpeechReport) -> some View {
        Card {
            StatGrid(stats: [Stat("Dauer", Show.time(r.seconds)), Stat("Wörter", "\(r.words)"), Stat("Tempo", "\(Show.int(r.wordsPerMinute)) W/min"), Stat("Pausen", "\(r.pauses)"), Stat("Längste Pause", "\(Show.decimal(r.longestPause)) s"), Stat("Füllwörter", "\(r.fillers.map(\.count).reduce(0, +))")], size: 20)
            if !r.fillers.isEmpty { Text(r.fillers.map { "„\($0.word)“ \($0.count)×" }.joined(separator: ", ")).font(MosFont.of(15)) }
            Text(r.wordsPerMinute > 160 ? "Das ist eher schnell. Setze mehr Pausen." : r.wordsPerMinute < 90 ? "Das ist ruhig. Für viele Vorträge darf es etwas flüssiger sein." : "Das Tempo ist gut verständlich.").font(MosFont.of(16, .medium))
        }
    }
    private func finish(_ t: String) {
        mine = false
        let w = suite.listener.words
        guard !w.isEmpty else { return }
        let r = SpeechReport(segments: w.map { ($0.word, $0.start, $0.duration) }, duration: -began.timeIntervalSinceNow)
        report = r
        let i = Item(.speech, title: "\(Show.due(Date())), \(Show.time(r.seconds))", text: "\(Show.int(r.wordsPerMinute)) Wörter pro Minute, \(r.fillers.map(\.count).reduce(0, +)) Füllwörter, \(r.pauses) Pausen")
        i["text"] = t
        context.add(i)
    }
}
