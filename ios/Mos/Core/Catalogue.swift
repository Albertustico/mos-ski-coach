import Observation
import SwiftUI

enum Area: String, CaseIterable, Identifiable {
    case home, activity, explore, life, control
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .activity: "Activity"
        case .explore: "Explore"
        case .life: "Life"
        case .control: "Control"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .activity: "figure.run"
        case .explore: "map.fill"
        case .life: "calendar"
        case .control: "slider.horizontal.3"
        }
    }
    var modules: [Module] { Module.allCases.filter { $0.area == self } }
}

enum Module: String, CaseIterable, Identifiable {
    case home, alpine, athlete, audio, academy, finance, explore, life, shield, cognitive, legal, operations
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        switch self {
        case .home: "Dein Tag auf einen Blick"
        case .alpine: "Ski: Aufzeichnung, Technik, Vergleich"
        case .athlete: "Laufen, Kraft, Sprung und Bewegung"
        case .audio: "Messen, Memos, Stimme und Musik"
        case .academy: "Schule: Aufgaben, Lesen, Lernen"
        case .finance: "Ausgaben, Ziele und Märkte"
        case .explore: "Bus-Wecker, Karten und Sensoren"
        case .life: "Alltag, Planung und Produkte"
        case .shield: "Browser, Tresor und Datenschutz"
        case .cognitive: "Reaktion, Gedächtnis, Rechnen"
        case .legal: "Verträge und Bedingungen verstehen"
        case .operations: "Ideen und Aufträge für Claude Code"
        }
    }
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .alpine: "mountain.2.fill"
        case .athlete: "figure.run"
        case .audio: "waveform"
        case .academy: "graduationcap.fill"
        case .finance: "chart.line.uptrend.xyaxis"
        case .explore: "location.north.circle.fill"
        case .life: "leaf.fill"
        case .shield: "lock.shield.fill"
        case .cognitive: "brain"
        case .legal: "doc.text.magnifyingglass"
        case .operations: "terminal.fill"
        }
    }
    /// Own accent of the sub-app, readable on light and dark surfaces.
    var tint: Color {
        let dark = ThemeStore.shared.palette.dark
        let hex: UInt32
        switch self {
        case .home: return MosColor.mint
        case .alpine: hex = dark ? 0x7FD4FF : 0x006A99
        case .athlete: hex = dark ? 0xFF9A55 : 0xB04A00
        case .audio: hex = dark ? 0xC79BFF : 0x6B3FB0
        case .academy: hex = dark ? 0x8FD694 : 0x2B6E3B
        case .finance: hex = dark ? 0xE3C274 : 0x7A5A08
        case .explore: hex = dark ? 0x5CE0D2 : 0x006E66
        case .life: hex = dark ? 0xA9DB6B : 0x456F12
        case .shield: hex = dark ? 0x9DB2FF : 0x3A4FB0
        case .cognitive: hex = dark ? 0xFF9BC2 : 0xA62C63
        case .legal: hex = dark ? 0xD9C7A8 : 0x6B5430
        case .operations: hex = dark ? 0x86E3A8 : 0x1F6B45
        }
        return Color(hex: hex)
    }
    var area: Area {
        switch self {
        case .home: .home
        case .alpine, .athlete, .cognitive: .activity
        case .explore: .explore
        case .academy, .finance, .life, .legal: .life
        case .audio, .shield, .operations: .control
        }
    }
    var features: [Feature] { Feature.all.filter { $0.module == self } }
}

struct Feature: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let module: Module
    var words = ""

    static func find(_ id: String) -> Feature? { all.first { $0.id == id } }

    static func search(_ q: String) -> [Feature] {
        let t = Search.fold(q)
        guard !t.isEmpty else { return all }
        return all.filter { Search.fold("\($0.title) \($0.detail) \($0.words) \($0.module.title)").contains(t) }
            .sorted { Search.fold($0.title).hasPrefix(t) && !Search.fold($1.title).hasPrefix(t) }
    }

    static let all: [Feature] = [
        // Alpine
        .init(id: "ski", title: "Ski live", detail: "Aufzeichnung mit oder ohne Sensoren", icon: "figure.skiing.downhill", module: .alpine, words: "abfahrt lift carv msi start"),
        .init(id: "skiday", title: "Skitag", detail: "Karte, Index und Fokus", icon: "map", module: .alpine, words: "dashboard"),
        .init(id: "skihistory", title: "Abfahrten", detail: "Alle Läufe, Replay und Video", icon: "list.bullet.rectangle", module: .alpine, words: "historie export gpx"),
        .init(id: "skicompare", title: "Vergleich", detail: "Zwei eigene Abfahrten nebeneinander", icon: "arrow.left.arrow.right", module: .alpine, words: "ghost technik rhythmus"),
        .init(id: "skicoach", title: "Coach", detail: "Fragen zu deinem Skitag", icon: "bubble.left.fill", module: .alpine),
        .init(id: "skicrew", title: "Crew", detail: "Werte mit Freunden teilen", icon: "person.3.fill", module: .alpine),
        .init(id: "skisetup", title: "Sensoren und Ansagen", detail: "Bluetooth, Kalibrierung, Briefings", icon: "sensor.fill", module: .alpine, words: "ble verbindung paketverlust"),
        // Athlete
        .init(id: "run", title: "Ghost Runner", detail: "Laufen gegen Pace oder früheren Lauf", icon: "figure.run", module: .athlete, words: "laufen joggen pace intervall"),
        .init(id: "runplan", title: "Laufplan", detail: "Flexible Trainingswoche", icon: "calendar.badge.clock", module: .athlete, words: "training erholung"),
        .init(id: "strength", title: "Krafttraining", detail: "Sätze, Gewichte, Rekorde", icon: "dumbbell.fill", module: .athlete, words: "übung wiederholung"),
        .init(id: "reps", title: "Pushscroll", detail: "Wiederholungen zählen, Zeitguthaben", icon: "figure.strengthtraining.traditional", module: .athlete, words: "liegestütze kniebeugen disziplin"),
        .init(id: "pose", title: "Bewegungskamera", detail: "Skelett und Gelenkwinkel live", icon: "figure.arms.open", module: .athlete, words: "kamera pose aufnahme"),
        .init(id: "jump", title: "Video-Analyse", detail: "Sprung, Volleyball, Vergleich", icon: "figure.volleyball", module: .athlete, words: "sprunghöhe ball flugbahn zeitlupe explosivität"),
        .init(id: "sportarchive", title: "Sportarchiv", detail: "Wochen, Monate, Rekorde", icon: "trophy.fill", module: .athlete, words: "statistik"),
        // Audio
        .init(id: "lab", title: "Audio-Labor", detail: "Spektrum, Pegel, Spektrogramm", icon: "waveform.path.ecg", module: .audio, words: "fft rms frequenz messung"),
        .init(id: "monitor", title: "Hörmonitor", detail: "Mikrofon auf Kopfhörer", icon: "ear", module: .audio, words: "verstärker"),
        .init(id: "studio", title: "Stimmenstudio", detail: "Eigene Stimme verändern", icon: "mic.fill", module: .audio, words: "tonhöhe effekt"),
        .init(id: "memos", title: "Sprachmemos", detail: "Aufnehmen, Text, Marken", icon: "recordingtape", module: .audio, words: "aufnahme transkription archiv"),
        .init(id: "translate", title: "Übersetzung", detail: "Zweisprachiges Gespräch", icon: "character.bubble", module: .audio, words: "sprache englisch"),
        .init(id: "music", title: "Musiktraining", detail: "Metronom, Stimmgerät, Loop", icon: "metronome", module: .audio, words: "tempo rhythmus tuner"),
        // Academy
        .init(id: "homework", title: "Hausaufgaben", detail: "Heft fotografieren, Aufgaben erkennen", icon: "checklist", module: .academy, words: "scan abgabe schule"),
        .init(id: "timetable", title: "Stundenplan", detail: "Mit A- und B-Wochen", icon: "calendar.day.timeline.left", module: .academy, words: "unterricht fach raum"),
        .init(id: "exams", title: "Prüfungen", detail: "Termine und Vorbereitung", icon: "doc.badge.clock", module: .academy, words: "klassenarbeit klausur test"),
        .init(id: "grades", title: "Noten", detail: "Mit eigener Gewichtung", icon: "percent", module: .academy, words: "schnitt durchschnitt zeugnis"),
        .init(id: "reader", title: "Vorleser", detail: "PDF, Text und Foto anhören", icon: "headphones", module: .academy, words: "speechify lesen warteschlange artikel audio"),
        .init(id: "documents", title: "Dokumente", detail: "Scannen, ordnen, durchsuchen", icon: "folder.fill", module: .academy, words: "scanner ocr pdf import"),
        .init(id: "pdf", title: "PDF-Werkstatt", detail: "Seiten ordnen, drehen, markieren", icon: "doc.on.doc", module: .academy, words: "zusammenführen seiten notiz"),
        .init(id: "cards", title: "Vokabeln und Karten", detail: "Wiederholung nach Plan", icon: "rectangle.on.rectangle.angled", module: .academy, words: "lernen karteikarten abfrage spaced repetition"),
        .init(id: "rhetoric", title: "Rhetorik-Coach", detail: "Tempo, Pausen, Füllwörter", icon: "person.wave.2", module: .academy, words: "vortrag referat"),
        .init(id: "notes", title: "Lernnotizen", detail: "Nach Fach geordnet", icon: "note.text", module: .academy),
        // Finance
        .init(id: "bookings", title: "Buchungen", detail: "Ausgaben und Einnahmen", icon: "eurosign.circle", module: .finance, words: "geld bling ausgabe"),
        .init(id: "import", title: "CSV-Import", detail: "Kontoauszug mit Vorschau", icon: "square.and.arrow.down", module: .finance, words: "bling bank"),
        .init(id: "report", title: "Übersicht", detail: "Monat, Jahr, Budget, Vermögen", icon: "chart.pie.fill", module: .finance, words: "sparquote bericht konto projekte"),
        .init(id: "goals", title: "Sparziele", detail: "Fortschritt und Wochenbetrag", icon: "target", module: .finance, words: "sparen"),
        .init(id: "accounts", title: "Kontostände", detail: "Von Hand gepflegt", icon: "banknote", module: .finance, words: "vermögen"),
        .init(id: "recurring", title: "Wiederkehrend", detail: "Abos und feste Buchungen", icon: "repeat", module: .finance, words: "abo taschengeld"),
        .init(id: "markets", title: "Märkte", detail: "Krypto, Währungen, eigene Kurse", icon: "chart.xyaxis.line", module: .finance, words: "aktien bitcoin kurs alarm watchlist"),
        .init(id: "paper", title: "Lernportfolio", detail: "Mit Spielgeld üben", icon: "graduationcap", module: .finance, words: "simulation glossar kennzahlen"),
        .init(id: "deals", title: "Deal-Radar", detail: "Wünsche, Preise, Wartefrist", icon: "tag.fill", module: .finance, words: "wunschliste angebot preisvergleich"),
        // Explore
        .init(id: "transit", title: "Haltestellen-Wecker", detail: "Alarm etwa 300 m vorher", icon: "bus.fill", module: .explore, words: "bus bahn gps aussteigen"),
        .init(id: "maps", title: "Offline-Karte", detail: "Orte, Tracks und Kartenpakete", icon: "map.fill", module: .explore, words: "gpx höhenprofil gelände 3d"),
        .init(id: "compass", title: "Navigation", detail: "Kompass, Ziel und Rückweg", icon: "safari.fill", module: .explore, words: "richtung koordinaten wegpunkt"),
        .init(id: "flights", title: "Flugzeugradar", detail: "Öffentliche Flugdaten", icon: "airplane", module: .explore, words: "opensky flug"),
        .init(id: "hud", title: "Speed-HUD", detail: "Tempo, G-Kraft, Strecke", icon: "speedometer", module: .explore, words: "geschwindigkeit"),
        .init(id: "sensors", title: "Sensorlabor", detail: "Alle Bewegungssensoren live", icon: "gyroscope", module: .explore, words: "beschleunigung magnet neigung"),
        .init(id: "vision", title: "Bildlabor", detail: "Aufhellung, Kontur, Verfolgung", icon: "camera.filters", module: .explore, words: "kamera filter"),
        .init(id: "measure", title: "AR-Messen", detail: "Strecken grob abschätzen", icon: "ruler", module: .explore, words: "entfernung raum"),
        // Life
        .init(id: "planner", title: "Tagesplaner", detail: "Aufgaben in freie Zeit legen", icon: "calendar.badge.plus", module: .life, words: "aufgaben zeitblock konflikt"),
        .init(id: "tasks", title: "Aufgaben", detail: "Mit Priorität und Erinnerung", icon: "checkmark.circle", module: .life, words: "todo"),
        .init(id: "routines", title: "Routinen", detail: "Checklisten ohne Druck", icon: "repeat.circle", module: .life, words: "gewohnheit morgen abend"),
        .init(id: "products", title: "Produktscanner", detail: "Barcode, Zutaten, Allergene", icon: "barcode.viewfinder", module: .life, words: "yuka lebensmittel kosmetik inventar"),
        .init(id: "meals", title: "Mahlzeiten", detail: "Ideen und eigene Rezepte", icon: "fork.knife", module: .life, words: "ernährung rezept snack"),
        .init(id: "wardrobe", title: "Garderobe", detail: "Kleidung mit Foto", icon: "tshirt.fill", module: .life, words: "kleidung"),
        .init(id: "outfits", title: "Outfits", detail: "Kombinieren und planen", icon: "hanger", module: .life, words: "kleidung kalender"),
        .init(id: "care", title: "Pflege", detail: "Haut- und Haarroutine", icon: "drop.fill", module: .life, words: "creme"),
        .init(id: "posture", title: "Haltung und Pausen", detail: "Kurzer Check, sanfte Übungen", icon: "figure.cooldown", module: .life, words: "mobilität pause"),
        .init(id: "balance", title: "Balance", detail: "Wochenziele und Rückblick", icon: "scalemass", module: .life, words: "freizeit woche"),
        // Shield
        .init(id: "browser", title: "Browser", detail: "Blockiert Werbung, liest AGB", icon: "globe", module: .shield, words: "web werbeblocker tracker terms"),
        .init(id: "vault", title: "Tresor", detail: "Verschlüsselt, mit Face ID", icon: "lock.fill", module: .shield, words: "passwort geheim foto notiz"),
        .init(id: "alarm", title: "Bewegungsalarm", detail: "Meldet, wenn das iPhone bewegt wird", icon: "bell.and.waves.left.and.right", module: .shield, words: "diebstahl"),
        .init(id: "privacy", title: "Datenschutz", detail: "Berechtigungen, Quellen, Löschen", icon: "hand.raised.fill", module: .shield, words: "export"),
        .init(id: "backup", title: "Backup", detail: "Verschlüsselt sichern und laden", icon: "externaldrive.fill", module: .shield, words: "wiederherstellen"),
        .init(id: "contacts", title: "Notfallkontakte", detail: "Schnell anrufen", icon: "phone.fill", module: .shield, words: "sos"),
        // Cognitive
        .init(id: "reaction", title: "Reaktion", detail: "Sehen, Hören, Wählen", icon: "bolt.fill", module: .cognitive, words: "millisekunden"),
        .init(id: "aim", title: "Touch-Aim", detail: "Ziele treffen, auch bewegte", icon: "scope", module: .cognitive, words: "präzision koordination"),
        .init(id: "memory", title: "Gedächtnis", detail: "Zahlen, Muster, Wortpaare", icon: "square.grid.3x3.fill", module: .cognitive, words: "sequenz"),
        .init(id: "attention", title: "Aufmerksamkeit", detail: "Symbolsuche und Regelwechsel", icon: "eye.fill", module: .cognitive, words: "ablenkung suche"),
        .init(id: "periphery", title: "Peripherie", detail: "Reize am Rand erkennen", icon: "arrow.left.and.right.circle", module: .cognitive, words: "blick"),
        .init(id: "math", title: "Kopfrechnen", detail: "Passt sich dir an", icon: "plus.forwardslash.minus", module: .cognitive, words: "mathe"),
        .init(id: "rhythm", title: "Koordination", detail: "Rhythmus mit beiden Händen", icon: "hands.clap.fill", module: .cognitive, words: "takt"),
        .init(id: "reading", title: "Sprachtraining", detail: "Lesetempo und Textverständnis", icon: "text.book.closed.fill", module: .cognitive, words: "wortschatz lesen"),
        .init(id: "shorttraining", title: "Kurztraining", detail: "Drei Minuten gemischt, Verlauf", icon: "timer", module: .cognitive, words: "plan statistik"),
        // Legal
        .init(id: "terms", title: "Vertrag prüfen", detail: "Klauseln mit Originaltext", icon: "text.magnifyingglass", module: .legal, words: "agb analyse scan vergleich"),
        .init(id: "deadlines", title: "Fristen", detail: "Kündigung, Garantie, Zahlung", icon: "calendar.badge.exclamationmark", module: .legal, words: "termin"),
        .init(id: "duties", title: "Verpflichtungen", detail: "Was ein Vertrag verlangt", icon: "list.clipboard", module: .legal),
        .init(id: "questions", title: "Offene Fragen", detail: "Für Eltern oder Beratung", icon: "questionmark.bubble", module: .legal),
        .init(id: "talks", title: "Gespräch vorbereiten", detail: "Ziele, Einwände, Argumente", icon: "person.2.fill", module: .legal, words: "verhandlung"),
        .init(id: "knowledge", title: "Rechtswissen", detail: "Glossar und eigene Quellen", icon: "books.vertical.fill", module: .legal, words: "begriffe"),
        // Operations
        .init(id: "ideas", title: "Ideen", detail: "Einsprechen und einem Projekt zuordnen", icon: "lightbulb.fill", module: .operations, words: "spielidee auftrag"),
        .init(id: "projects", title: "Projekte", detail: "Nur echte Rückmeldungen", icon: "square.stack.3d.up.fill", module: .operations, words: "status build claude"),
        .init(id: "bridge", title: "Claude Bridge", detail: "Verbindung zum PC im Heimnetz", icon: "point.3.connected.trianglepath.dotted", module: .operations, words: "pc verbindung"),
        // Home
        .init(id: "settings", title: "Einstellungen", detail: "Design, Stimme, Speicher", icon: "gearshape.fill", module: .home, words: "theme modus"),
        .init(id: "jarvis", title: "JARVIS", detail: "Befehle, Stimme, Verlauf", icon: "sparkles", module: .home, words: "assistent sprache"),
        .init(id: "automation", title: "Autopilot", detail: "Regeln und Protokoll", icon: "gearshape.2.fill", module: .home, words: "routine regel kontext"),
    ]
}

enum Search {
    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "de_DE")).trimmingCharacters(in: .whitespaces)
    }
    static func matches(_ q: String, _ fields: String...) -> Bool {
        let t = fold(q)
        return t.isEmpty || t.split(separator: " ").allSatisfy { w in fields.contains { fold($0).contains(w) } }
    }
}

enum Route: Hashable {
    case module(Module), feature(String), doc(UUID), activity(UUID)
}

@MainActor
@Observable
final class Router {
    var area: Area { didSet { UserDefaults.standard.set(area.rawValue, forKey: "area") } }
    var paths: [Area: [Route]] = [:]
    var jarvis = false
    var switcher = false
    private(set) var favorites: [String]
    private(set) var recents: [String]
    private(set) var hiddenCards: Set<String>
    private(set) var cardOrder: [String]

    init() {
        let d = UserDefaults.standard
        area = d.string(forKey: "area").flatMap(Area.init) ?? .home
        favorites = d.stringArray(forKey: "favorites") ?? ["homework", "transit", "run", "ski"]
        recents = d.stringArray(forKey: "recents") ?? []
        hiddenCards = Set(d.stringArray(forKey: "hiddenCards") ?? [])
        cardOrder = d.stringArray(forKey: "cardOrder") ?? []
        // back to the place where the app was left
        if let last = d.string(forKey: "lastFeature"), let f = Feature.find(last), f.module.area == area, f.module != .home {
            paths[area] = [.module(f.module), .feature(last)]
        }
    }

    func path(_ a: Area) -> Binding<[Route]> {
        Binding(get: { self.paths[a] ?? [] }, set: { new in
            self.paths[a] = new
            if new.isEmpty { UserDefaults.standard.removeObject(forKey: "lastFeature") }
        })
    }

    func open(_ id: String) {
        guard let f = Feature.find(id) else { return }
        jarvis = false
        switcher = false
        area = f.module.area
        let base: [Route] = f.module == .home || area.modules.count == 1 ? [] : [.module(f.module)]
        paths[area] = base + [.feature(id)]
    }
    func open(_ m: Module) {
        jarvis = false
        switcher = false
        area = m.area
        paths[area] = area.modules.count == 1 ? [] : [.module(m)]
    }
    func show(_ r: Route) { paths[area, default: []].append(r) }

    func visited(_ id: String) {
        recents = Array(([id] + recents.filter { $0 != id }).prefix(8))
        UserDefaults.standard.set(recents, forKey: "recents")
        UserDefaults.standard.set(id, forKey: "lastFeature")
    }
    func toggleFavorite(_ id: String) {
        if let i = favorites.firstIndex(of: id) { favorites.remove(at: i) } else { favorites.append(id) }
        UserDefaults.standard.set(favorites, forKey: "favorites")
    }
    func setCards(order: [String], hidden: Set<String>) {
        cardOrder = order
        hiddenCards = hidden
        UserDefaults.standard.set(order, forKey: "cardOrder")
        UserDefaults.standard.set(Array(hidden), forKey: "hiddenCards")
    }
}
