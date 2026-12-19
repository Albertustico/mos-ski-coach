import CryptoKit
import LocalAuthentication
import MosCore
import Observation
import Security
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct VaultEntry: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case password = "Passwort", note = "Notiz", document = "Dokument", photo = "Foto", audio = "Aufnahme"
        var id: String { rawValue }
        var icon: String { switch self { case .password: "key.fill"; case .note: "note.text"; case .document: "doc.fill"; case .photo: "photo.fill"; case .audio: "waveform" } }
    }
    var id = UUID()
    var kind: Kind
    var title: String
    var text = ""
    var user = ""
    var password = ""
    var folder = ""
    var tags = ""
    var file: String?
    var ext = ""
    var created = Date()
    init(kind: Kind, title: String, text: String = "", folder: String = "") { self.kind = kind; self.title = title; self.text = text; self.folder = folder }
}

enum Keychain {
    struct Failure: LocalizedError {
        var code: OSStatus
        var errorDescription: String? {
            switch code {
            case errSecUserCanceled, errSecAuthFailed: "Nicht entsperrt."
            case errSecNotAvailable, errSecMissingEntitlement: "Der Schlüsselbund ist nicht verfügbar. Auf dem iPhone muss ein Code eingerichtet sein."
            default: "Der Schlüsselbund meldet Fehler \(code). Ist auf dem iPhone ein Code eingerichtet?"
            }
        }
    }
    private static func query(_ name: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.mos.suite", kSecAttrAccount as String: name] }

    /// `guarded`: iOS itself asks for Face ID or the code before it hands out the value.
    static func save(_ d: Data, name: String, guarded: Bool) throws {
        SecItemDelete(query(name) as CFDictionary)
        var q = query(name)
        q[kSecValueData as String] = d
        if guarded {
            var e: Unmanaged<CFError>?
            guard let a = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, &e) else { throw Failure(code: errSecParam) }
            q[kSecAttrAccessControl as String] = a
        } else { q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw Failure(code: s) }
    }
    static func load(_ name: String, reason: String? = nil) throws -> Data? {
        var q = query(name), out: CFTypeRef?
        q[kSecReturnData as String] = true
        if let reason { let c = LAContext(); c.localizedReason = reason; q[kSecUseAuthenticationContext as String] = c }
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess else { throw Failure(code: s) }
        return out as? Data
    }
    static func delete(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}

/// Entries and files are sealed with AES-256-GCM. The key is random and lies in the keychain behind Face ID or the code.
@MainActor
@Observable
final class Vault {
    private(set) var open = false
    private(set) var entries: [VaultEntry] = []
    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var temporary: [URL] = []
    var minutes = UserDefaults.standard.object(forKey: "vaultMinutes") as? Int ?? 3 { didSet { UserDefaults.standard.set(minutes, forKey: "vaultMinutes"); touch() } }

    static let folder: URL = {
        var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        // without the key of this device a copy in the iCloud backup is useless
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()
    private static var index: URL { folder.appendingPathComponent("index.sealed") }
    static var exists: Bool { FileManager.default.fileExists(atPath: index.path) }

    struct Lost: LocalizedError { var errorDescription: String? { "Der Schlüssel dieses Tresors fehlt auf dem Gerät. Das passiert nach einer Neuinstallation oder wenn der Geräte-Code entfernt wurde. Stelle den Tresor aus einem Backup wieder her." } }

    func unlock() async throws {
        if open { touch(); return }
        let found = try await Task.detached { try Keychain.load("vault", reason: "Tresor öffnen") }.value
        if let found {
            let k = SymmetricKey(data: found)
            entries = Self.exists ? try Self.read(k) : []
            key = k
        } else {
            guard !Self.exists else { throw Lost() }
            try await Guardian.unlock("Tresor einrichten")
            let k = SymmetricKey(size: .bits256)
            try Keychain.save(k.withUnsafeBytes { Data($0) }, name: "vault", guarded: true)
            key = k; entries = []
            try store()
        }
        open = true
        touch()
    }
    private static func read(_ k: SymmetricKey) throws -> [VaultEntry] {
        try JSONDecoder().decode([VaultEntry].self, from: VaultCrypto.open(Data(contentsOf: index), key: k, context: "index"))
    }
    func lock() {
        key = nil; entries = []; open = false
        timer?.invalidate()
        temporary.forEach { try? FileManager.default.removeItem(at: $0) }
        temporary = []
    }
    /// Every use starts the waiting time again.
    func touch() {
        timer?.invalidate()
        guard open else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.lock() } }
    }
    private func need() throws -> SymmetricKey { guard let key else { throw VaultError.keyMissing }; return key }
    private func store() throws {
        try VaultCrypto.seal(JSONEncoder().encode(entries), key: need(), context: "index").write(to: Self.index, options: [.atomic, .completeFileProtection])
    }
    func add(_ e: VaultEntry, file: Data?, ext: String) throws {
        var e = e
        if let file {
            let n = e.id.uuidString + ".sealed"
            try VaultCrypto.seal(file, key: need(), context: n).write(to: Self.folder.appendingPathComponent(n), options: [.atomic, .completeFileProtection])
            e.file = n; e.ext = ext
        }
        entries.append(e)
        do { try store() } catch { entries.removeLast(); throw error }
        touch()
    }
    func update(_ e: VaultEntry) throws {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
        let old = entries[i]
        entries[i] = e
        do { try store() } catch { entries[i] = old; throw error }
        touch()
    }
    func delete(_ e: VaultEntry) throws {
        let old = entries
        entries.removeAll { $0.id == e.id }
        do { try store() } catch { entries = old; throw error }
        if let f = e.file { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(f)) }
        touch()
    }
    func data(_ e: VaultEntry) throws -> Data? {
        guard let f = e.file else { return nil }
        touch()
        return try VaultCrypto.open(Data(contentsOf: Self.folder.appendingPathComponent(f)), key: need(), context: f)
    }
    /// Readable copy for sharing. It is deleted when the vault locks.
    func export(_ e: VaultEntry) throws -> URL {
        let u = Files.temporary(e.title + "." + (e.file == nil ? "txt" : e.ext))
        let d = try data(e) ?? Data([e.title, e.user, e.password, e.text].filter { !$0.isEmpty }.joined(separator: "\n").utf8)
        try d.write(to: u, options: [.atomic, .completeFileProtection])
        temporary.append(u)
        return u
    }

    // MARK: backup

    struct Package: Codable { var key: Data; var files: [String: Data] }
    func package() throws -> Package {
        let k = try need()
        var f: [String: Data] = [:]
        for u in try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil) where u.pathExtension == "sealed" { f[u.lastPathComponent] = try Data(contentsOf: u) }
        return Package(key: k.withUnsafeBytes { Data($0) }, files: f)
    }
    /// Checks everything first, then replaces the vault.
    func restore(_ p: Package) throws {
        let k = SymmetricKey(data: p.key)
        guard let i = p.files["index.sealed"] else { throw VaultError.damaged }
        _ = try VaultCrypto.open(i, key: k, context: "index")
        for (n, d) in p.files where n != "index.sealed" { _ = try VaultCrypto.open(d, key: k, context: n) }
        lock()
        try Keychain.save(p.key, name: "vault", guarded: true)
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
        for (n, d) in p.files { try d.write(to: Self.folder.appendingPathComponent((n as NSString).lastPathComponent), options: [.atomic, .completeFileProtection]) }
    }
    func destroy() {
        lock()
        Keychain.delete("vault")
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
    }

    static func password(length: Int = 20) -> String {
        let c = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789-_!?+=")
        var r = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in c[Int.random(in: 0..<c.count, using: &r)] })
    }
}

struct VaultView: View {
    @Environment(Suite.self) private var suite
    @State private var problem: String?
    @State private var search = ""
    @State private var kind: VaultEntry.Kind?
    @State private var folder = ""
    @State private var edit: VaultEntry?
    @State private var pick = false
    @State private var confirm = false
    private var v: Vault { suite.vault }

    var body: some View {
        Screen(title: "Tresor") {
            if let problem { ErrorNote(text: problem) }
            if !v.open {
                EmptyNote(icon: "lock.fill", title: "Verschlossen", text: "Der Inhalt ist mit AES-256 verschlüsselt. Den Schlüssel gibt iOS erst nach Face ID oder deinem Geräte-Code heraus.")
                Button(Vault.exists ? "Öffnen" : "Tresor einrichten") { Task { do { problem = nil; try await v.unlock() } catch { problem = error.localizedDescription } } }.buttonStyle(BigButtonStyle(filled: true))
                Hint("Wird MO'S gelöscht oder der Geräte-Code entfernt, ist der Schlüssel weg. Mache deshalb ein Backup mit Tresor. Kein Tresor ist unknackbar: Wer deinen Code kennt, kommt hinein.")
                if Vault.exists && problem != nil { Button("Tresor löschen und neu beginnen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle()) }
            } else { content }
        }
        .sheet(item: $edit) { e in VaultEditor(entry: e, isNew: !v.entries.contains { $0.id == e.id }) }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.item]) { r in
            run {
                let u = try r.get(), d = try ImportFile.data(u, limit: 200_000_000), image = UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false
                try v.add(VaultEntry(kind: image ? .photo : .document, title: u.deletingPathExtension().lastPathComponent), file: d, ext: u.pathExtension)
            }
        }
        .confirmationDialog("Alle Einträge im Tresor unwiderruflich löschen?", isPresented: $confirm, titleVisibility: .visible) { Button("Endgültig löschen", role: .destructive) { v.destroy(); problem = nil } }
        .onChange(of: search) { _, _ in v.touch() }
    }
    private func run(_ f: () throws -> Void) { do { problem = nil; try f() } catch { problem = error.localizedDescription } }

    @ViewBuilder private var content: some View {
        let folders = Array(Set(v.entries.map(\.folder).filter { !$0.isEmpty })).sorted()
        let l = v.entries.filter { e in (kind == nil || e.kind == kind) && (folder.isEmpty || e.folder == folder) && Search.matches(search, e.title, e.text, e.user, e.tags, e.folder) }.sorted { $0.created > $1.created }
        HStack {
            Button("Sperren") { v.lock() }.buttonStyle(SmallButtonStyle(filled: true))
            Stepper("Sperrt nach \(v.minutes) Min.", value: Binding(get: { v.minutes }, set: { v.minutes = $0 }), in: 1...30).font(MosFont.of(15))
        }
        Field("Im Tresor suchen", text: $search)
        Chips(options: [nil] + VaultEntry.Kind.allCases.map(Optional.some), title: { $0?.rawValue ?? "Alle" }, selection: $kind)
        if !folders.isEmpty { Chips(options: [""] + folders, title: { $0.isEmpty ? "Alle Ordner" : $0 }, selection: $folder) }
        HStack {
            Button("Passwort") { var e = VaultEntry(kind: .password, title: ""); e.password = Vault.password(); edit = e }.buttonStyle(SmallButtonStyle())
            Button("Notiz") { edit = VaultEntry(kind: .note, title: "") }.buttonStyle(SmallButtonStyle())
            Button("Datei") { pick = true }.buttonStyle(SmallButtonStyle())
        }
        ImageSource(title: "Foto in den Tresor") { images in run { for i in images { if let d = i.jpegData(compressionQuality: 0.9) { try v.add(VaultEntry(kind: .photo, title: "Foto \(Show.date(Date()))"), file: d, ext: "jpg") } } } }
        if l.isEmpty { EmptyNote(icon: "tray", title: "Nichts hier", text: "Lege einen Eintrag an oder importiere eine Datei.") }
        ForEach(l) { e in Button { edit = e } label: { Card { Row(icon: e.kind.icon, title: e.title, detail: [e.kind.rawValue, e.folder, e.user].filter { !$0.isEmpty }.joined(separator: " · "), tint: Module.shield.tint) } }.buttonStyle(.plain) }
    }
}

struct VaultEditor: View {
    @Environment(Suite.self) private var suite
    @Environment(\.dismiss) private var dismiss
    @State var entry: VaultEntry
    var isNew: Bool
    @State private var shown = false
    @State private var picture: UIImage?
    @State private var problem: String?
    @State private var confirm = false

    var body: some View {
        Screen(title: entry.kind.rawValue) {
            if let picture { Image(uiImage: picture).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20)) }
            Field("Titel", text: $entry.title).accessibilityIdentifier("title")
            if entry.kind == .password {
                Field("Benutzername", text: $entry.user).textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack {
                    Group { if shown { TextField("Passwort", text: $entry.password) } else { SecureField("Passwort", text: $entry.password) } }.font(.system(.body, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled().padding(13).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14))
                    Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye").frame(width: 44, height: 44) }.accessibilityLabel(shown ? "Verbergen" : "Anzeigen")
                }
                HStack {
                    Button("Kopieren") { UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: entry.password]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)]); Haptic.success() }.buttonStyle(SmallButtonStyle(filled: true))
                    Button("Neu erzeugen") { entry.password = Vault.password() }.buttonStyle(SmallButtonStyle())
                }
                Hint("Die Kopie verschwindet nach 60 Sekunden aus der Zwischenablage und geht nicht auf andere Geräte.")
            }
            Field("Notiz", text: $entry.text, lines: 14)
            Field("Ordner", text: $entry.folder)
            Field("Tags", text: $entry.tags)
            if let problem { ErrorNote(text: problem) }
            Button("Speichern") { run { if isNew { try suite.vault.add(entry, file: nil, ext: "") } else { try suite.vault.update(entry) }; dismiss() } }.buttonStyle(BigButtonStyle(filled: true)).disabled(entry.title.isEmpty)
            if !isNew {
                ExportButton("Unverschlüsselt teilen") { try suite.vault.export(entry) }
                Button("Löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            }
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear { if entry.kind == .photo { run { picture = try suite.vault.data(entry).flatMap(UIImage.init(data:)) } } }
        .onChange(of: suite.vault.open) { _, o in if !o { dismiss() } }
        .onChange(of: entry) { _, _ in suite.vault.touch() }
        .confirmationDialog("Eintrag endgültig löschen?", isPresented: $confirm, titleVisibility: .visible) { Button("Löschen", role: .destructive) { run { try suite.vault.delete(entry); dismiss() } } }
    }
    private func run(_ f: () throws -> Void) { do { problem = nil; try f() } catch { problem = error.localizedDescription } }
}

// MARK: backup

/// Everything of the app in one encrypted file.
enum Backup {
    struct I: Codable { var id: UUID, kind, title, text, tags: String, created: Date, due: Date?, minutes: Int?, done: Bool, doneAt: Date?, priority, amount: Int, number: Double, favorite: Bool, file: String?, extra: Data }
    struct B: Codable { var id: UUID, date: Date, cents: Int, category, note, project, source: String }
    struct C: Codable { var id: UUID, deck, front, back, language: String, due: Date, state: CardState }
    struct A: Codable { var id: UUID, kind, title: String, start: Date, duration, distance, value: Double, count: Int, note: String, track: String?, data: Data }
    struct D: Codable { var id: UUID, title, folder, tags: String, created: Date, type, text: String, file: String?, source: String, position: Int, queued: Int?, favorite: Bool, marks: Data }
    struct Content: Codable {
        var version = 1
        var created = Date()
        var app = ""
        var items: [I] = [], bookings: [B] = [], cards: [C] = [], lessons: [Lesson] = [], activities: [A] = [], docs: [D] = []
        var settings: [String: Data] = [:]
        var files: [String: Data] = [:]
        var left: [String] = []             // files that were too big
        var vault: Vault.Package?
    }
    struct Problem: LocalizedError { var errorDescription: String?; init(_ t: String) { errorDescription = t } }
    static let settings = ["theme", "area", "favorites", "recents", "hiddenCards", "cardOrder", "voice", "rules", "context", "skiBriefing", "skiSpeed", "evenIsA", "gradeWeights", "lastProject", "autoPause", "coaching", "runsPerWeek", "hudSpeech",
                           "creditLimit", "creditPerRep", "creditPaused", "repMission", "dayStart", "dayEnd", "planPause", "allergies", "budgets", "paper", "autoCalendar", "homeworkBlock", "translations", "readerRate", "readerVoice", "browser", "vaultMinutes", "orders", "alarmDelay", "alarmSensitivity", "shortPlan", "shortPerWeek", "emergencyInfo", "mathLength"]

    @MainActor static func collect(_ db: ModelContext, media: Bool, vault: Vault?) throws -> Content {
        var c = Content()
        c.app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        c.items = db.all(Item.self).map { I(id: $0.id, kind: $0.kind, title: $0.title, text: $0.text, tags: $0.tags, created: $0.created, due: $0.due, minutes: $0.minutes, done: $0.done, doneAt: $0.doneAt, priority: $0.priority, amount: $0.amount, number: $0.number, favorite: $0.favorite, file: $0.file, extra: $0.extra) }
        c.bookings = db.all(Booking.self).map { B(id: $0.id, date: $0.date, cents: $0.cents, category: $0.category, note: $0.note, project: $0.project, source: $0.source) }
        c.cards = db.all(Flashcard.self).map { C(id: $0.id, deck: $0.deck, front: $0.front, back: $0.back, language: $0.language, due: $0.due, state: $0.state) }
        c.lessons = db.all(LessonItem.self).map(\.lesson)
        c.activities = db.all(Activity.self).map { A(id: $0.id, kind: $0.kind, title: $0.title, start: $0.start, duration: $0.duration, distance: $0.distance, value: $0.value, count: $0.count, note: $0.note, track: $0.track, data: $0.data) }
        c.docs = db.all(Doc.self).map { D(id: $0.id, title: $0.title, folder: $0.folder, tags: $0.tags, created: $0.created, type: $0.type, text: $0.text, file: $0.file, source: $0.source, position: $0.position, queued: $0.queued, favorite: $0.favorite, marks: $0.marks) }
        for k in settings { if let v = UserDefaults.standard.object(forKey: k), let d = try? PropertyListSerialization.data(fromPropertyList: [v], format: .binary, options: 0) { c.settings[k] = d } }
        var total = 0
        for n in Set(c.items.compactMap(\.file) + c.activities.compactMap(\.track) + c.docs.compactMap(\.file)).sorted() {
            let big = ["mov", "mp4", "m4a", "caf", "wav"].contains((n as NSString).pathExtension)
            let size = (try? Files.url(n).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0 else { continue }
            if (big && !media) || total + size > 300_000_000 { c.left.append(n); continue }
            c.files[n] = try Data(contentsOf: Files.url(n)); total += size
        }
        c.vault = try vault?.package()
        return c
    }
    static func seal(_ c: Content, password: String) throws -> URL {
        let e = PropertyListEncoder(); e.outputFormat = .binary
        let d = try (e.encode(c) as NSData).compressed(using: .lzfse) as Data
        let u = Files.temporary("MOS-Backup-\(ISO8601DateFormatter().string(from: c.created).prefix(10)).mosbackup")
        try BackupFile.seal(d, password: password).write(to: u, options: .atomic)
        // a backup that cannot be read again is no backup
        _ = try open(Data(contentsOf: u), password: password)
        return u
    }
    static func open(_ d: Data, password: String) throws -> Content {
        do {
            let raw = try (BackupFile.open(d, password: password) as NSData).decompressed(using: .lzfse) as Data
            let c = try PropertyListDecoder().decode(Content.self, from: raw)
            guard c.version == 1 else { throw Problem("Dieses Backup stammt aus einer neueren Version von MO'S.") }
            return c
        } catch VaultError.wrongPassword { throw Problem("Das Passwort ist falsch oder die Datei wurde verändert.") } catch VaultError.unsupportedVersion { throw Problem("Dieses Backup stammt aus einer neueren Version von MO'S.") } catch let p as Problem { throw p } catch { throw Problem("Die Datei ist beschädigt oder kein MO'S Backup.") }
    }
    /// Adds what is missing. Entries that exist already stay as they are.
    @MainActor static func restore(_ c: Content, _ db: ModelContext) throws -> Int {
        for (n, d) in c.files { let u = Files.url(n); if !FileManager.default.fileExists(atPath: u.path) { try d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } }
        var n = 0
        let items = Set(db.all(Item.self).map(\.id))
        for x in c.items where !items.contains(x.id) {
            guard let k = Kind(rawValue: x.kind) else { continue }
            let i = Item(k, title: x.title, text: x.text, due: x.due, minutes: x.minutes)
            i.id = x.id; i.tags = x.tags; i.created = x.created; i.done = x.done; i.doneAt = x.doneAt; i.priority = x.priority; i.amount = x.amount; i.number = x.number; i.favorite = x.favorite; i.file = x.file; i.extra = x.extra
            i["event"] = ""                 // the calendar entry belongs to the old installation
            db.insert(i); n += 1
            if [.task, .homework, .exam, .deadline, .duty, .talk].contains(k) { Notifier.remind(i) }
        }
        let bookings = Set(db.all(Booking.self).map(\.id))
        for x in c.bookings where !bookings.contains(x.id) { let b = Booking(date: x.date, cents: x.cents, category: x.category, note: x.note, project: x.project, source: x.source); b.id = x.id; db.insert(b); n += 1 }
        let cards = Set(db.all(Flashcard.self).map(\.id))
        for x in c.cards where !cards.contains(x.id) { let f = Flashcard(deck: x.deck, front: x.front, back: x.back, language: x.language); f.id = x.id; f.due = x.due; f.state = x.state; db.insert(f); n += 1 }
        let lessons = Set(db.all(LessonItem.self).map(\.id))
        for x in c.lessons where !lessons.contains(x.id) { let l = LessonItem(subject: x.subject, weekday: x.weekday, start: x.start, end: x.end, room: x.room, week: x.week); l.id = x.id; db.insert(l); n += 1 }
        let activities = Set(db.all(Activity.self).map(\.id))
        for x in c.activities where !activities.contains(x.id) { let a = Activity(kind: x.kind, title: x.title, start: x.start, duration: x.duration, distance: x.distance, value: x.value, count: x.count, note: x.note); a.id = x.id; a.track = x.track; a.data = x.data; db.insert(a); n += 1 }
        let docs = Set(db.all(Doc.self).map(\.id))
        for x in c.docs where !docs.contains(x.id) { let d = Doc(title: x.title, type: x.type, text: x.text, file: x.file, source: x.source, folder: x.folder); d.id = x.id; d.tags = x.tags; d.created = x.created; d.position = x.position; d.queued = x.queued; d.favorite = x.favorite; d.marks = x.marks; db.insert(d); n += 1 }
        for (k, d) in c.settings where settings.contains(k) { if let a = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [Any], let v = a.first { UserDefaults.standard.set(v, forKey: k) } }
        try db.save()
        return n
    }
}

struct BackupView: View {
    @Environment(Suite.self) private var suite
    @Environment(\.modelContext) private var context
    @State private var password = ""
    @State private var again = ""
    @State private var media = false
    @State private var withVault = false
    @State private var busy = false
    @State private var file: URL?
    @State private var left = 0
    @State private var problem: String?
    @State private var message: String?
    @State private var pick = false
    @State private var found: Backup.Content?
    @State private var data: Data?
    @State private var opening = ""
    @AppStorage("lastBackup") private var last = 0.0
    @AppStorage("backupReminder") private var reminder = false

    var body: some View {
        Screen(title: "Backup") {
            Card { Row(icon: "externaldrive.fill", title: last > 0 ? "Letztes Backup \(Show.ago(Date(timeIntervalSince1970: last)))" : "Noch kein Backup", detail: "Sideloadly muss die App alle 7 Tage neu signieren. Ein Backup schützt dich, falls dabei etwas schiefgeht.", tint: last > 0 ? MosColor.mint : MosColor.warning) }
            SectionTitle("Sichern")
            SecureField("Passwort, mindestens 10 Zeichen", text: $password).textContentType(.newPassword).padding(13).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14))
            SecureField("Passwort wiederholen", text: $again).textContentType(.newPassword).padding(13).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14))
            Toggle("Videos und Tonaufnahmen mitnehmen", isOn: $media)
            Toggle("Tresor mitnehmen", isOn: $withVault)
            Button(busy ? "Arbeitet" : "Backup erstellen") { make() }.buttonStyle(BigButtonStyle(filled: true)).disabled(busy || password.count < 10 || password != again)
            if let file {
                ShareLink(item: file) { Label("Backup in Dateien oder auf den PC sichern", systemImage: "square.and.arrow.up") }.buttonStyle(BigButtonStyle(filled: true)).simultaneousGesture(TapGesture().onEnded { last = Date().timeIntervalSince1970 })
                if left > 0 { Hint("\(left) große Dateien sind nicht enthalten.") }
            }
            Hint("Ohne das Passwort kann niemand das Backup öffnen, auch du nicht. Schreibe es dir auf.")
            Toggle("Jede Woche erinnern", isOn: $reminder).onChange(of: reminder) { _, on in remind(on) }
            SectionTitle("Wiederherstellen")
            Button("Backup-Datei wählen") { pick = true }.buttonStyle(BigButtonStyle())
            if data != nil {
                SecureField("Passwort des Backups", text: $opening).textContentType(.password).padding(13).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14))
                Button("Prüfen") { check() }.buttonStyle(SmallButtonStyle(filled: true)).disabled(opening.isEmpty || busy)
            }
            if let c = found {
                Card {
                    Text("Backup vom \(Show.date(c.created))").font(MosFont.of(18, .semibold))
                    Text("\(c.items.count) Einträge, \(c.bookings.count) Buchungen, \(c.docs.count) Dokumente, \(c.activities.count) Aktivitäten, \(c.files.count) Dateien\(c.vault == nil ? "" : ", mit Tresor")").font(MosFont.of(15))
                    Text("Vorhandene Einträge bleiben. Es wird nur ergänzt, was fehlt.\(c.vault != nil && Vault.exists ? " Der jetzige Tresor wird durch den aus dem Backup ersetzt." : "")").font(MosFont.of(15))
                    Button("Wiederherstellen") { restore(c) }.buttonStyle(SmallButtonStyle(filled: true))
                }
            }
            if busy { ProgressView() }
            if let problem { ErrorNote(text: problem) }
            if let message { Text(message).font(MosFont.of(16)) }
            Hint("Skiabfahrten mit Sensordaten sind nicht im Backup. Exportiere sie im Ski-Bereich als GPX oder CSV.")
        }
        .font(MosFont.of(16))
        .fileImporter(isPresented: $pick, allowedContentTypes: [UTType(filenameExtension: "mosbackup") ?? .data, .data]) { r in do { data = try ImportFile.data(r.get(), limit: 600_000_000); found = nil; problem = nil } catch { problem = error.localizedDescription } }
    }
    private func make() {
        busy = true; problem = nil; file = nil
        Task {
            defer { busy = false }
            do {
                if withVault { try await suite.vault.unlock() }
                let c = try Backup.collect(context, media: media, vault: withVault ? suite.vault : nil), p = password
                left = c.left.count
                file = try await Task.detached { try Backup.seal(c, password: p) }.value
                password = ""; again = ""
            } catch { problem = error.localizedDescription }
        }
    }
    private func check() {
        guard let d = data else { return }
        busy = true; problem = nil
        let p = opening
        Task { defer { busy = false }; do { found = try await Task.detached { try Backup.open(d, password: p) }.value } catch { problem = error.localizedDescription } }
    }
    private func restore(_ c: Backup.Content) {
        do {
            let n = try Backup.restore(c, context)
            if let v = c.vault { try suite.vault.restore(v) }
            message = "\(n) Einträge wiederhergestellt. Starte MO'S neu, damit alle Einstellungen gelten."
            found = nil; data = nil; opening = ""
        } catch { problem = error.localizedDescription }
    }
    private func remind(_ on: Bool) {
        guard on else { Notifier.cancel("backup"); return }
        Task {
            guard await Notifier.allow() else { reminder = false; return }
            let c = UNMutableNotificationContent(); c.title = "Backup"; c.body = "Sichere MO'S, bevor die App neu signiert wird."; c.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "backup", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 17, weekday: 1), repeats: true)))
        }
    }
}
