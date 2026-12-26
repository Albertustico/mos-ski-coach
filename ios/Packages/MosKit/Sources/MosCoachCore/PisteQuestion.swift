import Foundation
import MosFusion
import MosMapCore

/// Typed questions about the own progress on pistes, German and English. Answers only look back at recorded runs.
public enum PisteQuestion: Equatable, Sendable {
    /// nil style: every kind of turn.
    case progress(style: TurnStyle?, metric: PisteMetric)
    /// Which piste to ski now, or what it is like there. The app cannot know that.
    case live

    public static let suggestion = "Did I improve on a piste?"

    private static func words(_ s: String) -> String {
        " " + s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    /// nil: not about pistes, the other answers of the coach come next.
    public static func parse(_ question: String) -> PisteQuestion? {
        let q = words(question)
        func has(_ parts: String...) -> Bool { parts.contains { q.contains($0) } }
        guard has(" piste ", " pistes ", " slope ", " slopes ", " abfahrt ", " abfahrten ", " pisten ") else { return nil }
        if has(" which piste should ", " which slope should ", " where should i ", " welche piste soll", " welche abfahrt soll", " wo soll ",
               " safe ", " is it open ", " open today ", " offen ", " conditions ", " verhältnisse ", " recommend ", " empfiehl") {
            return .live
        }
        guard has(" improve ", " improved ", " got better ", " gotten better ", " am i better ", " progress ", " compare ",
                  " besser geworden ", " verbessert ", " fortschritt", " vergleich") else { return nil }
        let style: TurnStyle? = has(" short ", " kurzschw") ? .short : has(" carving ", " long turn", " lange") ? .long
            : has(" parallel", " skidded ", " gedriftet") ? .skidded : nil
        let metric: PisteMetric = has(" balance ") ? .balance : has(" edging ", " kanten") ? .edging
            : has(" rotary ", " rotation ", " drehung") ? .rotary : has(" rhythm ", " rhythmus ") ? .rhythm : .iq
        return .progress(style: style, metric: metric)
    }

    /// Words of a question that name no piste, although a few pistes are called "Piste" or "Die Lange".
    private static let everyday = Set(words("""
        ski a all am an and any are at been did do does for from get got gotten has have how i in is it last less me more much my new of on or our \
        run runs season show since tell than that the these this to today was were week what when where which with year yesterday \
        piste pistes slope slopes improve improved better progress compare comparison skiing skied technique \
        short long carving carved turn turns parallel skidded balance edging rotary rhythm black red blue easy steep \
        ab am auf aus bei beim bin das dem den der des die dort ein eine einem einen einer eben es für gestern habe hat heute ich im in ist \
        jahr letzte letzten letzter mein meine meinem meinen meiner meines mich mir mit mitte nr nummer saison seit sich sind so um und von vom wie wo woche zu zum zur \
        abfahrt abfahrten pisten besser geworden verbessert fortschritt fortschritte vergleich vergleiche vergleichen welche welchem welchen welcher zeig zeige \
        kurzschwung kurzschwünge kurze lange langen schwung schwünge schwüngen technik gedriftet kanten rotation drehung rhythmus \
        schwarze schwarzen rote roten blaue blauen grün leichte leichten steile steilen
        """).split(separator: " ").map(String.init))

    /// What follows "piste" and has a digit, like "7" or "25a".
    private static func number(_ q: String) -> String? {
        let all = q.split(separator: " ")
        return zip(all, all.dropFirst()).lazy.compactMap { before, word -> String? in
            ["piste", "slope", "abfahrt", "nr", "nummer", "number"].contains(before) && word.contains(where: \.isNumber) ? String(word) : nil
        }.first
    }

    /// The pistes of the map that the question can mean, whether they were skied or not. Empty if it names none.
    private static func named(_ q: String, in directory: PisteDirectory) -> [PisteDirectory.Entry] {
        let number = number(q), pistes = directory.entries.filter { !$0.isLift && $0.isNamed }
        var byName: [(name: String, entry: PisteDirectory.Entry)] = pistes.compactMap { entry in
            let name = words(entry.name), parts = name.split(separator: " ").map(String.init)
            guard q.contains(name), !parts.allSatisfy(everyday.contains) else { return nil }
            // "7" or "4a" as a name is a number like any other
            if parts.count == 1, parts[0].contains(where: \.isNumber), parts[0] != number { return nil }
            return (name, entry)
        }
        // "Panorama Nord" does not mean the piste "Panorama"
        let names = Set(byName.map(\.name))
        byName.removeAll { one in names.contains { $0 != one.name && $0.contains(one.name) } }
        let byNumber = number.map { n in pistes.filter { words($0.ref) == " \(n) " } } ?? []
        var found = byName.map(\.entry)
        if found.isEmpty { found = byNumber } else if case let both = found.filter({ byNumber.contains($0) }), !both.isEmpty { found = both }
        // the same name in several places: the question may say which one
        let rest = names.reduce(q) { $0.replacingOccurrences(of: $1, with: " ") }
        let there = found.filter { entry in
            entry.area.map { words(directory.areas[$0].name).split(separator: " ").contains { $0.count > 2 && !everyday.contains(String($0)) && rest.contains(" \($0) ") } } == true
        }
        return there.isEmpty ? found : there
    }

    /// `histories` from `PisteProgress.histories`. A piste named in the question is looked up on the map first, and then the answer
    /// is about that one only, also if there is nothing to say.
    public func answer(_ question: String, histories: [Int: PisteHistory], directory: PisteDirectory) -> String {
        guard case .progress(let style, let metric) = self else {
            return "I only know your recorded runs. I can't tell which piste is open or what it is like now, and I don't recommend a route."
        }
        let q = Self.words(question), named = Self.named(q, in: directory)
        func title(_ piste: Int) -> String {
            let entry = directory.entries[piste]
            return entry.area.map { "\(entry.title) (\(directory.areas[$0].name))" } ?? entry.title
        }
        if named.isEmpty, let number = Self.number(q) { return "I can't find a piste \(number) on the map, so I have nothing to compare." }
        let chosen = named.isEmpty ? Array(histories.values) : named.compactMap { histories[$0.id] }
        if chosen.isEmpty {
            switch named.count {
            case 0: return "Not enough data. I have no recorded run that clearly followed a named piste."
            case 1: return "Not enough data. I have no recorded run that clearly followed \(title(named[0].id))."
            default: return "Not enough data. \(named.count) pistes on the map fit your question, and I have no recorded run that clearly followed one of them."
            }
        }
        // never answer about other pistes without saying so
        var about = ""
        if named.isEmpty, q.split(separator: " ").contains(where: { !Self.everyday.contains(String($0)) && !$0.contains(where: \.isNumber) }) {
            about = "I found no piste name in your question that is on the map. This is about all pistes you skied.\n"
        } else if chosen.count > 1, !named.isEmpty {
            about = "\(chosen.count) pistes you skied fit your question. They are not counted together.\n"
        }
        var lines: [(date: Date, piste: Int, text: String)] = []
        for history in chosen {
            for group in history.groups where style == nil || group.context.style == style {
                guard let c = group.comparison(metric), let date = group.samples.last?.start else { continue }
                let change = c.change == 0 ? "no change" : "\(abs(c.change)) \(c.change > 0 ? "higher" : "lower")"
                lines.append((date, history.piste, "\(title(history.piste)), \(group.context.title): median \(metric.title) "
                    + "\(c.earlier.median) in your first \(c.earlier.runs.count) comparable runs, \(c.latest.median) in your latest \(c.latest.runs.count), \(change)."))
            }
        }
        // the latest skied first: pistes are never ranked against each other
        lines.sort { $0.date != $1.date ? $0.date > $1.date : $0.piste < $1.piste }
        if !lines.isEmpty {
            var text = lines.prefix(4).map(\.text).joined(separator: "\n")
            if lines.count > 4 { text += "\nMore under Resorts, on each piste." }
            return about + text + "\nThis looks back at your recorded runs only."
        }
        let most = chosen.flatMap { h in h.groups.filter { style == nil || $0.context.style == style }.map { (h.piste, $0.count(metric)) } }
            .max { ($0.1, -$0.0) < ($1.1, -$1.0) }
        var text = "Not enough data. A comparison needs \(PisteGroup.runsNeeded) runs on the same piste with the same style and snow."
        if let most { text += " The closest is \(title(most.0)) with \(most.1)." }
        if !named.isEmpty, chosen.count == 1, let why = chosen[0].notEnough(metric), style == nil { text = "\(title(chosen[0].piste)): \(why)" }
        return about + text
    }
}
