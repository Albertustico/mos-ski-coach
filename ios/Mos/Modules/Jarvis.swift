import AVFoundation
import MosCore
import MosMap
import SwiftUI

struct JarvisView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.dismiss) private var dismiss
    var embedded = false
    @State private var input = ""

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("JARVIS").font(MosFont.of(26, .bold))
                Spacer()
                Button { suite.speaker.muted.toggle() } label: { Image(systemName: suite.speaker.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                    .buttonStyle(SmallButtonStyle()).accessibilityLabel(suite.speaker.muted ? "Ansagen einschalten" : "Ansagen stumm schalten")
                if !embedded { Button("Fertig") { dismiss() }.buttonStyle(SmallButtonStyle()) }
            }
            ScrollViewReader { r in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if suite.chat.isEmpty {
                            Text("Was brauchst du?").font(MosFont.of(20, .semibold))
                            Hint("JARVIS versteht feste Befehle und beantwortet Fragen aus deinen eigenen Daten. Er läuft auf dem iPhone und ist kein freies Sprachmodell.")
                            ForEach(["Was steht heute an?", "Was habe ich heute auf?", "Erinnere mich morgen an das Trikot", "Ich habe 4,80 Euro für Essen ausgegeben", "Idee: …", "Starte Ghost Runner"], id: \.self) { s in
                                Button { s.hasPrefix("Idee") ? (input = "Idee: ") : suite.ask(s) } label: { Text(s).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(SmallButtonStyle())
                            }
                        }
                        ForEach(suite.chat) { l in
                            Text(l.text).font(MosFont.of(17))
                                .foregroundStyle(l.mine ? MosColor.background : MosColor.text)
                                .padding(14)
                                .background(l.mine ? MosColor.mint : MosColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .frame(maxWidth: .infinity, alignment: l.mine ? .trailing : .leading)
                                .id(l.id)
                        }
                    }
                }
                .onChange(of: suite.chat.count) { _, _ in if let l = suite.chat.last { withAnimation { r.scrollTo(l.id, anchor: .bottom) } } }
            }
            if suite.listener.listening {
                HStack {
                    Image(systemName: "waveform").foregroundStyle(MosColor.mint).symbolEffect(.variableColor, isActive: true)
                    Text(suite.listener.text.isEmpty ? "Ich höre zu …" : suite.listener.text).font(MosFont.of(16))
                    Spacer()
                    Text(suite.listener.offline ? "auf dem iPhone" : "über Apple").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                }
            }
            if let p = suite.listener.problem { ErrorNote(text: p, settings: true) }
            HStack {
                Field("Befehl oder Frage", text: $input).onSubmit(send).accessibilityIdentifier("command")
                Button { input.isEmpty ? listen() : send() } label: {
                    Image(systemName: suite.listener.listening ? "stop.fill" : input.isEmpty ? "mic.fill" : "arrow.up").font(.system(size: 22, weight: .bold))
                        .foregroundStyle(MosColor.background).frame(width: 54, height: 54).background(MosColor.mint, in: Circle())
                }
                .accessibilityLabel(suite.listener.listening ? "Zuhören beenden" : input.isEmpty ? "Sprechen" : "Senden").accessibilityIdentifier("send")
            }
        }
        .padding(16)
        .background(MosColor.background.ignoresSafeArea())
        .foregroundStyle(MosColor.text)
        .onDisappear { suite.listener.cancel() }
    }

    private func send() { let t = input; input = ""; suite.ask(t) }
    private func listen() {
        if suite.listener.listening { suite.listener.stop(); return }
        suite.speaker.stop()
        let wasReading = suite.reader.playing
        suite.reader.pause()
        Task {
            await suite.listener.start { t in
                suite.ask(t)
                if wasReading { suite.reader.play() }
            }
        }
    }
}

struct AppSettingsView: View {
    @Environment(Suite.self) private var suite
    @State private var size = Files.size
    @State private var sensors = false

    var body: some View {
        @Bindable var speaker = suite.speaker
        Screen(title: "Einstellungen") {
            SectionTitle("Design")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 12) {
                ForEach(ThemeMode.allCases) { m in
                    Button { withAnimation { ThemeStore.shared.mode = m } } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 4) { ForEach(Array([m.palette.background, m.palette.surface, m.palette.accent, m.palette.accent2].enumerated()), id: \.offset) { Rectangle().fill($0.element).frame(height: 26) } }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(m.title).font(MosFont.of(16, .semibold))
                            Text(m.summary).font(MosFont.of(12)).foregroundStyle(MosColor.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                        }
                        .padding(12)
                        .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ThemeStore.shared.mode == m ? MosColor.mint : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("theme-\(m.rawValue)")
                    .accessibilityAddTraits(ThemeStore.shared.mode == m ? .isSelected : [])
                }
            }
            SectionTitle("Stimme von JARVIS")
            Card {
                Picker("Stimme", selection: $speaker.settings.voice) {
                    Text("Automatisch").tag("")
                    ForEach(Speaker.germanVoices, id: \.identifier) { v in
                        Text("\(v.name)\(v.gender == .male ? ", männlich" : v.gender == .female ? ", weiblich" : "")\(v.quality == .default ? "" : ", hohe Qualität")").tag(v.identifier)
                    }
                }
                .frame(minHeight: 48)
                if Speaker.germanVoices.first?.gender != .male { Hint("Auf diesem iPhone ist keine männliche deutsche Stimme installiert. Du lädst sie kostenlos unter Einstellungen, Bedienungshilfen, Gesprochene Inhalte, Stimmen, Deutsch.") }
                slider("Tempo", $speaker.settings.rate, 0.35...0.62)
                slider("Tonhöhe", $speaker.settings.pitch, 0.6...1.4)
                slider("Lautstärke", $speaker.settings.volume, 0.2...1)
                Toggle("Ausführliche Briefings", isOn: $speaker.settings.detailed)
                Toggle("Beträge laut vorlesen", isOn: $speaker.settings.speakFinance)
                Toggle("Alle Ansagen stumm", isOn: $speaker.muted)
                Button("Stimme testen") { suite.speaker.say("Systeme bereit. Ich bin JARVIS.", .important) }.buttonStyle(SmallButtonStyle(filled: true)).disabled(suite.speaker.muted)
            }
            .font(MosFont.of(16))
            SectionTitle("Bereiche")
            ForEach([("skisetup", "Ski-Ansagen und Sensoren"), ("automation", "Autopilot und Profile"), ("privacy", "Datenschutz und Berechtigungen"), ("backup", "Backup"), ("bridge", "Claude Bridge")], id: \.0) { x in
                if let f = Feature.find(x.0) { Button { suite.router.open(x.0) } label: { Card { Row(icon: f.icon, title: x.1, detail: f.detail, tint: f.module.tint) } }.buttonStyle(.plain) }
            }
            SectionTitle("Speicher")
            Card {
                StatGrid(stats: [Stat("Dateien", Self.mb(size)), Stat("Karten", "\(Show.int(suite.ski.maps.sizeOnDisk)) MB"), Stat("Frei", Self.mb(Files.free))], size: 20)
                Button("Zwischenspeicher für Internetdaten leeren") { Task { await Net.shared.clear() } }.buttonStyle(SmallButtonStyle())
                if suite.ski.store.isTemporary { ErrorNote(text: "Die Datenbank ließ sich nicht öffnen. Neue Einträge gehen beim Schließen verloren.") }
            }
            SectionTitle("Über MO'S")
            Card {
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(MosFont.of(15))
                Text("Private App. Messwerte sind Trainingshilfen und keine Sicherheitsangaben. MO'S ersetzt keine Beratung durch Fachleute.").font(MosFont.of(14))
                Text(MosMapView.attribution).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                Text("Höhendaten: Terrain Tiles (Mapzen, AWS Open Data). Schrift in der Karte: Noto Sans (OFL). Karte: MapLibre Native (BSD). Kurse: Daten bereitgestellt von CoinGecko; Wechselkurse der EZB über Frankfurter. Produkte: Open Food Facts (ODbL). Flüge: The OpenSky Network.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }
    }
    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>) -> some View {
        HStack { Text(t).frame(width: 96, alignment: .leading); Slider(value: v, in: r).accessibilityLabel(t) }
    }
    static func mb(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

struct AutomationView: View {
    @Environment(Suite.self) private var suite
    @State private var edit = false

    var body: some View {
        Screen(title: "Autopilot") {
            SectionTitle("Aktives Profil")
            Chips(options: ContextKind.allCases, title: { $0.title }, selection: Binding(get: { suite.context }, set: { suite.set(context: $0) }))
            let table = suite.db.timetable
            let s = AutomationEngine.suggestedContext(now: Date(), calendar: .current, hasLessonNow: table.current(at: Date(), calendar: .current) != nil)
            if s != suite.context { Button("Vorschlag: Profil \(s.title) einschalten") { suite.set(context: s) }.buttonStyle(SmallButtonStyle()) }
            Hint("Im Profil Schule spricht JARVIS nur bei Alarmen.")
            SectionTitle("Regeln")
            ForEach(suite.rules) { r in
                Card {
                    Toggle(isOn: Binding(get: { r.enabled }, set: { on in
                        var all = suite.rules
                        if let i = all.firstIndex(where: { $0.id == r.id }) { all[i].enabled = on }
                        suite.set(rules: all)
                        if on { Task { _ = await Notifier.allow() } }
                    })) {
                        VStack(alignment: .leading) {
                            Text(r.name).font(MosFont.of(16, .semibold))
                            Text("Höchstens alle \(Show.time(r.cooldown))").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                        }
                    }
                    if !Suite.defaults.contains(where: { $0.name == r.name }) { Button("Regel löschen", role: .destructive) { suite.set(rules: suite.rules.filter { $0.id != r.id }) }.buttonStyle(SmallButtonStyle()) }
                }
            }
            Button("Eigene Regel anlegen") { edit = true }.buttonStyle(SmallButtonStyle(filled: true))
            Hint("iOS startet die App nicht von selbst. Zeitregeln laufen genau, solange MO'S offen ist oder eine Aufzeichnung läuft. Sonst kommt eine Mitteilung.")
            SectionTitle("Protokoll")
            if suite.automationLog.isEmpty { EmptyNote(icon: "list.bullet", title: "Noch nichts ausgelöst", text: "Hier steht, welche Regel wann gelaufen ist.") }
            ForEach(Array(suite.automationLog.prefix(20).enumerated()), id: \.offset) { _, l in
                Text("\(Show.clock(l.date)) · \(l.rule): \(l.result)").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            }
        }
        .sheet(isPresented: $edit) { RuleEditor() }
    }
}

struct RuleEditor: View {
    @Environment(Suite.self) private var suite
    @Environment(\.dismiss) private var dismiss
    private enum When: String, CaseIterable { case time = "Uhrzeit", ski = "Ski startet", run = "Lauf startet", bus = "Bus-Wecker startet", due = "Aufgabe bald fällig" }
    private enum Then: String, CaseIterable { case briefing = "Briefing", say = "Ansage", notify = "Mitteilung", theme = "Design wechseln", context = "Profil wechseln", open = "Funktion öffnen" }
    @State private var when = When.time
    @State private var then = Then.briefing
    @State private var time = Date()
    @State private var text = ""
    @State private var theme = ThemeMode.stealth
    @State private var context = ContextKind.home
    @State private var feature = "homework"

    var body: some View {
        Screen(title: "Neue Regel") {
            SectionTitle("Wenn")
            Chips(options: When.allCases, title: { $0.rawValue }, selection: $when)
            if when == .time { DatePicker("Uhrzeit", selection: $time, displayedComponents: .hourAndMinute) }
            SectionTitle("Dann")
            Chips(options: Then.allCases, title: { $0.rawValue }, selection: $then)
            switch then {
            case .say, .notify: Field("Text", text: $text)
            case .theme: Chips(options: ThemeMode.allCases, title: { $0.title }, selection: $theme)
            case .context: Chips(options: ContextKind.allCases, title: { $0.title }, selection: $context)
            case .open: Picker("Funktion", selection: $feature) { ForEach(Feature.all) { Text($0.title).tag($0.id) } }
            case .briefing: EmptyView()
            }
            Button("Regel speichern") { save() }.buttonStyle(BigButtonStyle(filled: true)).disabled((then == .say || then == .notify) && text.isEmpty)
            Button("Abbrechen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
    }

    private func save() {
        let c = Calendar.current
        let trigger: AutomationTrigger = switch when {
        case .time: .time(minutes: c.component(.hour, from: time) * 60 + c.component(.minute, from: time), weekdays: [])
        case .ski: .sessionStarted("ski")
        case .run: .sessionStarted("run")
        case .bus: .sessionStarted("bus")
        case .due: .taskDue(hoursBefore: 24)
        }
        let action: AutomationAction = switch then {
        case .briefing: .briefing
        case .say: .say(text)
        case .notify: .notify(text)
        case .theme: .switchTheme(theme.rawValue)
        case .context: .switchContext(context)
        case .open: .open(feature)
        }
        suite.set(rules: suite.rules + [AutomationRuleSpec(name: "\(when.rawValue)\(when == .time ? " " + Show.clock(time) : ""): \(then.rawValue)", trigger: trigger, action: action)])
        dismiss()
    }
}
