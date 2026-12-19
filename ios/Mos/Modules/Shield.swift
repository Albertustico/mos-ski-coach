import AVFoundation
import CoreBluetooth
import CoreLocation
import EventKit
import MosCore
import Photos
import Speech
import SwiftData
import SwiftUI
import UserNotifications

// MARK: motion alarm

struct AlarmView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Query(filter: #Predicate<Activity> { $0.kind == "alarm" }, sort: \Activity.start, order: .reverse) private var log: [Activity]
    @State private var motion = MotionFeed()
    @State private var logic = MotionAlarmLogic()
    @State private var state = MotionAlarmLogic.State.off
    @State private var player: AVAudioPlayer?
    @State private var held = false
    @State private var test = false
    @State private var problem: String?
    @AppStorage("alarmDelay") private var delay = 10.0
    @AppStorage("alarmSensitivity") private var sensitivity = 0.3

    var body: some View {
        Group {
            if state == .off { setup } else { running }
        }
        .onChange(of: phase) { _, p in
            // without the app in front iOS stops the sensors: say so instead of pretending
            if p == .background, state != .off {
                write("Beendet, weil MO'S in den Hintergrund kam"); off()
                Notifier.now(title: "Bewegungsalarm ist aus", text: "Er funktioniert nur, solange MO'S geöffnet ist.")
            }
        }
        .onDisappear { if state != .off { write("Beendet beim Verlassen der Ansicht") }; off() }
    }

    private var setup: some View {
        Screen(title: "Bewegungsalarm") {
            if let problem { ErrorNote(text: problem) }
            if !motion.available { ErrorNote(text: "Dieses Gerät meldet keine Bewegungssensoren.") }
            Card { Row(icon: "info.circle", title: "Nur mit geöffneter App", detail: "Lege das iPhone mit offenem MO'S hin. Der Bildschirm bleibt an. Sperrst du es oder wechselst die App, geht der Alarm aus.", tint: MosColor.warning) { EmptyView() } }
            Text("Scharf nach \(Show.int(delay)) Sekunden").font(MosFont.of(16))
            Slider(value: $delay, in: 5...60, step: 5).accessibilityLabel("Verzögerung")
            Text(sensitivity < 0.35 ? "Ruhig: nur deutliche Bewegung" : sensitivity < 0.7 ? "Mittel" : "Empfindlich: mehr Fehlalarme").font(MosFont.of(16))
            Slider(value: $sensitivity, in: 0...1).accessibilityLabel("Empfindlichkeit")
            Button("Alarm aktivieren") { start(test: false) }.buttonStyle(BigButtonStyle(filled: true)).disabled(!motion.available)
            Button("Leise testen") { start(test: true) }.buttonStyle(BigButtonStyle()).disabled(!motion.available)
            Hint("Nach einer erkannten Bewegung gibt es fünf Sekunden Vorwarnung zum Entschärfen. Der Ton richtet sich nach deiner Lautstärke. Es werden keine Fotos gemacht.")
            if !log.isEmpty {
                SectionTitle("Protokoll")
                ForEach(log.prefix(20)) { a in Text("\(Show.due(a.start)) \(Show.clock(a.start)): \(a.title)").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
                Button("Protokoll löschen") { log.forEach(context.delete); try? context.save() }.buttonStyle(SmallButtonStyle())
            }
        }
    }
    private var running: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: icon).font(.system(size: 90)).foregroundStyle(isAlarm ? MosColor.warning : MosColor.mint)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in Text(title).font(MosFont.of(30, .bold)).multilineTextAlignment(.center) }
            if test { Text("Testmodus mit leisem Ton").font(MosFont.of(16)) }
            Spacer()
            Button("Mit Face ID entschärfen") { Task { do { try await Guardian.unlock("Alarm entschärfen"); write("Entschärft"); off() } catch { problem = error.localizedDescription } } }.buttonStyle(BigButtonStyle(filled: true))
            if test { Button("Test beenden") { off() }.buttonStyle(BigButtonStyle()) }
            if let problem { ErrorNote(text: problem) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.background).navigationBarBackButtonHidden(!test)
    }
    private var isAlarm: Bool { switch state { case .warning, .alarm: true; default: false } }
    private var icon: String { switch state { case .arming: "timer"; case .warning: "exclamationmark.triangle.fill"; case .alarm: "bell.and.waves.left.and.right.fill"; default: "lock.shield.fill" } }
    private var title: String {
        let now = ProcessInfo.processInfo.systemUptime
        switch state {
        case .off: return ""
        case .arming(let u): return "Scharf in \(Show.int(max(u - now, 0)))"
        case .armed: return "Scharf"
        case .warning(let u): return "Bewegung erkannt\nAlarm in \(Show.int(max(u - now, 0)))"
        case .alarm: return "Alarm"
        }
    }
    private func start(test t: Bool) {
        test = t; problem = nil
        logic = MotionAlarmLogic(sensitivity: sensitivity)
        logic.arm(at: ProcessInfo.processInfo.systemUptime, delay: t ? 3 : delay)
        state = logic.state
        UIApplication.shared.isIdleTimerDisabled = true
        motion.onSample = { s in
            guard logic.add(t: s.t, gravity: (s.grx, s.gry, s.grz), acceleration: (s.ax * s.ax + s.ay * s.ay + s.az * s.az).squareRoot()) else { return }
            state = logic.state
            switch state {
            case .armed: Haptic.success()
            case .warning: Haptic.warning(); sound(660, seconds: 0.4, pulses: 0, loops: 4, volume: 0.15)
            case .alarm: write(test ? "Testalarm" : "Alarm ausgelöst"); sound(880, seconds: 1, pulses: 3, loops: 60, volume: test ? 0.1 : 0.8)
            default: break
            }
        }
        motion.start(hz: 25)
        if !t { write("Aktiviert") }
    }
    private func sound(_ hz: Double, seconds: Double, pulses: Double, loops: Int, volume: Double) {
        if !held { do { try AudioHub.shared.acquire(.alarm); held = true } catch { problem = error.localizedDescription } }
        player?.stop()
        player = Tone.player(hz, seconds: seconds, volume: volume, pulses: pulses)
        player?.numberOfLoops = loops
        player?.play()
    }
    private func off() {
        logic.disarm(); state = .off
        player?.stop(); player = nil
        if held { held = false; AudioHub.shared.release(.alarm) }
        motion.onSample = nil; motion.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }
    private func write(_ t: String) { context.add(Activity(kind: "alarm", title: t)) }
}

// MARK: privacy

struct PrivacyView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @State private var notifications = "wird geprüft"
    @State private var confirm: Wipe?
    @State private var message: String?

    enum Wipe: String, Identifiable, CaseIterable { case activities = "Trainings und Messungen", finance = "Finanzdaten", documents = "Dokumente und Aufnahmen", places = "Orte und Haltestellen", cache = "Abrufe aus dem Internet", browser = "Browserdaten", everything = "Alle Daten in MO'S"; var id: String { rawValue } }

    static let sources: [(String, String, String)] = [
        ("The OpenSky Network", "Flugzeugpositionen. Übertragen wird der Kartenausschnitt.", "https://opensky-network.org"),
        ("Open Food Facts und Open Beauty Facts", "Produkte, Lizenz ODbL. Übertragen wird der Barcode.", "https://world.openfoodfacts.org/data"),
        ("CoinGecko", "Kryptokurse. Übertragen wird der Name der Währung.", "https://www.coingecko.com"),
        ("Frankfurter, Kurse der EZB", "Wechselkurse. Es wird nichts Persönliches übertragen.", "https://frankfurter.dev"),
        ("OpenStreetMap", "Offline-Karten, Lizenz ODbL. Download von GitHub.", "https://www.openstreetmap.org/copyright"),
        ("Apple Karten", "Weltkarte und Suche. Übertragen werden Ausschnitt und Suchtext.", "https://www.apple.com/legal/privacy/data/de/apple-maps/"),
        ("EasyList", "Filterlisten für den Browser, nur wenn du sie lädst.", "https://easylist.to"),
    ]
    var body: some View {
        let items = context.all(Item.self).count, docs = context.all(Doc.self).count
        Screen(title: "Datenschutz") {
            Card { Text("Deine Daten liegen auf diesem Gerät. MO'S hat kein Konto, keine Werbung und keine Analyse. Es gibt keinen eigenen Server.").font(MosFont.of(17)) }
            SectionTitle("Gerade aktiv")
            Card {
                let on = active
                if on.isEmpty { Text("Keine Sensoren und keine Aufnahme aktiv.").font(MosFont.of(16)) } else { ForEach(on, id: \.self) { Label($0, systemImage: "dot.radiowaves.left.and.right").font(MosFont.of(16)) } }
            }
            SectionTitle("Berechtigungen")
            Card {
                line("Kamera", Self.text(AVCaptureDevice.authorizationStatus(for: .video).rawValue))
                line("Mikrofon", AVAudioApplication.shared.recordPermission == .granted ? "Erlaubt" : AVAudioApplication.shared.recordPermission == .denied ? "Abgelehnt" : "Noch nicht gefragt")
                line("Spracherkennung", speech)
                line("Standort", location)
                line("Bluetooth", Self.text(CBManager.authorization.rawValue))
                line("Kalender", EKEventStore.authorizationStatus(for: .event) == .fullAccess ? "Erlaubt" : EKEventStore.authorizationStatus(for: .event) == .notDetermined ? "Noch nicht gefragt" : "Abgelehnt oder eingeschränkt")
                line("Fotos sichern", Self.text([.authorized: 3, .limited: 3, .denied: 2, .restricted: 1][PHPhotoLibrary.authorizationStatus(for: .addOnly)] ?? 0))
                line("Mitteilungen", notifications)
                Button("In den iOS-Einstellungen ändern") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(SmallButtonStyle())
            }
            SectionTitle("Gespeichert")
            Card {
                StatGrid(stats: [Stat("Einträge", "\(items)"), Stat("Dokumente", "\(docs)"), Stat("Buchungen", "\(context.all(Booking.self).count)"), Stat("Aktivitäten", "\(context.all(Activity.self).count)"), Stat("Dateien", ByteCountFormatter.string(fromByteCount: Files.size, countStyle: .file)), Stat("Tresor", Vault.exists ? "Eingerichtet" : "Leer")], size: 18)
                ExportButton("Alles lesbar als JSON exportieren") { try export() }
                Hint("Der Export ist nicht verschlüsselt und enthält den Tresor nicht. Für eine Sicherung nimm das Backup.")
            }
            SectionTitle("Quellen im Internet")
            ForEach(Self.sources, id: \.0) { s in Card { Text(s.0).font(MosFont.of(17, .semibold)); Text(s.1).font(MosFont.of(15)); if let u = URL(string: s.2) { Link(u.host ?? s.2, destination: u).font(MosFont.of(14)) } } }
            SectionTitle("Löschen")
            ForEach(Wipe.allCases) { w in Button(w.rawValue, role: .destructive) { confirm = w }.buttonStyle(BigButtonStyle()) }
            if let message { Text(message).font(MosFont.of(16)) }
        }
        .task {
            let s = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notifications = s == .authorized ? "Erlaubt" : s == .denied ? "Abgelehnt" : "Noch nicht gefragt"
        }
        .confirmationDialog("\(confirm?.rawValue ?? "") unwiderruflich löschen?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { w in
            Button("Endgültig löschen", role: .destructive) { wipe(w) }
        }
    }
    private func line(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b).foregroundStyle(b == "Erlaubt" ? MosColor.mint : MosColor.secondary) }.font(MosFont.of(16)) }
    /// The order of the raw values is the same for camera, Bluetooth and photos.
    private static func text(_ raw: Int) -> String { ["Noch nicht gefragt", "Eingeschränkt", "Abgelehnt", "Erlaubt"][min(max(raw, 0), 3)] }
    private var speech: String { switch SFSpeechRecognizer.authorizationStatus() { case .authorized: "Erlaubt"; case .notDetermined: "Noch nicht gefragt"; default: "Abgelehnt" } }
    private var location: String { switch suite.locator.status { case .authorizedAlways: "Immer"; case .authorizedWhenInUse: suite.locator.precise ? "Beim Benutzen" : "Beim Benutzen, ungenau"; case .notDetermined: "Noch nicht gefragt"; default: "Abgelehnt" } }
    private var active: [String] {
        var a: [String] = []
        if suite.ski.active { a.append("Skiaufzeichnung") }
        if suite.tracker.active { a.append("GPS-Aufzeichnung") }
        if suite.transit.active { a.append("Haltestellen-Wecker") }
        if !suite.locator.users.isEmpty && !suite.tracker.active && !suite.transit.active { a.append("Standort") }
        if suite.listener.listening { a.append("Spracherkennung") }
        a += AudioHub.shared.active.map { "Audio: \($0.rawValue)" }
        return a
    }
    private func export() throws -> URL {
        var c = try Backup.collect(context, media: false, vault: nil)
        c.files = [:]; c.settings = [:]; c.left = []
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let u = Files.temporary("MOS-Daten.json")
        try e.encode(c).write(to: u, options: .atomic)
        return u
    }
    private func wipe(_ w: Wipe) {
        func items(_ k: [Kind]) { for i in context.all(Item.self) where k.map(\.rawValue).contains(i.kind) { Files.delete(i.file); Notifier.cancel(i.id.uuidString); context.delete(i) } }
        switch w {
        case .activities: for a in context.all(Activity.self) { Files.delete(a.track); context.delete(a) }
        case .finance: context.all(Booking.self).forEach(context.delete); items([.goal, .account, .recurring, .deal, .coin, .share]); UserDefaults.standard.removeObject(forKey: "paper"); UserDefaults.standard.removeObject(forKey: "budgets")
        case .documents: for d in context.all(Doc.self) { Files.delete(d.file); context.delete(d) }
        case .places: items([.place, .stop, .flight])
        case .cache: Task { await Net.shared.clear() }
        case .browser: Task { await BrowserModel.shared.clearData() }
        case .everything:
            suite.tracker.stop(); suite.transit.stop(); suite.reader.close()
            context.all(Activity.self).forEach(context.delete); context.all(Booking.self).forEach(context.delete); context.all(Flashcard.self).forEach(context.delete)
            context.all(LessonItem.self).forEach(context.delete); context.all(Doc.self).forEach(context.delete); items(Kind.allCases)
            suite.ski.store.eraseRuns()
            for u in (try? FileManager.default.contentsOfDirectory(at: Files.folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
            suite.vault.destroy(); suite.bridge.unpair(); BrowserModel.shared.settings = .init()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            for k in Backup.settings { UserDefaults.standard.removeObject(forKey: k) }
            Task { await Net.shared.clear(); await BrowserModel.shared.clearData() }
        }
        do { try context.save(); message = "\(w.rawValue): gelöscht." } catch { message = error.localizedDescription }
    }
}

// MARK: contacts

struct ContactsView: View {
    @Environment(\.openURL) private var openURL
    @Query(filter: #Predicate<Item> { $0.kind == "contact" }, sort: \Item.created) private var contacts: [Item]
    @State private var edit: Item?
    @State private var call: URL?
    @AppStorage("emergencyInfo") private var info = ""

    var body: some View {
        Screen(title: "Notfallkontakte") {
            Card {
                Text("Im Notfall").font(MosFont.of(20, .bold)).foregroundStyle(MosColor.warning)
                HStack { number("112", "Notruf"); number("110", "Polizei"); number("140", "Bergrettung Österreich") }
                Hint("MO'S ruft nie von selbst an. Nach dem Tippen fragt iOS noch einmal nach. 140 gilt nur in Österreich.")
            }
            ForEach(contacts.sorted { $0.favorite && !$1.favorite }) { c in
                Card {
                    Row(icon: "person.fill", title: c.title, detail: [c["phone"], c.text].filter { !$0.isEmpty }.joined(separator: " · "), tint: Module.shield.tint) { Button { edit = c } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }.accessibilityLabel("Bearbeiten") }
                    HStack {
                        Button("Anrufen") { open("tel", c["phone"]) }.buttonStyle(SmallButtonStyle(filled: true))
                        Button("Nachricht") { open("sms", c["phone"]) }.buttonStyle(SmallButtonStyle())
                        Button("FaceTime") { open("facetime", c["phone"]) }.buttonStyle(SmallButtonStyle())
                    }.disabled(Self.clean(c["phone"]).isEmpty)
                }
            }
            if contacts.isEmpty { EmptyNote(icon: "phone", title: "Noch keine Kontakte", text: "Lege deine Eltern oder andere wichtige Menschen an.") }
            Button("Kontakt anlegen") { edit = Item(.contact, title: "") }.buttonStyle(BigButtonStyle(filled: contacts.isEmpty))
            SectionTitle("Wichtige Informationen")
            Field("Zum Beispiel Allergien, Versicherung, Adresse der Unterkunft", text: $info, lines: 8)
            Hint("Helfer sehen das nur bei entsperrtem iPhone. Trage medizinische Angaben zusätzlich im Notfallpass der Health-App ein.")
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .contact) }
    }
    private func number(_ n: String, _ t: String) -> some View { Button { open("tel", n) } label: { VStack { Text(n).font(MosFont.number(24)); Text(t).font(MosFont.of(11)).multilineTextAlignment(.center) }.frame(maxWidth: .infinity) }.buttonStyle(SmallButtonStyle()).accessibilityLabel("\(t) \(n) anrufen") }
    private static func clean(_ s: String) -> String { s.filter { $0.isNumber || $0 == "+" } }
    private func open(_ scheme: String, _ n: String) { if let u = URL(string: "\(scheme):\(Self.clean(n))") { openURL(u) } }
}
