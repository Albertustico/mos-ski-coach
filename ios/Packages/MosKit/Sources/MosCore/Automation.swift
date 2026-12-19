import Foundation

public enum ContextKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case morning, bus, school, sport, ski, home, evening
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .morning: "Morgen"
        case .bus: "Bus"
        case .school: "Schule"
        case .sport: "Sport"
        case .ski: "Ski"
        case .home: "Zuhause"
        case .evening: "Abend"
        }
    }
    /// School is quiet: only important messages are spoken.
    public var minimumPriority: AnnouncementPriority { self == .school ? .alarm : .low }
}

public enum AutomationTrigger: Codable, Equatable, Sendable {
    case time(minutes: Int, weekdays: Set<Int>)     // minutes after midnight, Calendar weekday 1 = Sunday, empty = daily
    case context(ContextKind)
    case sessionStarted(String)                     // "ski", "run", "bus"
    case sessionFinished(String)
    case taskDue(hoursBefore: Int)
    case sensorLost
    case projectReport
}

public enum AutomationAction: Codable, Equatable, Sendable {
    case briefing, say(String), switchContext(ContextKind), switchTheme(String), open(String), notify(String)
}

public struct AutomationRuleSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var trigger: AutomationTrigger
    public var action: AutomationAction
    public var cooldown: Double
    public init(id: UUID = UUID(), name: String, enabled: Bool = true, trigger: AutomationTrigger, action: AutomationAction, cooldown: Double = 60) {
        self.id = id; self.name = name; self.enabled = enabled; self.trigger = trigger; self.action = action; self.cooldown = cooldown
    }
}

public enum AutomationEventKind: Equatable, Sendable {
    case tick, context(ContextKind), sessionStarted(String), sessionFinished(String), taskDue(id: String, hours: Double), sensorLost, projectReport
}

public struct AutomationLogEntry: Codable, Equatable, Sendable {
    public var date: Date; public var rule: String; public var result: String
    public init(date: Date, rule: String, result: String) { self.date = date; self.rule = rule; self.result = result }
}

/// Matches events against the rules the user switched on. Pure: returns actions, does not perform them.
public struct AutomationEngine: Sendable {
    private var lastFired: [String: Date] = [:]
    public private(set) var log: [AutomationLogEntry] = []
    public init() {}

    public mutating func handle(_ event: AutomationEventKind, rules: [AutomationRuleSpec], now: Date, calendar: Calendar) -> [AutomationAction] {
        var out: [AutomationAction] = []
        for r in rules where r.enabled {
            guard let key = match(r.trigger, event, now, calendar) else { continue }
            let id = r.id.uuidString + key
            if let last = lastFired[id], now.timeIntervalSince(last) < (key.hasPrefix("t") ? 86400 : r.cooldown) { continue }
            lastFired[id] = now
            guard !out.contains(r.action) else { continue }     // two rules, same action: do it once
            out.append(r.action)
            log.append(AutomationLogEntry(date: now, rule: r.name, result: "ausgeführt"))
        }
        if log.count > 200 { log.removeFirst(log.count - 200) }
        return out
    }

    /// nil = no match, otherwise a key that makes repeated events of the same kind recognisable
    private func match(_ t: AutomationTrigger, _ e: AutomationEventKind, _ now: Date, _ cal: Calendar) -> String? {
        switch (t, e) {
        case let (.time(minutes, days), .tick):
            let c = cal.dateComponents([.hour, .minute, .weekday], from: now)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            // the app may wake up late, so a time counts for ten minutes, but only once a day
            guard m >= minutes, m < minutes + 10, days.isEmpty || days.contains(c.weekday ?? 0) else { return nil }
            return "t\(cal.startOfDay(for: now).timeIntervalSince1970)"
        case let (.context(a), .context(b)): return a == b ? "" : nil
        case let (.sessionStarted(a), .sessionStarted(b)): return a == b ? "" : nil
        case let (.sessionFinished(a), .sessionFinished(b)): return a == b ? "" : nil
        case let (.taskDue(limit), .taskDue(id, hours)): return hours >= 0 && hours <= Double(limit) ? id : nil
        case (.sensorLost, .sensorLost), (.projectReport, .projectReport): return ""
        default: return nil
        }
    }

    /// Context suggestion from clock and timetable. The user decides, nothing switches without a rule.
    public static func suggestedContext(now: Date, calendar: Calendar, hasLessonNow: Bool) -> ContextKind {
        if hasLessonNow { return .school }
        switch calendar.component(.hour, from: now) {
        case 5..<10: return .morning
        case 18...23, 0..<5: return .evening
        default: return .home
        }
    }
}
