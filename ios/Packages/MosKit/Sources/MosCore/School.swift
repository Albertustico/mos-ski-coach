import Foundation

public enum WeekKind: String, Codable, Sendable, CaseIterable { case every, a, b }

public struct Lesson: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var subject: String
    public var weekday: Int         // Calendar weekday, 1 = Sunday
    public var start: Int           // minutes after midnight
    public var end: Int
    public var room: String
    public var week: WeekKind
    public init(id: UUID = UUID(), subject: String, weekday: Int, start: Int, end: Int, room: String = "", week: WeekKind = .every) {
        self.id = id; self.subject = subject; self.weekday = weekday; self.start = start; self.end = end; self.room = room; self.week = week
    }
}

public struct Timetable: Sendable {
    public var lessons: [Lesson]
    /// true: weeks with an even ISO number are A weeks
    public var evenIsA: Bool
    public init(_ lessons: [Lesson], evenIsA: Bool = true) { self.lessons = lessons; self.evenIsA = evenIsA }

    public func kind(of day: Date) -> WeekKind {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = TimeZone.current
        return (iso.component(.weekOfYear, from: day) % 2 == 0) == evenIsA ? .a : .b
    }

    public func lessons(on day: Date, calendar: Calendar) -> [Lesson] {
        let wd = calendar.component(.weekday, from: day), k = kind(of: day)
        return lessons.filter { $0.weekday == wd && ($0.week == .every || $0.week == k) }.sorted { $0.start < $1.start }
    }

    public func current(at now: Date, calendar: Calendar) -> Lesson? {
        let m = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        return lessons(on: now, calendar: calendar).first { $0.start <= m && m < $0.end }
    }

    /// First day after `day` with this subject. nil when the timetable does not contain it.
    public func nextLesson(of subject: String, after day: Date, calendar: Calendar) -> (day: Date, lesson: Lesson)? {
        let s = GermanText.fold(subject)
        guard lessons.contains(where: { GermanText.fold($0.subject) == s }) else { return nil }
        let start = calendar.startOfDay(for: day)
        for i in 1...21 {
            guard let d = calendar.date(byAdding: .day, value: i, to: start) else { continue }
            if let l = lessons(on: d, calendar: calendar).first(where: { GermanText.fold($0.subject) == s }) { return (d, l) }
        }
        return nil
    }
}

public struct HomeworkDraft: Equatable, Sendable, Identifiable {
    public enum Doubt: String, Sendable, CaseIterable {
        case subject = "Fach nicht erkannt", due = "Abgabe fehlt", dueGuess = "Abgabe prüfen", task = "Text schlecht lesbar"
    }
    public var id = UUID()
    public var subject: String?
    public var task: String
    public var due: Date?
    public var dueMinutes: Int?
    public var source: String
    public var doubts: [Doubt]
    public var confidence: Double
    public static func == (a: Self, b: Self) -> Bool {
        a.subject == b.subject && a.task == b.task && a.due == b.due && a.dueMinutes == b.dueMinutes && a.doubts == b.doubts
    }
}

/// Turns recognised lines of a homework book into tasks. Unclear dates stay empty, they are never invented.
public enum HomeworkParser {
    public static let subjects: [String: [String]] = [
        "Mathe": ["mathe", "mathematik", "ma", "m"], "Deutsch": ["deutsch", "de", "d"], "Englisch": ["englisch", "eng", "en", "e"],
        "Französisch": ["französisch", "franz", "frz", "f"], "Latein": ["latein", "lat", "l"], "Spanisch": ["spanisch", "span"],
        "Biologie": ["biologie", "bio"], "Chemie": ["chemie", "ch"], "Physik": ["physik", "ph"], "Geschichte": ["geschichte", "ge", "gesch"],
        "Erdkunde": ["erdkunde", "geo", "geografie", "geographie", "ek"], "Politik": ["politik", "powi", "sowi", "pol"],
        "Informatik": ["informatik", "info"], "Kunst": ["kunst", "ku"], "Musik": ["musik", "mu"], "Sport": ["sport", "sp"],
        "Religion": ["religion", "reli"], "Ethik": ["ethik", "eth"], "Wirtschaft": ["wirtschaft", "wi"],
    ]

    public static func subject(of line: String, known: [String]) -> (name: String, length: Int)? {
        let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–•*·"))
        let offset = line.distance(from: line.startIndex, to: line.range(of: trimmed)?.lowerBound ?? line.startIndex)
        let first = trimmed.prefix { $0.isLetter }
        guard !first.isEmpty else { return nil }
        let w = String(first).lowercased()
        let marked = trimmed.dropFirst(first.count).first.map { ":.-–".contains($0) } ?? false
        if let k = known.first(where: { GermanText.fold($0) == GermanText.fold(w) }) { return (k, offset + first.count) }
        for (name, keys) in subjects where keys.contains(w) {
            // one or two letters are only a subject with a colon behind them: "M: S. 48"
            if w.count <= 2 && !marked { continue }
            let own = known.first { k in GermanText.fold(k) == GermanText.fold(name) || keys.contains(k.lowercased()) }
            return (own ?? name, offset + first.count)
        }
        return nil
    }

    /// `lines` with the confidence of the text recognition, 0...1.
    public static func parse(_ lines: [(text: String, confidence: Double)], timetable: Timetable, now: Date, calendar: Calendar) -> [HomeworkDraft] {
        var known: [String] = []
        for l in timetable.lessons where !known.contains(l.subject) { known.append(l.subject) }
        var groups: [(subject: String?, lines: [(String, Double)], source: [String])] = []
        for (raw, conf) in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if let s = subject(of: line, known: known) {
                let rest = String(line.dropFirst(s.length)).trimmingCharacters(in: CharacterSet(charactersIn: " \t:.-–"))
                groups.append((s.name, rest.isEmpty ? [] : [(rest, conf)], [line]))
            } else if groups.isEmpty || isSeparate(line, after: groups[groups.count - 1].lines.last?.0) {
                // weekday headings of the homework book are no tasks
                if isHeading(line) { continue }
                groups.append((nil, [(line, conf)], [line]))
            } else {
                groups[groups.count - 1].lines.append((line, conf))
                groups[groups.count - 1].source.append(line)
            }
        }
        var out: [HomeworkDraft] = []
        for g in groups where !g.lines.isEmpty {
            let text = g.lines.map(\.0).joined(separator: " ")
            let conf = g.lines.map(\.1).min() ?? 0
            var d = HomeworkDraft(subject: g.subject, task: clean(text), due: nil, dueMinutes: GermanText.time(in: text),
                                  source: g.source.joined(separator: "\n"), doubts: [], confidence: conf)
            if g.subject == nil { d.doubts.append(.subject) }
            if GermanText.firstMatch(#"\b(?:nächste[rn]?|zur nächsten|kommende)\s*(?:unterrichts)?stunde\b|\bnächstes mal\b"#, text) != nil {
                if let s = g.subject, let n = timetable.nextLesson(of: s, after: now, calendar: calendar) {
                    d.due = n.day
                    d.dueMinutes = d.dueMinutes ?? n.lesson.start
                } else { d.doubts.append(.due) }
            } else if let f = GermanText.date(in: text, now: now, calendar: calendar) {
                d.due = f.date
                if !f.certain { d.doubts.append(.dueGuess) }
            } else { d.doubts.append(.due) }
            if conf < 0.5 || d.task.count < 3 { d.doubts.append(.task) }
            if d.task.isEmpty { d.task = text }
            if !out.contains(where: { same($0.subject, $0.task, $0.due, d.subject, d.task, d.due) }) { out.append(d) }
        }
        return out
    }

    private static func isHeading(_ line: String) -> Bool {
        let w = GermanText.words(line)
        return w.count <= 3 && w.first.map { GermanText.weekdays[$0] != nil || $0 == "hausaufgaben" || $0 == "woche" } == true
    }
    private static func isSeparate(_ line: String, after last: String?) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("• ") || isHeading(line)
    }

    static func clean(_ text: String) -> String {
        var t = text
        for p in [#"\b(?:bis|zum|zur|am|für|auf)\s+(?:den\s+)?(?:nächste[rn]?|kommende[rn]?|diesen)?\s*(?:montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|morgen|übermorgen|(?:unterrichts)?stunde)\b,?"#,
                  #"\b(?:bis|zum|am)\s+(?:den\s+)?\d{1,2}\.\s?\d{1,2}\.(?:\d{4}|\d{2})?,?"#, #"\bbis\s+(?:mo|di|mi|do|fr|sa|so)\b\.?,?"#] {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–"))
    }

    public static func same(_ s1: String?, _ t1: String, _ d1: Date?, _ s2: String?, _ t2: String, _ d2: Date?) -> Bool {
        func key(_ t: String) -> Set<String> { Set(GermanText.words(GermanText.fold(t))) }
        guard GermanText.fold(s1 ?? "") == GermanText.fold(s2 ?? ""), d1 == d2 || d1 == nil || d2 == nil else { return false }
        let a = key(t1), b = key(t2)
        guard !a.isEmpty, !b.isEmpty else { return a == b }
        // numbers decide: "S. 48 Nr. 3" and "S. 48 Nr. 4" are different tasks
        let na = a.filter { $0.contains(where: \.isNumber) }, nb = b.filter { $0.contains(where: \.isNumber) }
        return na == nb && Double(a.intersection(b).count) / Double(a.union(b).count) >= 0.7
    }
}

// MARK: grades

public struct GradeEntry: Equatable, Sendable {
    public var value: Double, kind: String, factor: Double
    public init(value: Double, kind: String, factor: Double = 1) { self.value = value; self.kind = kind; self.factor = factor }
}

public enum Grades {
    /// `weights`: share of each kind, e.g. ["Schriftlich": 2, "Mündlich": 1]. Kinds without grades do not count.
    public static func average(_ grades: [GradeEntry], weights: [String: Double]) -> Double? {
        var sum = 0.0, total = 0.0
        for (kind, list) in Dictionary(grouping: grades.filter { $0.factor > 0 }, by: \.kind) {
            let w = weights[kind] ?? 1
            guard w > 0 else { continue }
            let f = list.map(\.factor).reduce(0, +)
            sum += w * list.map { $0.value * $0.factor }.reduce(0, +) / f
            total += w
        }
        return total > 0 ? sum / total : nil
    }
}

// MARK: spaced repetition

/// SM-2 with a limit for the shortest factor, as published by P. A. Wozniak.
public struct CardState: Codable, Equatable, Sendable {
    public var repetitions = 0, interval = 0    // days
    public var ease = 2.5
    public var lapses = 0
    public init(repetitions: Int = 0, interval: Int = 0, ease: Double = 2.5, lapses: Int = 0) {
        self.repetitions = repetitions; self.interval = interval; self.ease = ease; self.lapses = lapses
    }
    public enum Answer: Int, Sendable, CaseIterable { case again = 1, hard = 3, good = 4, easy = 5 }

    public func answered(_ a: Answer) -> CardState {
        var s = self
        let q = Double(a.rawValue)
        s.ease = max(1.3, ease + 0.1 - (5 - q) * (0.08 + (5 - q) * 0.02))
        if a == .again {
            s.repetitions = 0; s.interval = 0; s.lapses += 1
        } else {
            s.repetitions += 1
            s.interval = s.repetitions == 1 ? 1 : s.repetitions == 2 ? 6 : Int((Double(max(interval, 1)) * s.ease).rounded())
        }
        return s
    }
}

public enum AnswerCheck {
    public enum Result: Equatable, Sendable { case right, almost, wrong }
    /// Compares a spoken or typed answer. Several solutions are separated by "/" or ";".
    public static func check(_ given: String, solution: String) -> Result {
        func norm(_ s: String) -> String {
            GermanText.fold(s).filter { $0.isLetter || $0.isNumber || $0 == " " }
                .split(separator: " ").filter { !["der", "die", "das", "the", "to", "le", "la", "a", "an", "un", "une"].contains($0) }.joined(separator: " ")
        }
        let g = norm(given)
        guard !g.isEmpty else { return .wrong }
        var best = Int.max, length = 0
        for s in solution.split(whereSeparator: { $0 == "/" || $0 == ";" }) {
            let n = norm(String(s)), d = distance(Array(g), Array(n))
            if d < best { best = d; length = n.count }
        }
        return best == 0 ? .right : best <= (length >= 8 ? 2 : length >= 4 ? 1 : 0) ? .almost : .wrong
    }
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var prev = row[0]
            row[0] = i
            for j in 1...b.count {
                let old = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = old
            }
        }
        return row[b.count]
    }
}

// MARK: speech coach

public struct SpeechReport: Equatable, Sendable {
    public var words: Int, seconds: Double, wordsPerMinute: Double
    public var fillers: [(word: String, count: Int)], pauses: Int, longestPause: Double
    public static func == (a: Self, b: Self) -> Bool { a.words == b.words && a.seconds == b.seconds && a.pauses == b.pauses && a.fillers.map(\.count) == b.fillers.map(\.count) }

    static let fillerWords = ["äh", "ähm", "öh", "hm", "halt", "quasi", "sozusagen", "irgendwie", "eigentlich", "also", "genau"]

    /// `segments`: recognised words with start and duration in seconds
    public init(segments: [(word: String, start: Double, duration: Double)], duration: Double) {
        words = segments.count
        seconds = duration
        wordsPerMinute = duration > 1 ? Double(segments.count) / duration * 60 : 0
        var c: [String: Int] = [:]
        for s in segments { if let w = GermanText.words(s.word).first, Self.fillerWords.contains(w) { c[w, default: 0] += 1 } }
        fillers = c.map { ($0.key, $0.value) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        var n = 0, longest = 0.0
        for (a, b) in zip(segments, segments.dropFirst()) {
            let gap = b.start - (a.start + a.duration)
            if gap >= 1 { n += 1 }
            longest = max(longest, gap)
        }
        pauses = n
        longestPause = longest
    }
}

/// Splits a text into sentences for reading aloud with highlighting.
public enum SentenceSplitter {
    static let abbreviations: Set<String> = ["z", "b", "d", "h", "u", "a", "s", "nr", "bzw", "ca", "dr", "prof", "evtl", "usw", "etc", "vgl", "abs", "art", "st", "str", "inkl", "ggf", "mr", "mrs", "bd"]
    public static func split(_ text: String) -> [String] {
        var out: [String] = [], start = text.startIndex, i = text.startIndex
        while i < text.endIndex {
            let c = text[i], next = text.index(after: i)
            var cut = false
            if c == "\n", next < text.endIndex, text[next] == "\n" { cut = true }
            else if "!?".contains(c) { cut = next == text.endIndex || text[next].isWhitespace }
            else if c == ".", next == text.endIndex || text[next].isWhitespace {
                let before = text[start..<i].reversed().prefix { $0.isLetter || $0.isNumber }.reversed()
                let w = String(before).lowercased()
                let following = text[next...].first { !$0.isWhitespace }
                let ordinal = !w.isEmpty && w.count <= 2 && w.allSatisfy(\.isNumber) && next < text.endIndex
                cut = !abbreviations.contains(w) && !ordinal && (following == nil || !following!.isLowercase)
            }
            if cut {
                let s = text[start..<next].trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { out.append(s) }
                start = next
            }
            i = next
        }
        let rest = text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { out.append(rest) }
        // line breaks inside of a sentence come from the page layout
        return out.map { $0.replacingOccurrences(of: #"-\n(?=\p{Ll})"#, with: "", options: .regularExpression).replacingOccurrences(of: "\n", with: " ") }
    }
}
