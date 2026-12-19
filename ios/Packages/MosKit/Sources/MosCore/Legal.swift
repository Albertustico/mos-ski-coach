import Foundation

public enum ClauseKind: String, Codable, Sendable, CaseIterable {
    case renewal, notice, minimumTerm, fees, trial, refund, withdrawal, dataSharing, contentRights, liability, changes, age, venue, deletion
    public var title: String {
        switch self {
        case .renewal: "Automatische Verlängerung"
        case .notice: "Kündigungsfrist"
        case .minimumTerm: "Mindestlaufzeit"
        case .fees: "Zusätzliche Gebühren"
        case .trial: "Kostenpflichtige Testphase"
        case .refund: "Rückerstattung"
        case .withdrawal: "Widerruf"
        case .dataSharing: "Weitergabe von Daten"
        case .contentRights: "Rechte an deinen Inhalten"
        case .liability: "Haftung"
        case .changes: "Änderung der Bedingungen"
        case .age: "Altersgrenze"
        case .venue: "Gerichtsstand"
        case .deletion: "Konto und Daten löschen"
        }
    }
    public var hint: String {
        switch self {
        case .renewal: "Der Vertrag läuft weiter, wenn du nicht rechtzeitig kündigst."
        case .notice: "Bis wann und in welcher Form muss gekündigt werden?"
        case .minimumTerm: "So lange bist du mindestens gebunden."
        case .fees: "Hier können Kosten dazukommen."
        case .trial: "Nach der Testphase kann es Geld kosten."
        case .refund: "Unter welchen Bedingungen gibt es Geld zurück?"
        case .withdrawal: "Bei Verträgen im Internet gibt es oft ein Widerrufsrecht. Prüfe Frist und Ausnahmen."
        case .dataSharing: "Prüfe, wer deine Daten bekommt und wofür."
        case .contentRights: "Prüfe, was der Anbieter mit deinen Inhalten machen darf."
        case .liability: "Der Anbieter begrenzt, wofür er einsteht."
        case .changes: "Der Anbieter kann die Regeln ändern. Wie erfährst du davon?"
        case .age: "Prüfe, ob du alt genug bist oder eine Zustimmung deiner Eltern brauchst."
        case .venue: "Hier steht, welches Recht oder Gericht gelten soll."
        case .deletion: "So kannst du Konto oder Daten löschen lassen."
        }
    }
    /// 2 = look at this first
    public var weight: Int { [.renewal, .trial, .fees, .contentRights, .dataSharing, .minimumTerm, .age].contains(self) ? 2 : 1 }

    var patterns: [String] {
        switch self {
        case .renewal: [#"verlänger\w*[^.]{0,80}(automatisch|stillschweigend|jeweils)"#, #"(automatisch|stillschweigend)[^.]{0,60}verläng\w*"#, #"(automatically|auto-?)\s?renew\w*"#, #"renews? automatically"#]
        case .notice: [#"kündig\w*[^.]{0,100}(frist|\d+\s*(tag|woche|monat)\w*|ein(en)? monat)"#, #"kündigungsfrist"#, #"(cancel|terminat)\w*[^.]{0,80}(\d+|thirty|fourteen) days"#, #"notice period"#]
        case .minimumTerm: [#"mindest(vertrags)?laufzeit"#, #"laufzeit[^.]{0,40}(mindestens|beträgt)[^.]{0,30}(monat|jahr)"#, #"minimum (term|period|commitment)"#]
        case .fees: [#"(zusätzliche|weitere|einmalige|bearbeitungs|mahn|service|aktivierungs)\s?-?(gebühr|kosten|entgelt)\w*"#, #"(gebühr|entgelt)\w*[^.]{0,40}(erhoben|berechnet|fällig)"#, #"additional (fees|charges)"#, #"(late|service|processing) fees?"#]
        case .trial: [#"(test|probe)(phase|zeitraum|abo|monat|woche)\w*[^.]{0,120}(kostenpflichtig|verläng\w*|umgewandelt|abgebucht|berechnet)"#, #"(free )?trial[^.]{0,120}(charged|paid subscription|convert\w*|billed)"#]
        case .refund: [#"(rück)?erstatt\w*"#, #"\brefund\w*"#]
        case .withdrawal: [#"widerruf(srecht|sfrist|sbelehrung|en)?\b[^.]{0,80}(tag|vertrag|frist|erlischt|recht)"#, #"widerrufsrecht"#, #"right of withdrawal"#]
        case .dataSharing: [#"(daten|informationen)[^.]{0,100}(an dritte|an partner|dritten|werbepartner|weitergegeben|übermittel\w*|weitergeben)"#, #"(share|disclose|sell)\w*[^.]{0,80}(personal (data|information)|third part\w+)"#]
        case .contentRights: [#"(räum\w*|gewähr\w*|überträg\w*)[^.]{0,120}(nutzungsrecht\w*|lizenz|recht\w*)"#, #"(unwiderruflich|weltweit|unentgeltlich)\w*[^.]{0,80}(recht|lizenz)\w*"#, #"(grant|license)\w*[^.]{0,100}(worldwide|royalty-free|irrevocable|perpetual)"#]
        case .liability: [#"haft(et|en|ung)\w*[^.]{0,100}(ausgeschlossen|beschränkt|nicht|nur)"#, #"haftungsausschluss"#, #"(not (be )?liable|limitation of liability)"#]
        case .changes: [#"(änder\w*|anpass\w*)[^.]{0,80}(bedingungen|agb|nutzungsbedingungen|vertrag\w*|preise?)"#, #"(bedingungen|agb|preise?)[^.]{0,80}(zu ändern|geändert|anzupassen|angepasst)"#, #"(modify|change|update|amend)[^.]{0,50}(terms|agreement|prices)"#]
        case .age: [#"(mindestens|unter|ab|vollendet\w*)[^.]{0,20}(13|14|16|18)\.?\s*(jahr|lebensjahr)\w*"#, #"volljährig\w*"#, #"minderjährig\w*"#, #"(at least|under)( the age of)? (13|14|16|18)"#]
        case .venue: [#"gerichtsstand"#, #"(gilt|findet)[^.]{0,40}recht (der|des|von)"#, #"(governing law|exclusive jurisdiction)"#]
        case .deletion: [#"(konto|account|daten)[^.]{0,60}(lösch\w*|gelöscht)"#, #"lösch\w*[^.]{0,40}(konto|account|daten)"#, #"delet\w*[^.]{0,40}(account|data)"#]
        }
    }
}

public struct Finding: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(kind.rawValue)-\(location)" }
    public var kind: ClauseKind
    public var quote: String            // original sentence
    public var location: Int            // character offset in the document
    public var length: Int
    public var section: String?
}

/// Rule-based reader for contracts and terms. Every finding points to a passage that is really there.
public enum TermsGuard {
    public static func analyse(_ text: String) -> [Finding] {
        let ns = text as NSString
        var out: [Finding] = []
        for kind in ClauseKind.allCases {
            var seen = Set<Int>()
            for p in kind.patterns {
                guard let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { continue }
                for m in r.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let s = sentence(around: m.range, in: ns)
                    guard seen.insert(s.location).inserted else { continue }
                    let quote = ns.substring(with: s).trimmingCharacters(in: .whitespacesAndNewlines)
                    out.append(Finding(kind: kind, quote: quote, location: s.location, length: s.length, section: section(before: s.location, in: ns)))
                }
            }
        }
        return out.sorted { $0.kind.weight != $1.kind.weight ? $0.kind.weight > $1.kind.weight : $0.location < $1.location }
    }

    static func sentence(around r: NSRange, in ns: NSString) -> NSRange {
        func isEnd(_ i: Int) -> Bool {
            let c = ns.character(at: i)
            if c == 10 {
                if i + 1 < ns.length && ns.character(at: i + 1) == 10 || i > 0 && ns.character(at: i - 1) == 10 { return true }
                // a heading is no part of the sentence below it
                let before = ns.substring(with: NSRange(location: max(i - 90, 0), length: i - max(i - 90, 0)))
                return isHeading(before.components(separatedBy: "\n").last ?? "")
            }
            guard c == 46 || c == 33 || c == 63 else { return false }
            // "14. Lebensjahr", "z. B.": a point after one or two characters ends no sentence
            var j = i - 1, n = 0
            while j >= 0, let u = Unicode.Scalar(ns.character(at: j)), CharacterSet.alphanumerics.contains(u) { n += 1; j -= 1 }
            return n > 2 && (i + 1 >= ns.length || ns.character(at: i + 1) == 32 || ns.character(at: i + 1) == 10)
        }
        var a = r.location, b = r.location + r.length
        while a > 0, r.location - a < 500, !isEnd(a - 1) { a -= 1 }
        while b < ns.length, b - r.location < 700 { if isEnd(b) { b += 1; break }; b += 1 }
        return NSRange(location: a, length: b - a)
    }

    static func isHeading(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count <= 80 && !t.hasSuffix(".") && GermanText.firstMatch(#"^(§\s*\d+|\d+(\.\d+)*\.?\s+\p{Lu}|artikel\s+\d+|section\s+\d+)"#, t) != nil
    }

    static func section(before i: Int, in ns: NSString) -> String? {
        let head = ns.substring(to: i)
        return head.split(separator: "\n").reversed().prefix(40).first { isHeading(String($0)) }.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    public struct Deadline: Equatable, Sendable { public var date: Date; public var quote: String; public var certain: Bool }
    /// Explicit dates with a year near words about time limits. The user confirms each one.
    public static func deadlines(_ text: String, now: Date, calendar: Calendar) -> [Deadline] {
        let ns = text as NSString
        guard let r = try? NSRegularExpression(pattern: #"(?<!\d)\d{1,2}\.\s?(?:\d{1,2}\.\s?|(?:januar|jänner|februar|märz|april|mai|juni|juli|august|september|oktober|november|dezember)\s)\d{4}"#, options: .caseInsensitive) else { return [] }
        return r.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let f = GermanText.date(in: ns.substring(with: m.range), now: now, calendar: calendar) else { return nil }
            let q = ns.substring(with: sentence(around: m.range, in: ns)).trimmingCharacters(in: .whitespacesAndNewlines)
            let relevant = GermanText.firstMatch(#"(kündig|frist|bis|spätestens|endet|läuft|fällig|garantie|verläng|zahl)"#, q) != nil
            return relevant ? Deadline(date: f.date, quote: q, certain: f.date >= calendar.startOfDay(for: now)) : nil
        }
    }

    public struct Change: Equatable, Sendable { public var added: [String]; public var removed: [String] }
    public static func compare(old: String, new: String) -> Change {
        func sentences(_ t: String) -> [String] { SentenceSplitter.split(t).map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) } }
        let a = sentences(old), b = sentences(new), sa = Set(a), sb = Set(b)
        return Change(added: b.filter { !sa.contains($0) }, removed: a.filter { !sb.contains($0) })
    }

    /// Does a link lead to terms or a privacy policy?
    public static func isTermsLink(text: String, href: String) -> Bool {
        GermanText.firstMatch(#"(\bagb\b|nutzungsbedingungen|geschäftsbedingungen|datenschutz|terms|conditions|privacy|\btos\b|widerruf)"#, text + " " + href.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")) != nil
    }

    public struct Page: Equatable, Sendable { public var number: Int; public var signature: Bool; public var blanks: Int }
    /// Possible signature fields and empty blanks on each page.
    public static func check(pages: [String]) -> [Page] {
        pages.enumerated().map { i, t in
            Page(number: i + 1, signature: GermanText.firstMatch(#"(unterschrift|ort,\s*datum|signature|unterzeichn)"#, t) != nil,
                 blanks: GermanText.matches(#"_{4,}|\.{6,}"#, t).count)
        }
    }
}
