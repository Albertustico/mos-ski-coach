import Foundation

/// german.json: what a German iOS voice says instead of the English text. The app thinks and shows everything in English, so the
/// words are only exchanged when the voice begins. The keys are the English texts, or the names of the recordings.
public struct GermanCoach: Sendable {
    private struct File: Decodable { var clips, openers, tails, names, sentences: [String: String] }
    private struct Pattern: Sendable { let regex: NSRegularExpression, slots: [String], german: String }
    private let plain, openers, tails, names: [String: String]
    private let patterns: [Pattern]
    public static let empty = GermanCoach(File(clips: [:], openers: [:], tails: [:], names: [:], sentences: [:]), english: [:])

    /// `english`: the text of a recording by its name.
    public init(json: Data, english: [String: String]) throws {
        self.init(try JSONDecoder().decode(File.self, from: json), english: english)
    }
    private init(_ file: File, english: [String: String]) {
        var plain = file.sentences.filter { !$0.key.contains("{") }
        for (id, text) in file.clips { if let key = english[id] { plain[key] = text } }
        self.plain = plain
        openers = file.openers; tails = file.tails; names = file.names
        // the pattern with the most fixed words first
        patterns = file.sentences.filter { $0.key.contains("{") }.sorted { ($0.key.count, $0.key) > ($1.key.count, $1.key) }.compactMap(Self.pattern)
    }
    private static func pattern(_ english: String, _ german: String) -> Pattern? {
        var regex = "^", slots = [String]()
        for part in english.split(separator: "{", omittingEmptySubsequences: false).enumerated() {
            guard part.offset > 0, let end = part.element.firstIndex(of: "}") else {
                regex += NSRegularExpression.escapedPattern(for: String(part.element))
                continue
            }
            let slot = String(part.element[..<end])
            slots.append(slot)
            regex += (slot == "name" ? "(.+?)" : "(-?[0-9]+(?:\\.[0-9]+)?)") + NSRegularExpression.escapedPattern(for: String(part.element[part.element.index(after: end)...]))
        }
        return (try? NSRegularExpression(pattern: regex + "$")).map { Pattern(regex: $0, slots: slots, german: german) }
    }

    /// nil: some part of the text has no German words. Then nothing of it is translated.
    public func say(_ english: String) -> String? {
        let text = english.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        if let known = one(text) { return known }
        var out = [String]()
        for sentence in Self.sentences(text) {
            guard let german = one(sentence) else { return nil }
            out.append(german)
        }
        return out.joined(separator: " ")
    }
    private static func sentences(_ text: String) -> [String] {
        var out = [String](), current = ""
        for word in text.split(separator: " ") {
            current += (current.isEmpty ? "" : " ") + word
            if let last = word.last, ".!?".contains(last) { out.append(current); current = "" }
        }
        return current.isEmpty ? out : out + [current]
    }
    private func one(_ text: String) -> String? {
        if let known = plain[text] { return known }
        if let comma = text.range(of: ", "), let opener = openers[String(text[..<comma.lowerBound])], let tail = tails[String(text[comma.upperBound...])] {
            return opener + ": " + tail
        }
        let whole = NSRange(text.startIndex..., in: text)
        next: for pattern in patterns {
            guard let match = pattern.regex.firstMatch(in: text, range: whole) else { continue }
            var german = pattern.german
            for (i, slot) in pattern.slots.enumerated() {
                guard let range = Range(match.range(at: i + 1), in: text) else { continue next }
                let found = String(text[range])
                guard let word = slot == "name" ? names[found.lowercased()] : Self.number(found) else { continue next }
                german = german.replacingOccurrences(of: "{" + slot + "}", with: word)
            }
            return german.prefix(1).uppercased() + german.dropFirst()
        }
        return nil
    }
    /// "4.5" is "4,5", and "62.0" is "62".
    private static func number(_ text: String) -> String {
        (text.hasSuffix(".0") ? String(text.dropLast(2)) : text).replacingOccurrences(of: ".", with: ",")
    }
}
