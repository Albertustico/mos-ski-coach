import Foundation

public enum JarvisIntent: Equatable, Sendable {
    case startSki, stopSki, currentSpeed, startRun(ghost: Bool), stopRun
    case readDocument, stopSpeaking, pauseReading, continueReading
    case homework, today, timetable, nextExam, addTask(String, due: Date?)
    case addBooking(ParsedBooking), balance, spentToday, savings
    case armStop(String?), disarmStop, saveIdea(String), projectStatus
    case open(String), theme(String), context(ContextKind), briefing, search(String), dictation(String), unknown(String)
}

/// Understands German commands with fixed, readable rules. Runs offline.
public enum IntentParser {
    /// `modules`: spoken name -> id
    public static func parse(_ raw: String, modules: [String: String], themes: [String: String], now: Date, calendar: Calendar) -> JarvisIntent {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var t = " " + GermanText.words(text).joined(separator: " ") + " "
        for p in [" hey jarvis ", " jarvis "] where t.hasPrefix(p) { t = " " + t.dropFirst(p.count) }
        func has(_ any: String...) -> Bool { any.contains { t.contains($0) } }

        // order matters: stop before start, special before general
        if has(" stopp die ansage", " stoppe die ansage", " stop die ansage", " sei still", " ruhe ", " schweig", " hör auf zu") { return .stopSpeaking }
        if t == " stopp " || t == " stop " { return .stopSpeaking }
        for lead in ["speichere eine projektidee", "speichere eine idee", "speichere die idee", "neue projektidee", "neue idee", "projektidee", "spielidee", "idee"] {
            if let rest = after(lead, text) { return .saveIdea(rest) }
        }
        for lead in ["notiere", "diktat", "schreib auf"] { if let rest = after(lead, text), !rest.isEmpty { return .dictation(rest) } }
        for lead in ["suche nach", "suche", "finde"] { if let rest = after(lead, text), !rest.isEmpty { return .search(rest) } }

        if has(" euro", " cent ") || text.contains("€") {
            if has(" ausgegeben", " bezahlt", " gekauft", " bekommen", " verdient", " gekostet", " ausgabe", " einnahme", " erhalten"),
               let b = BookingParser.parse(text, now: now, calendar: calendar) { return .addBooking(b) }
        }
        let ski = has(" ski ", " skifahren", " ski aufzeichnung", " abfahrt", " skiaufzeichnung"), run = has(" lauf ", " laufen", " joggen", " ghost runner", " lauftraining")
        if has(" stopp", " stop ", " beende", " ende ") {
            if ski { return .stopSki }
            if run { return .stopRun }
            if has(" haltestelle", " wecker", " bus") { return .disarmStop }
        }
        if has(" start", " beginn", " los ") {
            if run { return .startRun(ghost: t.contains("ghost")) }
            if ski { return .startSki }
        }
        if has(" wie schnell", " geschwindigkeit", " tempo ") { return .currentSpeed }
        if has(" haltestelle", " aussteigen", " weck mich") { return .armStop(GermanText.firstMatch(#"haltestelle\s+(.+?)[\.\!\?]?$"#, text).flatMap { $0.count > 1 ? $0[1] : nil }) }
        if has(" weiterlesen", " lies weiter", " vorlesen fortsetzen") { return .continueReading }
        if has(" pausiere", " pause ") { return .pauseReading }
        if has(" lies ", " vorlesen", " lese ") { return .readDocument }
        if let m = GermanText.firstMatch(#"\b(?:erinnere mich (?:an|daran)|neue aufgabe|aufgabe hinzufügen)\s*:?\s*(.+)$"#, text), m.count > 1 {
            return .addTask(m[1].trimmingCharacters(in: .punctuationCharacters), due: GermanText.date(in: text, now: now, calendar: calendar)?.date)
        }
        if has(" projekt", " claude", " build ") && has(" status", " stand ", " wie ", " läuft") { return .projectStatus }
        if has(" hausaufgabe", " habe ich heute auf", " habe ich auf", " hab ich auf", " hab ich heute auf") { return .homework }
        if has(" klassenarbeit", " prüfung", " klausur", " test ") && has(" wann", " nächst") { return .nextExam }
        if has(" stundenplan", " welche stunde", " unterricht") { return .timetable }
        if has(" kontostand", " wie viel geld") { return .balance }
        if has(" ausgegeben", " ausgaben") && has(" wie viel", " wieviel", " heute") { return .spentToday }
        if has(" sparziel", " gespart") { return .savings }
        if has(" briefing", " tagesüberblick", " guten morgen", " zusammenfassung") { return .briefing }
        if has(" was steht", " termine", " heute an ") { return .today }

        let opening = has(" öffne", " wechsle", " wechsel ", " zeig", " gehe zu", " geh zu", " starte ")
        if has(" modus", " design") {
            if let c = ContextKind.allCases.first(where: { t.contains(" \($0.title.lowercased())") }), !has(" design") { return .context(c) }
            if let x = themes.first(where: { t.contains(" \($0.key.lowercased())") }) { return .theme(x.value) }
        }
        let names = modules.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        if let n = names.first(where: { t.contains(" \($0.lowercased())") }), opening || GermanText.words(t).count <= 2, let id = modules[n] { return .open(id) }
        return .unknown(text)
    }

    private static func after(_ lead: String, _ text: String) -> String? {
        guard let r = text.range(of: #"^(?:hey\s+)?(?:jarvis[,\s]+)?\#(lead)\b[\s:,\.]*"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
