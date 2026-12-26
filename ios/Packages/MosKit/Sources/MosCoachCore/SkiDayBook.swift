import Foundation

/// What the rider writes down about a ski day. Nothing here is measured, and nothing here changes a score.
public struct SkiDayNote: Equatable, Sendable {
    /// Snow as the rider saw it. It stands next to the estimate of the sensors and never replaces it.
    public enum Snow: String, CaseIterable, Sendable {
        case groomed, hard, ice, powder, slush, bumps, crud
        public var title: String {
            switch self {
            case .groomed: return "Groomed"
            case .hard: return "Hard"
            case .ice: return "Icy"
            case .powder: return "Fresh snow"
            case .slush: return "Slush"
            case .bumps: return "Bumps"
            case .crud: return "Cut up"
            }
        }
    }
    public var text = ""
    public var skis = ""
    public var boots = ""
    public var snow: Set<Snow> = []
    public init() {}
    public var isEmpty: Bool { text.isEmpty && skis.isEmpty && boots.isEmpty && snow.isEmpty }
}

/// Notes by calendar day in a small file of their own, so that the database of the runs does not change.
/// Fields that this version does not know are kept when the file is written again.
public struct SkiDayBook {
    public enum Problem: Error { case newerVersion, damaged }
    private static let version = 1
    private static let textLimit = 2000, nameLimit = 80

    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SkiDays.json")
    }

    private let file: URL
    private var days: [String: [String: Any]] = [:]
    private var rest: [String: Any] = [:]
    /// Set if the file could not be used. A damaged file was renamed, a file of a newer app stays and is not written.
    public private(set) var problem: Problem?
    /// A new one after every change, so that a view knows when to read the notes again.
    public private(set) var revision = UUID()

    public init(_ url: URL = SkiDayBook.url) {
        file = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let data = try? Data(contentsOf: url), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let version = root["version"] as? Int else {
            problem = .damaged
            let kept = url.deletingPathExtension().path + ".damaged-\(UUID().uuidString.prefix(8)).json"
            try? FileManager.default.moveItem(atPath: url.path, toPath: kept)
            return
        }
        if version > Self.version { problem = .newerVersion }
        rest = root
        days = (root["days"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }

    /// The calendar day where the rider is, for example 2027-02-13.
    public static func key(_ date: Date, _ zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    public func note(on date: Date, _ zone: TimeZone = .current) -> SkiDayNote {
        var n = SkiDayNote()
        guard let day = days[Self.key(date, zone)] else { return n }
        n.text = day["text"] as? String ?? ""
        n.skis = day["skis"] as? String ?? ""
        n.boots = day["boots"] as? String ?? ""
        n.snow = Set((day["snow"] as? [Any] ?? []).compactMap { ($0 as? String).flatMap(SkiDayNote.Snow.init) })
        return n
    }

    private static func clean(_ s: String, _ limit: Int) -> String? {
        let t = String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        return t.isEmpty ? nil : t
    }

    /// Writes the file at once. If this throws, nothing has changed.
    public mutating func set(_ note: SkiDayNote, on date: Date, _ zone: TimeZone = .current) throws {
        if problem == .newerVersion { throw Problem.newerVersion }
        let key = Self.key(date, zone)
        var day = days[key] ?? [:]
        let unknown = (day["snow"] as? [Any] ?? []).compactMap { $0 as? String }.filter { SkiDayNote.Snow(rawValue: $0) == nil }
        let snow = SkiDayNote.Snow.allCases.filter(note.snow.contains).map(\.rawValue) + unknown
        day["text"] = Self.clean(note.text, Self.textLimit)
        day["skis"] = Self.clean(note.skis, Self.nameLimit)
        day["boots"] = Self.clean(note.boots, Self.nameLimit)
        day["snow"] = snow.isEmpty ? nil : snow
        var next = days
        next[key] = day.isEmpty ? nil : day
        var root = rest
        root["days"] = next
        try write(root)
        days = next
    }

    private mutating func write(_ new: [String: Any]) throws {
        if problem == .newerVersion { throw Problem.newerVersion }
        var root = new
        root["version"] = Self.version
        let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        rest = root
        problem = nil
        revision = UUID()
    }

    // MARK: segments

    /// The same file as the day notes, under "segments". A run is found like in the journal, by its ID or else its start.
    private static func key(_ run: RunMark) -> String { run.id?.uuidString ?? "t\(Int64((run.start.timeIntervalSince1970 * 1000).rounded()))" }
    private var segments: [String: Any] { rest["segments"] as? [String: Any] ?? [:] }

    /// Everything said about segments of this run, also about segments that no longer exist in this form.
    public func segmentNotes(of run: RunMark) -> [SegmentNote] {
        (segments[Self.key(run)] as? [Any] ?? []).compactMap {
            guard let data = try? JSONSerialization.data(withJSONObject: $0) else { return nil }
            return try? JSONDecoder().decode(SegmentNote.self, from: data)
        }
    }

    public func segmentNote(of run: RunMark, range: SegmentNote.Range) -> SegmentNote? {
        segmentNotes(of: run).first { $0.range.matches(range) }
    }

    /// Replaces the answer for these turns. An empty note removes it. Writes at once; if this throws, nothing has changed.
    public mutating func set(_ note: SegmentNote, of run: RunMark) throws {
        var notes = segmentNotes(of: run).filter { !$0.range.matches(note.range) }
        if !note.isEmpty { notes.append(note) }
        try replace(notes, of: run)
    }

    /// Call when a run is deleted.
    public mutating func removeSegmentNotes(of run: RunMark) throws {
        guard segments[Self.key(run)] != nil else { return }
        try replace([], of: run)
    }

    private mutating func replace(_ notes: [SegmentNote], of run: RunMark) throws {
        var all = segments
        all[Self.key(run)] = notes.isEmpty ? nil : try notes.sorted { $0.range.from < $1.range.from }.map {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
        }
        var root = rest
        root["days"] = days
        root["segments"] = all.isEmpty ? nil : all
        try write(root)
    }

    private var recordings: [String: Any] { rest["recordings"] as? [String: Any] ?? [:] }

    /// Equipment and note of one recording, found by the time it started. A day can hold several.
    /// What was written for the whole day stays with the day and is never divided among them.
    public func note(recording start: Date) -> SkiDayNote {
        var n = SkiDayNote()
        guard let entry = recordings[HealthDay.key(start)] as? [String: Any] else { return n }
        n.text = entry["text"] as? String ?? ""
        n.skis = entry["skis"] as? String ?? ""
        n.boots = entry["boots"] as? String ?? ""
        return n
    }

    /// One entry per recording, a new choice replaces it. Snow belongs to the day and is not kept here.
    /// Writes the file at once. If this throws, nothing has changed.
    public mutating func set(_ note: SkiDayNote, recording start: Date) throws {
        if problem == .newerVersion { throw Problem.newerVersion }
        let key = HealthDay.key(start)
        var all = recordings
        var entry = all[key] as? [String: Any] ?? [:]
        entry["text"] = Self.clean(note.text, Self.textLimit)
        entry["skis"] = Self.clean(note.skis, Self.nameLimit)
        entry["boots"] = Self.clean(note.boots, Self.nameLimit)
        all[key] = entry.isEmpty ? nil : entry
        var root = rest
        root["days"] = days
        root["recordings"] = all.isEmpty ? nil : all
        try write(root)
    }

    /// Adds the notes of another iPhone. Where both have written something about the same day, recording or run, the one here stays.
    /// If this throws, nothing has changed.
    public mutating func add(_ data: Data) throws {
        guard let other = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let version = other["version"] as? Int else { throw Problem.damaged }
        guard version <= Self.version else { throw Problem.newerVersion }
        var root = rest
        root["days"] = days
        for (key, value) in other where key != "version" {
            guard let more = value as? [String: Any] else { if root[key] == nil { root[key] = value }; continue }
            root[key] = (root[key] as? [String: Any] ?? [:]).merging(more) { mine, _ in mine }
        }
        try write(root)
        days = (root["days"] as? [String: Any] ?? [:]).compactMapValues { $0 as? [String: Any] }
    }

    /// The skis and boots of the last day before this one, as a suggestion. The rider has to accept it.
    public func lastEquipment(before date: Date, _ zone: TimeZone = .current) -> (skis: String, boots: String)? {
        let key = Self.key(date, zone)
        for day in days.keys.sorted(by: >) where day < key {
            let skis = days[day]?["skis"] as? String ?? "", boots = days[day]?["boots"] as? String ?? ""
            if !skis.isEmpty || !boots.isEmpty { return (skis, boots) }
        }
        return nil
    }
}
