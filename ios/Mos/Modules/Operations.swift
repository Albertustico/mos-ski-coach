import CryptoKit
import MosCore
import Network
import Observation
import SwiftData
import SwiftUI

/// Talks to tools/claude-bridge on the own computer. Every message is sealed with the key of the pairing.
/// The bridge takes orders for allowed projects and gives back reports. It runs no commands.
@MainActor
@Observable
final class BridgeClient {
    struct Project: Codable, Identifiable, Equatable { var name: String; var open = 0, running = 0, done = 0, failed = 0; var last: Double?; var id: String { name } }
    struct Report: Codable { var id, project, title, text, status: String; var kind: String?; var order: String?; var time: Double }
    struct OrderState: Codable { var id, state: String; var note: String? }
    struct Reply: Codable { var ok: Bool; var error: String?; var computer: String?; var projects: [Project]?; var states: [OrderState]?; var reports: [Report]? }
    private struct Request: Encodable { var id = UUID().uuidString; var time = Date().timeIntervalSince1970 * 1000; var type: String; var order: ProjectOrder?; var since: Double? }
    struct Problem: LocalizedError { var errorDescription: String?; init(_ t: String) { errorDescription = t } }

    private(set) var paired: Bool
    private(set) var online: Bool?
    private(set) var busy = false
    private(set) var computer: String
    private(set) var projects: [Project]
    private(set) var queue: OrderQueue { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(queue), forKey: "orders") } }
    private(set) var problem: String?
    private(set) var log: [(date: Date, text: String)] = []
    private(set) var lastContact: Date?
    var host: String { didSet { UserDefaults.standard.set(host, forKey: "bridgeHost") } }
    var port: Int { didSet { UserDefaults.standard.set(port, forKey: "bridgePort") } }

    init() {
        let d = UserDefaults.standard
        host = d.string(forKey: "bridgeHost") ?? ""
        port = d.object(forKey: "bridgePort") as? Int ?? 47321
        computer = d.string(forKey: "bridgeComputer") ?? ""
        lastContact = d.object(forKey: "bridgeContact") as? Date
        projects = d.data(forKey: "bridgeProjects").flatMap { try? JSONDecoder().decode([Project].self, from: $0) } ?? []
        queue = d.data(forKey: "orders").flatMap { try? JSONDecoder().decode(OrderQueue.self, from: $0) } ?? OrderQueue()
        paired = d.bool(forKey: "bridgePaired")
    }

    /// The code has 26 letters and digits (128 random bits). It is typed in once and never sent.
    nonisolated static func key(from code: String) -> SymmetricKey? {
        let abc = Array("ABCDEFGHJKMNPQRSTVWXYZ0123456789")
        var bits = 0, value: UInt32 = 0, out = [UInt8]()
        let clean = code.uppercased().filter { $0.isLetter || $0.isNumber }
        guard clean.count == 26 else { return nil }
        for c in clean {
            guard let i = abc.firstIndex(of: c) else { return nil }
            value = (value << 5 | UInt32(i)) & 0xFFFF; bits += 5
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: value >> UInt32(bits))) }
        }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: out.prefix(16)), salt: Data("mos-bridge-1".utf8), info: Data("key".utf8), outputByteCount: 32)
    }
    nonisolated static func tag(_ k: SymmetricKey) -> Data { Data(SHA256.hash(data: k.withUnsafeBytes { Data($0) })).prefix(8) }

    func pair(code: String) async {
        guard let k = Self.key(from: code) else { problem = "Der Code hat 26 Zeichen. Prüfe, ob etwas fehlt."; return }
        guard !host.isEmpty else { problem = "Trage die Adresse ein, die der PC anzeigt."; return }
        do {
            let r = try await send(Request(type: "hello"), key: k)
            try Keychain.save(k.withUnsafeBytes { Data($0) }, name: "bridge", guarded: false)
            paired = true; UserDefaults.standard.set(true, forKey: "bridgePaired")
            take(r); note("Verbunden mit \(computer)")
        } catch { problem = error.localizedDescription; online = false }
    }
    func unpair() {
        Keychain.delete("bridge")
        paired = false; online = nil; projects = []; computer = ""
        for k in ["bridgePaired", "bridgeProjects", "bridgeComputer"] { UserDefaults.standard.removeObject(forKey: k) }
        note("Verbindung getrennt")
    }
    private func key() throws -> SymmetricKey {
        guard let d = try Keychain.load("bridge") else { throw Problem("Der Schlüssel der Verbindung fehlt. Kopple den PC neu.") }
        return SymmetricKey(data: d)
    }

    func enqueue(_ o: ProjectOrder) -> Bool { queue.add(o) }
    func retry(_ id: UUID) { queue.retry(id) }
    func remove(_ id: UUID) { queue.remove(id) }

    /// Sends what is waiting and fetches states and reports. Without a connection everything stays in the queue.
    func sync(since: Double) async -> Reply? {
        guard paired, !busy else { return nil }
        busy = true; defer { busy = false }
        do {
            let k = try key()
            while let o = queue.next {
                do {
                    let r = try await send(Request(type: "order", order: o), key: k)
                    if r.ok { queue.sent(o.id); note("Auftrag übertragen: \(o.title)") } else { for _ in 0..<OrderQueue.maxAttempts { queue.failed(o.id, error: r.error ?? "Abgelehnt") } }
                } catch { queue.failed(o.id, error: error.localizedDescription); throw error }
            }
            let r = try await send(Request(type: "sync", since: since), key: k)
            for s in r.states ?? [] { if let id = UUID(uuidString: s.id), s.state == "done" || s.state == "failed" { queue.finish(id, ok: s.state == "done") } }
            take(r)
            return r
        } catch {
            online = false; problem = error.localizedDescription
            note(error.localizedDescription)
            return nil
        }
    }
    private func take(_ r: Reply) {
        online = true; problem = nil; lastContact = Date()
        if let c = r.computer { computer = String(c.prefix(60)) }
        if let p = r.projects { projects = Array(p.prefix(50)) }
        let d = UserDefaults.standard
        d.set(computer, forKey: "bridgeComputer"); d.set(lastContact, forKey: "bridgeContact"); d.set(try? JSONEncoder().encode(projects), forKey: "bridgeProjects")
    }
    private func note(_ t: String) { log.insert((Date(), t), at: 0); if log.count > 50 { log.removeLast() } }

    private func send(_ q: Request, key: SymmetricKey) async throws -> Reply {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        let body = try Self.tag(key) + VaultCrypto.seal(e.encode(q), key: key, context: "mos-bridge-1 request")
        guard let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw Problem("Der Port ist ungültig.") }
        let answer = try await Wire.exchange(host: NWEndpoint.Host(host.trimmingCharacters(in: .whitespaces)), port: p, body: body)
        guard let plain = try? VaultCrypto.open(answer, key: key, context: "mos-bridge-1 response " + q.id) else { throw Problem("Die Antwort ist nicht echt. Kopple den PC neu.") }
        return try JSONDecoder().decode(Reply.self, from: plain)
    }
}

/// One request and one answer over TCP, each with its length in front.
private enum Wire {
    static func exchange(host: NWEndpoint.Host, port: NWEndpoint.Port, body: Data) async throws -> Data {
        let c = NWConnection(host: host, port: port, using: .tcp), once = Once()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<Data, Error>) in
                let end: @Sendable (Result<Data, Error>) -> Void = { r in if once.first() { c.cancel(); k.resume(with: r) } }
                let gone = BridgeClient.Problem("Der PC ist nicht erreichbar. Läuft die Bridge und seid ihr im selben WLAN?")
                c.stateUpdateHandler = { s in
                    switch s {
                    case .ready:
                        var n = UInt32(body.count).bigEndian
                        c.send(content: Data(bytes: &n, count: 4) + body, completion: .contentProcessed { if $0 != nil { end(.failure(gone)) } })
                        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { d, _, _, _ in
                            guard let d, d.count == 4 else { end(.failure(BridgeClient.Problem("Der PC lehnt die Verbindung ab. Stimmt der Code?"))); return }
                            let n = d.reduce(0) { $0 << 8 | Int($1) }
                            guard n > 0, n <= 4_000_000 else { end(.failure(gone)); return }
                            c.receive(minimumIncompleteLength: n, maximumLength: n) { d, _, _, _ in if let d, d.count == n { end(.success(d)) } else { end(.failure(gone)) } }
                        }
                    case .failed, .cancelled: end(.failure(gone))
                    default: break
                    }
                }
                c.start(queue: .global())
                DispatchQueue.global().asyncAfter(deadline: .now() + 8) { end(.failure(gone)) }
            }
        } onCancel: { c.cancel() }
    }
}

extension Suite {
    /// Stores new reports as entries and says only the most important thing.
    func syncBridge(speak: Bool = true) async {
        guard bridge.paired else { return }
        let d = UserDefaults.standard
        guard let r = await bridge.sync(since: d.double(forKey: "bridgeSince")) else { refreshIdeas(); return }
        refreshIdeas()
        let known = Set(db.items(.report).map { $0["rid"] })
        let new = (r.reports ?? []).filter { !known.contains($0.id) }
        for x in new {
            let i = Item(.report, title: String(x.title.prefix(200)), text: String(x.text.prefix(60_000)))
            i.created = Date(timeIntervalSince1970: x.time / 1000)
            i["rid"] = x.id; i["project"] = x.project; i["status"] = x.status; i["kind"] = x.kind ?? ""; i["order"] = x.order ?? ""
            db.insert(i)
        }
        try? db.save()
        if let t = (r.reports ?? []).map(\.time).max() { d.set(t, forKey: "bridgeSince") }
        guard speak, !new.isEmpty else { return }
        let failed = new.filter { $0.status == "failed" }, done = new.filter { $0.status == "done" }
        let s = if let f = failed.first { f.kind == "build" ? "Der letzte Build von \(f.project) ist fehlgeschlagen. Der Bericht ist verfügbar." : "Ein Auftrag in \(f.project) ist fehlgeschlagen. Der Bericht ist verfügbar." }
            else if done.count == 1 { "Claude hat einen Auftrag in \(done[0].project) abgeschlossen." }
            else if done.count > 1 { "\(done.count) Projektaufgaben sind abgeschlossen." }
            else { new.count == 1 ? "Es gibt einen neuen Projektbericht." : "Es gibt \(new.count) neue Projektberichte." }
        speaker.say(s, failed.isEmpty ? .normal : .important, key: "bridge")
    }
    private func refreshIdeas() {
        for i in db.items(.idea) { if let o = bridge.queue.orders.first(where: { $0.id == i.id }) { let s = IdeasView.label(o.state); if i["state"] != s { i["state"] = s }; if o.state == .done && !i.done { i.finish(true) } } }
        try? db.save()
    }
    /// The entry itself is the order, so it can never be sent twice.
    func send(idea i: Item) -> Bool {
        let ok = bridge.enqueue(ProjectOrder(id: i.id, project: i["project"], title: i.title, text: i.text, tags: i.tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }, priority: i.priority, created: i.created))
        if ok { i["state"] = IdeasView.label(.queued); try? db.save(); Task { await syncBridge() } }
        return ok
    }
}

struct IdeasView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "idea" }, sort: \Item.created, order: .reverse) private var ideas: [Item]
    @State private var text = ""
    @State private var project = UserDefaults.standard.string(forKey: "lastProject") ?? ""
    @State private var tags = ""
    @State private var priority = 1
    @State private var edit: Item?
    @State private var message: String?
    @State private var search = ""

    static func label(_ s: ProjectOrder.State) -> String { switch s { case .queued: "Wartet auf den PC"; case .sent: "Übertragen"; case .done: "Erledigt"; case .failed: "Fehlgeschlagen" } }

    var body: some View {
        let names = Array(Set(suite.bridge.projects.map(\.name) + ideas.map { $0["project"] }).subtracting([""])).sorted()
        Screen(title: "Ideen") {
            Button { if suite.listener.listening { suite.listener.stop() } else { Task { await suite.listener.start(autoStop: 4) { t in if !t.isEmpty { text = text.isEmpty ? t : text + " " + t } } } } } label: { Label(suite.listener.listening ? "Fertig" : "Idee einsprechen", systemImage: suite.listener.listening ? "stop.fill" : "mic.fill").frame(maxWidth: .infinity) }.buttonStyle(BigButtonStyle(filled: true))
            if suite.listener.listening { Text(suite.listener.text.isEmpty ? "Ich höre zu" : suite.listener.text).font(MosFont.of(18)) }
            if let p = suite.listener.problem { ErrorNote(text: p) }
            Field("Idee oder Aufgabe", text: $text, lines: 8).accessibilityIdentifier("idea-text")
            Field("Projekt", text: $project)
            if !names.isEmpty { Chips(options: names, title: { $0 }, selection: $project) }
            Field("Tags, mit Komma getrennt", text: $tags)
            Picker("Priorität", selection: $priority) { Text("Normal").tag(1); Text("Hoch").tag(2); Text("Dringend").tag(3) }.pickerStyle(.segmented)
            Button("Speichern") {
                suite.saveIdea(text, project: project, tags: tags, priority: priority)
                UserDefaults.standard.set(project, forKey: "lastProject")
                text = ""; tags = ""; priority = 1; message = "Deine neue Idee wurde gespeichert."; Haptic.success()
            }.buttonStyle(BigButtonStyle(filled: !text.isEmpty)).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("save")
            if let message { Text(message).font(MosFont.of(15)) }
            if ideas.count > 5 { Field("Suchen", text: $search) }
            ForEach(ideas.filter { Search.matches(search, $0.title, $0.text, $0.tags, $0["project"]) }) { i in
                Card {
                    Button { edit = i } label: { Row(icon: i.done ? "checkmark.circle.fill" : "lightbulb.fill", title: i.title, detail: [i["project"].isEmpty ? "Ohne Projekt" : i["project"], Show.date(i.created), i["state"] == "lokal" ? "Nur auf dem iPhone" : i["state"]].joined(separator: " · "), tint: i.priority > 1 ? MosColor.warning : Module.operations.tint) { EmptyView() } }.buttonStyle(.plain)
                    if let o = suite.bridge.queue.orders.first(where: { $0.id == i.id }) {
                        if let e = o.lastError { Text(e).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
                        if o.state == .failed { Button("Noch einmal senden") { suite.bridge.retry(i.id); Task { await suite.syncBridge() } }.buttonStyle(SmallButtonStyle()) }
                    } else if suite.bridge.paired && !i["project"].isEmpty { Button("An Claude Bridge senden") { if !suite.send(idea: i) { message = "Derselbe Auftrag wartet schon." } }.buttonStyle(SmallButtonStyle()) }
                }
            }
            if !ideas.isEmpty { ExportButton("Alle Ideen als Markdown") { try Files.write(ideas.map { "## \($0.title)\n\nProjekt: \($0["project"])  \nPriorität: \($0.priority)  \nTags: \($0.tags)  \nErstellt: \(Show.date($0.created))\n\n\($0.text)\n" }.joined(separator: "\n"), as: "Ideen.md") } }
        }
        .sheet(item: $edit) { ItemEditor(item: $0, form: .idea) }
    }
}

struct ProjectsView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "report" }, sort: \Item.created, order: .reverse) private var reports: [Item]
    @State private var search = ""
    @State private var project = ""
    @State private var open: UUID?

    var body: some View {
        let b = suite.bridge
        Screen(title: "Projekte") {
            Card {
                Row(icon: b.online == true ? "checkmark.circle.fill" : "wifi.slash", title: !b.paired ? "Kein PC gekoppelt" : b.online == true ? "Verbunden mit \(b.computer)" : b.online == false ? "PC nicht erreichbar" : "Noch nicht geprüft", detail: b.lastContact.map { "Letzter Kontakt \(Show.ago($0))" } ?? "Ohne Verbindung bleiben Ideen auf dem iPhone.", tint: b.online == true ? MosColor.mint : MosColor.secondary) { EmptyView() }
                if b.paired { Button(b.busy ? "Lädt" : "Aktualisieren") { Task { await suite.syncBridge(speak: false) } }.buttonStyle(SmallButtonStyle(filled: true)).disabled(b.busy) } else { Button("PC koppeln") { suite.router.open("bridge") }.buttonStyle(SmallButtonStyle(filled: true)) }
            }
            ForEach(b.projects) { p in
                Card {
                    Text(p.name).font(MosFont.of(19, .semibold))
                    StatGrid(stats: [Stat("Offen", "\(p.open)"), Stat("Läuft", "\(p.running)"), Stat("Fertig", "\(p.done)"), Stat("Fehler", "\(p.failed)")], size: 20)
                    if let build = reports.first(where: { $0["project"] == p.name && $0["kind"] == "build" }) { Text("Letzter gemeldeter Build: \(Self.word(build["status"])), \(Show.ago(build.created))").font(MosFont.of(15)) }
                    Text(p.last.map { "Letzte Aktivität \(Show.ago(Date(timeIntervalSince1970: $0 / 1000)))" } ?? "Noch keine Rückmeldung").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                }
            }
            SectionTitle("Berichte")
            let names = Array(Set(reports.map { $0["project"] })).sorted()
            if names.count > 1 { Chips(options: [""] + names, title: { $0.isEmpty ? "Alle" : $0 }, selection: $project) }
            if reports.isEmpty { EmptyNote(icon: "tray", title: "Noch keine Berichte", text: "Hier steht nur, was dein PC wirklich gemeldet hat.") } else { Field("Berichte durchsuchen", text: $search) }
            ForEach(reports.filter { (project.isEmpty || $0["project"] == project) && Search.matches(search, $0.title, $0.text, $0["project"]) }) { r in
                Card {
                    Button { open = open == r.id ? nil : r.id } label: { Row(icon: r["status"] == "failed" ? "xmark.octagon.fill" : r["status"] == "done" ? "checkmark.circle.fill" : "doc.text", title: r.title, detail: "\(r["project"]) · \(Self.word(r["status"])) · \(Show.ago(r.created))", tint: r["status"] == "failed" ? MosColor.warning : Module.operations.tint) { EmptyView() } }.buttonStyle(.plain)
                    if open == r.id { Text(r.text).font(MosFont.of(15)).textSelection(.enabled); Button("Löschen") { context.delete(r); try? context.save() }.buttonStyle(SmallButtonStyle()) }
                }
            }
        }
        .task { if b.paired { await suite.syncBridge(speak: false) } }
    }
    static func word(_ s: String) -> String { ["done": "fertig", "failed": "fehlgeschlagen", "running": "läuft", "info": "Info"][s] ?? s }
}

struct BridgeView: View {
    @Environment(Suite.self) private var suite
    @State private var code = ""
    @State private var confirm = false
    var body: some View {
        @Bindable var b = suite.bridge
        Screen(title: "Claude Bridge") {
            Card { Text("Ein kleiner Dienst auf deinem PC legt deine Ideen als Auftragsdatei in freigegebene Projekte und schickt Berichte zurück. Er führt keine Befehle aus und steuert den PC nicht.").font(MosFont.of(16)) }
            if b.paired {
                Card { Row(icon: "link", title: b.computer.isEmpty ? "Gekoppelt" : b.computer, detail: "\(b.host):\(b.port)\(b.lastContact.map { ", zuletzt \(Show.ago($0))" } ?? "")", tint: b.online == false ? MosColor.warning : MosColor.mint) { EmptyView() } }
                Button("Verbindung prüfen") { Task { await suite.syncBridge(speak: false) } }.buttonStyle(BigButtonStyle(filled: true)).disabled(b.busy)
                if !b.queue.orders.isEmpty {
                    SectionTitle("Warteschlange")
                    ForEach(b.queue.orders.reversed()) { o in Card { Row(icon: "tray.full", title: o.title, detail: "\(o.project) · \(IdeasView.label(o.state))\(o.attempts > 0 ? " · \(o.attempts) Versuche" : "")", tint: Module.operations.tint) { Button { b.remove(o.id) } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Aus der Warteschlange entfernen") } } }
                }
                Button("Kopplung aufheben", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            } else {
                SectionTitle("Koppeln")
                ForEach(Array(["Öffne auf dem PC den Ordner tools/claude-bridge aus dem Projekt.", "Gib ein Projekt frei: node bridge.mjs allow Name Pfad", "Erzeuge einen Code: node bridge.mjs pair iPhone", "Starte den Dienst: node bridge.mjs serve"].enumerated()), id: \.offset) { n, t in Label(t, systemImage: "\(n + 1).circle.fill").font(MosFont.of(16)) }
                Field("Adresse des PCs, zum Beispiel 192.168.178.20", text: $b.host, keyboard: .numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                Stepper("Port \(String(b.port))", value: $b.port, in: 1024...65535).font(MosFont.of(16))
                Field("Code mit 26 Zeichen", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Koppeln") { Task { await b.pair(code: code); if b.paired { code = "" } } }.buttonStyle(BigButtonStyle(filled: true)).disabled(code.count < 26)
            }
            if let p = b.problem { ErrorNote(text: p) }
            Hint("Die Verbindung geht nur im Heimnetz oder über ein VPN, das du schon hast. Öffne dafür keinen Port am Router. Unterwegs warten deine Aufträge auf dem iPhone, bis der PC wieder erreichbar ist und du MO'S öffnest.")
            if !b.log.isEmpty { SectionTitle("Protokoll"); Card { ForEach(Array(b.log.prefix(15).enumerated()), id: \.offset) { _, l in Text("\(Show.clock(l.date)) \(l.text)").font(MosFont.of(13)) } } }
        }
        .confirmationDialog("Kopplung aufheben?", isPresented: $confirm, titleVisibility: .visible) { Button("Aufheben", role: .destructive) { b.unpair() } }
    }
}
