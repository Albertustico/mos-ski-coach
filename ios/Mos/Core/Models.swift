import Foundation
import MosCore
import MosStore
import SwiftData

/// Everything that is a simple entry in a list: tasks, notes, places, clothes, deadlines ...
/// One shape for all of them keeps search, backup, reminders and links in one place.
enum Kind: String, CaseIterable, Codable {
    case task, homework, exam, grade
    case goal, account, recurring, deal, coin, share
    case place, stop, flight
    case contact, clothing, outfit, care, meal, product, routine, balance
    case note, question, source, deadline, duty, talk, contract
    case idea, project, report
    case speech, video

    var title: String {
        switch self {
        case .task: "Aufgabe"
        case .homework: "Hausaufgabe"
        case .exam: "Prüfung"
        case .grade: "Note"
        case .goal: "Sparziel"
        case .account: "Konto"
        case .recurring: "Wiederkehrende Buchung"
        case .deal: "Wunsch"
        case .coin: "Kryptowährung"
        case .share: "Aktie"
        case .place: "Ort"
        case .stop: "Haltestelle"
        case .flight: "Flug"
        case .contact: "Kontakt"
        case .clothing: "Kleidung"
        case .outfit: "Outfit"
        case .care: "Pflege"
        case .meal: "Mahlzeit"
        case .product: "Produkt"
        case .routine: "Routine"
        case .balance: "Wochenziel"
        case .note: "Notiz"
        case .question: "Frage"
        case .source: "Quelle"
        case .deadline: "Frist"
        case .duty: "Verpflichtung"
        case .talk: "Gespräch"
        case .contract: "Vertrag"
        case .idea: "Idee"
        case .project: "Projekt"
        case .report: "Bericht"
        case .speech: "Vortrag"
        case .video: "Video"
        }
    }
}

@Model
final class Item {
    var id = UUID()
    var kind = ""
    var title = ""
    var text = ""
    var tags = ""
    var created = Date()
    var due: Date?
    var minutes: Int?           // time of day
    var done = false
    var doneAt: Date?
    var priority = 1            // 1 normal, 2 high, 3 urgent
    var amount = 0              // cents
    var number = 0.0
    var favorite = false
    var file: String?           // name in Files.folder
    var extra = Data()          // further fields, [String: String]

    init(_ kind: Kind, title: String, text: String = "", due: Date? = nil, minutes: Int? = nil) {
        self.kind = kind.rawValue; self.title = title; self.text = text; self.due = due; self.minutes = minutes
    }

    var type: Kind? { Kind(rawValue: kind) }
    var fields: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: extra)) ?? [:] }
        set { extra = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
    subscript(_ key: String) -> String {
        get { fields[key] ?? "" }
        set { var f = fields; f[key] = newValue.isEmpty ? nil : newValue; fields = f }
    }
    /// Due day together with the time of day.
    var moment: Date? { due.map { Calendar.current.date(byAdding: .minute, value: minutes ?? 0, to: Calendar.current.startOfDay(for: $0)) ?? $0 } }
    func finish(_ on: Bool) { done = on; doneAt = on ? Date() : nil }
}

@Model
final class Booking {
    var id = UUID()
    var date = Date()
    var cents = 0               // negative = expense
    var category = "Sonstiges"
    var note = ""
    var project = ""
    var source = "manuell"
    init(date: Date, cents: Int, category: String, note: String, project: String = "", source: String = "manuell") {
        self.date = date; self.cents = cents; self.category = category; self.note = note; self.project = project; self.source = source
    }
}

@Model
final class Flashcard {
    var id = UUID()
    var deck = ""
    var front = ""
    var back = ""
    var language = "en-US"      // of the back side
    var due = Date()
    var repetitions = 0
    var interval = 0
    var ease = 2.5
    var lapses = 0
    init(deck: String, front: String, back: String, language: String = "en-US") {
        self.deck = deck; self.front = front; self.back = back; self.language = language
    }
    var state: CardState {
        get { CardState(repetitions: repetitions, interval: interval, ease: ease, lapses: lapses) }
        set { repetitions = newValue.repetitions; interval = newValue.interval; ease = newValue.ease; lapses = newValue.lapses }
    }
    func answer(_ a: CardState.Answer) {
        state = state.answered(a)
        due = interval == 0 ? Date().addingTimeInterval(600) : Calendar.current.date(byAdding: .day, value: interval, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }
}

@Model
final class LessonItem {
    var id = UUID()
    var subject = ""
    var weekday = 2
    var start = 480
    var end = 525
    var room = ""
    var week = "every"
    init(subject: String, weekday: Int, start: Int, end: Int, room: String, week: WeekKind) {
        self.subject = subject; self.weekday = weekday; self.start = start; self.end = end; self.room = room; self.week = week.rawValue
    }
    var lesson: Lesson { Lesson(id: id, subject: subject, weekday: weekday, start: start, end: end, room: room, week: WeekKind(rawValue: week) ?? .every) }
}

/// One training, measurement or exercise: run, HUD trip, strength set, jump, reaction test ...
@Model
final class Activity {
    var id = UUID()
    var kind = ""
    var title = ""
    var start = Date()
    var duration = 0.0          // s
    var distance = 0.0          // m
    var value = 0.0             // main result, the unit depends on the kind
    var count = 0
    var note = ""
    var track: String?          // file with the points
    var data = Data()           // JSON, depends on the kind
    init(kind: String, title: String, start: Date = Date(), duration: Double = 0, distance: Double = 0, value: Double = 0, count: Int = 0, note: String = "") {
        self.kind = kind; self.title = title; self.start = start; self.duration = duration; self.distance = distance
        self.value = value; self.count = count; self.note = note
    }
    func store<T: Encodable>(_ v: T) { data = (try? JSONEncoder().encode(v)) ?? Data() }
    func load<T: Decodable>(_ t: T.Type) -> T? { try? JSONDecoder().decode(t, from: data) }
}

/// Document, article, scan or voice memo. The file itself is in Files.folder, the text is searchable.
@Model
final class Doc {
    var id = UUID()
    var title = ""
    var folder = ""
    var tags = ""
    var created = Date()
    var type = "text"           // text, pdf, image, audio
    var text = ""
    var file: String?
    var source = ""
    var position = 0            // sentence, for reading aloud
    var queued: Int?            // place in the reading queue
    var favorite = false
    var marks = Data()          // [Mark] of memos, [Int] bookmarks of PDFs
    init(title: String, type: String, text: String = "", file: String? = nil, source: String = "", folder: String = "") {
        self.title = title; self.type = type; self.text = text; self.file = file; self.source = source; self.folder = folder
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [Item.self, Booking.self, Flashcard.self, LessonItem.self, Activity.self, Doc.self]
}

/// Files of the app. Protected by iOS while the phone is locked, except during a running recording.
enum Files {
    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MosFiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func url(_ name: String) -> URL { folder.appendingPathComponent((name as NSString).lastPathComponent) }
    static func save(_ d: Data, ext: String) throws -> String {
        let name = UUID().uuidString + "." + ext
        try d.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return name
    }
    static func adopt(_ u: URL) throws -> String {
        let name = UUID().uuidString + "." + (u.pathExtension.isEmpty ? "dat" : u.pathExtension.lowercased())
        try FileManager.default.copyItem(at: u, to: url(name))
        return name
    }
    static func delete(_ name: String?) { if let name { try? FileManager.default.removeItem(at: url(name)) } }
    static func temporary(_ name: String) -> URL {
        let clean = name.map { "/\\:?*\"<>|".contains($0) ? "_" : $0 }
        return FileManager.default.temporaryDirectory.appendingPathComponent(String(clean))
    }
    static func write(_ text: String, as name: String) throws -> URL {
        let u = temporary(name)
        try Data(text.utf8).write(to: u, options: .atomic)
        return u
    }
    static var size: Int64 {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return all.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.map(Int64.init).reduce(0, +)
    }
    static var free: Int64 {
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
    }

    static func saveTrack(_ p: [GeoPoint]) -> String? {
        guard !p.isEmpty, let d = try? JSONEncoder().encode(p), let c = try? (d as NSData).compressed(using: .lzfse) else { return nil }
        return try? save(c as Data, ext: "track")
    }
    static func track(_ name: String?) -> [GeoPoint] {
        guard let name, let d = try? Data(contentsOf: url(name)), let r = try? (d as NSData).decompressed(using: .lzfse) else { return [] }
        return (try? JSONDecoder().decode([GeoPoint].self, from: r as Data)) ?? []
    }
}

@MainActor
extension ModelContext {
    func items(_ kind: Kind) -> [Item] {
        let k = kind.rawValue
        return (try? fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.kind == k }, sortBy: [SortDescriptor(\.created, order: .reverse)]))) ?? []
    }
    func all<T: PersistentModel>(_ t: T.Type) -> [T] { (try? fetch(FetchDescriptor<T>())) ?? [] }
    func activities(_ kind: String) -> [Activity] {
        (try? fetch(FetchDescriptor<Activity>(predicate: #Predicate { $0.kind == kind }, sortBy: [SortDescriptor(\.start, order: .reverse)]))) ?? []
    }
    func add<T: PersistentModel>(_ m: T) { insert(m); try? save() }
    var timetable: Timetable { Timetable(all(LessonItem.self).map(\.lesson), evenIsA: UserDefaults.standard.object(forKey: "evenIsA") as? Bool ?? true) }
    /// Open work with a date first.
    var openTasks: [Item] {
        (items(.homework) + items(.task)).filter { !$0.done }.sorted { ($0.moment ?? .distantFuture, -$0.priority) < ($1.moment ?? .distantFuture, -$1.priority) }
    }
}
