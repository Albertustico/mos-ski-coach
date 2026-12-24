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

    /// `histories` from `PisteProgress.histories`. A piste named in the question narrows the answer to it.
    public func answer(_ question: String, histories: [Int: PisteHistory], directory: PisteDirectory) -> String {
        guard case .progress(let style, let metric) = self else {
            return "I only know your recorded runs. I can't tell which piste is open or what it is like now, and I don't recommend a route."
        }
        let q = Self.words(question)
        let named = histories.values.filter { history in
            let entry = directory.entries[history.piste]
            let name = Self.words(entry.name), ref = Self.words(entry.ref)
            return (!entry.name.isEmpty && q.contains(name)) || (!entry.ref.isEmpty && q.contains(" piste" + ref))
        }
        let chosen = named.isEmpty ? Array(histories.values) : named
        if chosen.isEmpty {
            return "Not enough data. I have no recorded run that clearly followed a named piste."
        }
        func title(_ piste: Int) -> String {
            let entry = directory.entries[piste]
            return entry.area.map { "\(entry.title) (\(directory.areas[$0].name))" } ?? entry.title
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
            return text + "\nThis looks back at your recorded runs only."
        }
        let most = chosen.flatMap { h in h.groups.filter { style == nil || $0.context.style == style }.map { (h.piste, $0.samples.count) } }
            .max { ($0.1, -$0.0) < ($1.1, -$1.0) }
        var text = "Not enough data. A comparison needs \(PisteGroup.runsNeeded) runs on the same piste with the same style and snow."
        if let most { text += " The closest is \(title(most.0)) with \(most.1)." }
        if named.count == 1, let why = named[0].notEnough, style == nil { text = "\(title(named[0].piste)): \(why)" }
        return text
    }
}
