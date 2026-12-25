import Foundation
import MosFusion

/// Writing for the system voice.
public enum SpokenText {
    /// "Alto:IQ 99" is read as "Alto I Q 99", not as one word and without a pause at the colon.
    public static func prepare(_ text: String) -> String {
        text.replacingOccurrences(of: "[: ]IQ\\b", with: " I Q", options: .regularExpression)
    }
    /// The greeting with the first name. Unchanged without a name, or if it is something nobody could read out.
    public static func greet(_ text: String, name: String, language: SpokenLanguage = .english) -> String {
        guard let first = name.split(separator: " ").first.map(String.init), first != "Ich", (2...20).contains(first.count),
              first.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }) else { return text }
        if language == .german {
            for hello in ["Guten Morgen", "Willkommen zurück"] where text.hasPrefix(hello) { return hello + ", " + first + text.dropFirst(hello.count) }
            return first + ", " + text      // German nouns keep their capital letter
        }
        if text.contains(", mate") { return text.replacingOccurrences(of: "mate", with: first) }
        if text.hasPrefix(ScoreName.title) { return first + ", " + text }
        return first + ", " + text.prefix(1).lowercased() + text.dropFirst()
    }
}

/// manifest.json of the voice pack: turns a cue into a list of clips and a readable sentence.
public struct PhraseBook: Decodable, Sendable {
    struct Segment: Decodable, Sendable { var clip, slot, left, right: String? }
    struct Phrase: Decodable, Sendable { var category, text: String; var segments: [Segment] }
    var focus: [String: String]
    var phrases: [String: Phrase]

    public static let empty = PhraseBook(focus: [:], phrases: [:])
    init(focus: [String: String], phrases: [String: Phrase]) { self.focus = focus; self.phrases = phrases }
    public init(json: Data) throws { self = try JSONDecoder().decode(PhraseBook.self, from: json) }

    /// Clip names in speaking order. nil if something has no clip, e.g. a number above 160: then use the synthesizer.
    public func clips(for cue: Cue) -> [String]? {
        guard let p = phrases[cue.id] else { return nil }
        var numbers = cue.numbers[...]
        var out: [String] = []
        for s in p.segments {
            if let c = s.clip {
                out.append(c)
                continue
            }
            switch s.slot {
            case "n":
                guard let n = numbers.popFirst(), (0...160).contains(n) else { return nil }
                out.append("num_" + String(repeating: "0", count: 3 - String(n).count) + String(n))
            case "side":
                guard let c = cue.side == .left ? s.left : s.right, cue.side != nil else { return nil }
                out.append(c)
            case "focus":
                guard let f = cue.focus, let c = focus[f.rawValue] else { return nil }
                out.append(c)
            default:
                return nil
            }
        }
        return out
    }

    public func text(for cue: Cue) -> String {
        if let text = cue.spoken { return text }
        switch cue.id {
        case "lift_iq":
            let tips = ["Stark gefahren!", "Rücklage bei Linksschwüngen.", "Rücklage bei Rechtsschwüngen.",
                        "Achte auf Rücklage.", "Bleib mittig.", "Kante früher auf.", "Führe die Ski parallel.", "Halte den Takt."]
            guard cue.numbers.count == 3, tips.indices.contains(cue.numbers[2]) else { return "" }
            let ski = cue.side == .left ? "links" : "rechts"
            return "Abfahrt beendet. \(ScoreName.title) \(cue.numbers[0]). Beste Kante \(ski) \(cue.numbers[1]) Grad. \(tips[cue.numbers[2]])"
        case "angle_result": return "Kante \(cue.side == .left ? "links" : "rechts"), \(cue.numbers.first ?? 0) Grad."
        case "parallel_ok": return "Sehr schön parallel geführt!"
        case "parallel_fix": return "Führe beide Knie gleichmäßig in die Kurve."
        case "transition_result": return "Kantenwechsel in \(cue.numbers.first ?? 0) Millisekunden."
        case "rhythm_ok": return "Schöner Rhythmus. Weiter so!"
        case "rhythm_fix": return "Halte die Schwünge gleich lang."
        case let id where id.hasPrefix("select_"): return "Dein Fokus ist " + String(id.dropFirst(7)) + "."
        case "ice_clean": return "Harter Schnee möglich. Schön gleichmäßig aufgekantet!"
        case "ice_hold": return "Harter Schnee möglich. Führ die Kanten ruhig."
        case "change_early": return "Leite den Kantenwechsel etwas früher ein."
        default: break
        }
        var t = phrases[cue.id]?.text ?? ""
        for n in cue.numbers {
            if let r = t.range(of: "{n}") { t.replaceSubrange(r, with: String(n)) }
        }
        let side = cue.side == .left ? "Links" : "Rechts"
        t = t.replacingOccurrences(of: "{side} Sensor", with: cue.side == .left ? "Linker Sensor" : "Rechter Sensor")
        t = t.replacingOccurrences(of: "{side}", with: side)
        return t.replacingOccurrences(of: "{focus}", with: cue.focus.map(Self.german) ?? "")
    }
    private static func german(_ focus: Focus) -> String {
        switch focus {
        case .edges: return "Kanten"
        case .balance: return "Balance"
        case .parallel: return "Parallelität"
        case .rhythm: return "Rhythmus"
        }
    }
}

/// One line of the local crew ranking, exchanged as a JSON file over AirDrop.
public struct CrewEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var msi: Int
    public var edge: Int        // best median edge angle of a run
    public var moguls: Int      // best index on rough terrain
    public var updated: Date
    /// `RunSummary.scoreGroup` behind `msi` and `moguls`. nil in files of earlier versions of the app, which also skip it when reading.
    public var msiGroup, mogulsGroup: String?
    /// When the scores of `msi` and `moguls` were skied, see `CrewResult.newestBests`. nil in files of earlier versions.
    public var msiResults, mogulsResults: [CrewResult]?
    public init(id: UUID, name: String, msi: Int, edge: Int, moguls: Int, updated: Date, msiGroup: String? = nil, mogulsGroup: String? = nil,
                msiResults: [CrewResult]? = nil, mogulsResults: [CrewResult]? = nil) {
        self.id = id; self.name = name; self.msi = msi; self.edge = edge; self.moguls = moguls; self.updated = updated
        self.msiGroup = msiGroup; self.mogulsGroup = mogulsGroup
        self.msiResults = msiResults; self.mogulsResults = mogulsResults
    }

    public static func encode(_ e: [CrewEntry]) throws -> Data {
        let c = JSONEncoder()
        c.dateEncodingStrategy = .iso8601
        return try c.encode(e)
    }

    /// Reads the list saved on this phone. Files from others go through `CrewImport`.
    public static func decode(_ data: Data) throws -> [CrewEntry] {
        let c = JSONDecoder()
        c.dateDecodingStrategy = .iso8601
        return try c.decode([CrewEntry].self, from: data).prefix(50).map {
            var e = $0
            e.name = String(e.name.prefix(24))
            e.msi = min(max(e.msi, 0), 160)
            e.moguls = min(max(e.moguls, 0), 160)
            e.edge = min(max(e.edge, 0), 90)
            e.msiGroup = e.msiGroup.map { String($0.prefix(60)) }
            e.mogulsGroup = e.mogulsGroup.map { String($0.prefix(60)) }
            e.msiResults = e.msiResults.map { Array($0.filter { (1...160).contains($0.score) }.prefix(CrewResult.most)) }
            e.mogulsResults = e.mogulsResults.map { Array($0.filter { (1...160).contains($0.score) }.prefix(CrewResult.most)) }
            return e
        }
    }

    /// Newest entry per person wins.
    public static func merge(_ a: [CrewEntry], _ b: [CrewEntry]) -> [CrewEntry] {
        var all: [UUID: CrewEntry] = [:]
        for e in a + b where (all[e.id]?.updated ?? .distantPast) <= e.updated { all[e.id] = e }
        return all.values.sorted { ($0.msi, $1.name, $1.id.uuidString) > ($1.msi, $0.name, $0.id.uuidString) }
    }
}

/// Who has a place next to whom. As with the own runs, only scores of the same kind of turn and the same score version compare.
public struct CrewRanking: Sendable {
    /// Best first.
    public let ranked: [CrewEntry]
    /// A score of another kind, of an unknown kind, or none. No order among them.
    public let others: [CrewEntry]
    /// The kind of turn of the ranked scores.
    public let style: TurnStyle?

    /// The rider's own score sets the kind. Without one it is that of the entry updated last.
    public init(_ crew: [CrewEntry], me: UUID, score: (CrewEntry) -> Int, group: (CrewEntry) -> String?) {
        let known = crew.filter { score($0) > 0 && Self.style(group($0)) != nil }
        let wanted = (known.first { $0.id == me } ?? known.max { ($0.updated, $0.id.uuidString) < ($1.updated, $1.id.uuidString) }).flatMap(group)
        ranked = known.filter { group($0) == wanted }
            .sorted { (score($0), $1.name, $1.id.uuidString) > (score($1), $0.name, $0.id.uuidString) }
        let placed = Set(ranked.map(\.id))
        others = crew.filter { !placed.contains($0.id) }.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        style = Self.style(wanted)
    }

    public static func style(_ group: String?) -> TurnStyle? {
        group?.split(separator: "|").last.flatMap { TurnStyle(rawValue: String($0)) }
    }
}
