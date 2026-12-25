import Foundation
import MosFusion

/// A file with scores from friends, checked and not yet taken over. Nothing changes before the rider confirms it.
/// The values come from another phone. They are plausible, not verified.
public struct CrewImport: Equatable, Sendable {
    public static let maxBytes = 64 * 1024
    /// People in the list, the rider included.
    public static let capacity = 50
    /// Clocks of two phones differ a little. Anything later than this is no date of a real score.
    public static let clockTolerance = 300.0

    public enum Problem: LocalizedError, Equatable {
        case tooLarge, unreadable, tooMany
        public var errorDescription: String? {
            switch self {
            case .tooLarge: return "This file is too large for friend scores."
            case .unreadable: return "This file contains no friend scores."
            case .tooMany: return "This file contains more than \(CrewImport.capacity) people."
            }
        }
    }

    public enum Refusal: Equatable, Sendable {
        case own, implausible, future, contradiction, older, full
        public var reason: String {
            switch self {
            case .own: return "This is your own entry. It stays as it is."
            case .implausible: return "The values are not possible."
            case .future: return "The date lies in the future. Check the clocks of both phones."
            case .contradiction: return "There are different values with the same date. Ask for a new file."
            case .older: return "You already have newer values."
            case .full: return "Your list is full."
            }
        }
    }

    public struct Refused: Equatable, Sendable {
        public let name: String
        public let refusal: Refusal
    }

    /// Not in the list yet, also somebody who was removed before.
    public private(set) var new: [CrewEntry] = []
    /// Newer values of somebody in the list.
    public private(set) var updated: [CrewEntry] = []
    /// In the list with exactly these values.
    public private(set) var known: [CrewEntry] = []
    public private(set) var refused: [Refused] = []
    public var changes: [CrewEntry] { new + updated }

    /// Reads at most one byte more than allowed, however large the file is.
    public static func read(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maxBytes + 1) ?? Data()
        guard data.count <= maxBytes else { throw Problem.tooLarge }
        return data
    }

    public init(_ data: Data, into crew: [CrewEntry], me: UUID, now: Date = Date()) throws {
        guard data.count <= Self.maxBytes else { throw Problem.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let rows = try? decoder.decode([CrewEntry].self, from: data), !rows.isEmpty else { throw Problem.unreadable }
        guard rows.count <= Self.capacity else { throw Problem.tooMany }

        let latest = now.addingTimeInterval(Self.clockTolerance)
        var order = [UUID](), valid = [UUID: [CrewEntry]]()
        for row in rows {
            var e = row
            e.name = Self.name(row.name)
            if e.id == me { refuse(e, .own) }
            else if !Self.plausible(e) { refuse(e, .implausible) }
            else if e.updated > latest { refuse(e, .future) }
            else {
                if valid[e.id] == nil { order.append(e.id) }
                valid[e.id, default: []].append(e)
            }
        }
        var places = Self.capacity - Set(crew.map(\.id)).union([me]).count
        for id in order {
            guard let all = valid[id], let e = all.max(by: { $0.updated < $1.updated }) else { continue }
            guard all.allSatisfy({ $0 == e || $0.updated < e.updated }) else { refuse(e, .contradiction); continue }
            // a date in the future may be in the list from an earlier version and must not block real values
            if var old = crew.first(where: { $0.id == id }) {
                old.name = Self.name(old.name)      // earlier versions kept it as it was
                if old == e { known.append(e) }
                else if old.updated > latest || old.updated < e.updated { updated.append(e) }
                else { refuse(e, old.updated == e.updated ? .contradiction : .older) }
            } else if places > 0 { places -= 1; new.append(e) }
            else { refuse(e, .full) }
        }
    }

    /// The list after the rider has confirmed.
    public func applied(to crew: [CrewEntry]) -> [CrewEntry] {
        let ids = Set(changes.map(\.id))
        return CrewEntry.merge(crew.filter { !ids.contains($0.id) }, changes)
    }

    private mutating func refuse(_ e: CrewEntry, _ why: Refusal) { refused.append(Refused(name: e.name, refusal: why)) }

    private static func plausible(_ e: CrewEntry) -> Bool {
        (0...160).contains(e.msi) && (0...160).contains(e.moguls) && (0...90).contains(e.edge)
            && [e.msiGroup, e.mogulsGroup].allSatisfy { ($0?.count ?? 0) <= 60 }
            && plausible(e.msiResults, best: e.msi, card: e.updated) && plausible(e.mogulsResults, best: e.moguls, card: e.updated)
    }

    /// No result above the best value of the card and none skied after the card was made.
    private static func plausible(_ results: [CrewResult]?, best: Int, card: Date) -> Bool {
        guard let results else { return true }
        return results.count <= CrewResult.most
            && results.allSatisfy { $0.score > 0 && $0.score <= best && $0.date <= card.addingTimeInterval(clockTolerance) }
    }

    /// One short line, whatever the file says.
    private static func name(_ raw: String) -> String {
        let line = raw.split { $0.isWhitespace || $0.unicodeScalars.allSatisfy(CharacterSet.controlCharacters.subtracting(["\u{200D}"]).contains) }
            .joined(separator: " ")
        // "Ich" is what an app without a typed name stores, and would read as the own row
        return line.isEmpty || line == "Ich" ? "No name" : String(line.prefix(24))
    }
}

public extension CrewEntry {
    /// "Alto:IQ 120 in short turns." with a note if the score gets no place because of its version. `own`: the entry of the rider,
    /// whose last score can be of an earlier version than this app. Without a score of their own today's version counts.
    func scoreSentence(beside own: CrewEntry?) -> String {
        guard msi > 0 else { return "No \(ScoreName.title) yet." }
        guard let group = msiGroup, let style = CrewRanking.style(group) else { return "\(ScoreName.title) \(msi) from an older file, without a place." }
        let text = "\(ScoreName.title) \(msi) in \(style.title.lowercased())."
        let version = own.flatMap { $0.msi > 0 && CrewRanking.style($0.msiGroup) != nil ? $0.msiGroup : nil }?.split(separator: "|").first.map(String.init)
        return group.hasPrefix((version ?? AltoScore.currentVersion) + "|") ? text : text + " Another score version, without a place next to yours."
    }
}
