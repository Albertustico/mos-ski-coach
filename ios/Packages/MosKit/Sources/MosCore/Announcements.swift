import Foundation

/// Order of importance for everything that is spoken.
public enum AnnouncementPriority: Int, Codable, Sendable, Comparable, CaseIterable {
    case low = 0, normal, coaching, important, alarm
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct Announcement: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var text: String
    public var priority: AnnouncementPriority
    /// Same key = same kind of message. Used against repetition.
    public var key: String?
    public var cooldown: Double         // seconds until the same key may be spoken again
    public var expires: Double?         // seconds after creation: an old speed value is worthless
    public var created: Double

    public init(_ text: String, priority: AnnouncementPriority = .normal, key: String? = nil,
                cooldown: Double = 0, expires: Double? = nil, created: Double, id: UUID = UUID()) {
        self.id = id; self.text = text; self.priority = priority; self.key = key
        self.cooldown = cooldown; self.expires = expires; self.created = created
    }
}

/// Decides what is spoken next. No audio in here, so it can be tested.
public struct AnnouncementQueue: Sendable {
    public enum Decision: Equatable, Sendable { case queued, interrupt, rejected(Reason) }
    public enum Reason: Equatable, Sendable { case muted, quiet, cooldown, duplicate, empty }

    public private(set) var waiting: [Announcement] = []
    public private(set) var current: Announcement?
    public var muted = false
    /// Quiet mode (school, night): only this priority and above gets through.
    public var minimum = AnnouncementPriority.low
    private var lastSpoken: [String: Double] = [:]

    public init() {}

    public mutating func add(_ a: Announcement, now: Double) -> Decision {
        guard !a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .rejected(.empty) }
        if muted && a.priority < .alarm { return .rejected(.muted) }
        if a.priority < minimum { return .rejected(.quiet) }
        if let k = a.key {
            if let t = lastSpoken[k], now - t < a.cooldown { return .rejected(.cooldown) }
            if let i = waiting.firstIndex(where: { $0.key == k }) {
                waiting[i] = a          // newer value replaces the waiting one
                sort()
                return .rejected(.duplicate)
            }
            if current?.key == k, a.cooldown > 0 { return .rejected(.duplicate) }
        }
        waiting.append(a)
        sort()
        if let c = current, a.priority >= .important, a.priority > c.priority { return .interrupt }
        return .queued
    }

    private mutating func sort() {
        waiting.sort { $0.priority != $1.priority ? $0.priority > $1.priority : $0.created < $1.created }
    }

    /// Takes the next valid message and marks it as being spoken.
    public mutating func next(now: Double) -> Announcement? {
        waiting.removeAll { a in a.expires.map { now - a.created > $0 } ?? false }
        guard !waiting.isEmpty else { current = nil; return nil }
        let a = waiting.removeFirst()
        current = a
        if let k = a.key { lastSpoken[k] = now }
        return a
    }

    public mutating func finished() { current = nil }
    public mutating func clear() { waiting = []; current = nil }
}
