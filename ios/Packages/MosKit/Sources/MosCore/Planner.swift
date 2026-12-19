import Foundation

public struct PlanItem: Equatable, Sendable, Identifiable {
    public var id: String, title: String, minutes: Int, priority: Int      // 3 = high
    public var due: Date?
    public init(id: String, title: String, minutes: Int, priority: Int = 1, due: Date? = nil) {
        self.id = id; self.title = title; self.minutes = minutes; self.priority = priority; self.due = due
    }
}
public struct Slot: Equatable, Sendable {
    public var start: Int, end: Int         // minutes after midnight
    public init(_ start: Int, _ end: Int) { self.start = start; self.end = end }
    public func overlaps(_ o: Slot) -> Bool { start < o.end && o.start < end }
}
public struct PlannedBlock: Equatable, Sendable, Identifiable {
    public var id: String, title: String, slot: Slot
}

/// Fills the free time of a day: urgent first, then priority. Adds a break after each block.
public enum DayPlanner {
    public static func free(in day: Slot, busy: [Slot]) -> [Slot] {
        var out: [Slot] = [], t = day.start
        for b in busy.sorted(by: { $0.start < $1.start }) {
            if b.start > t { out.append(Slot(t, min(b.start, day.end))) }
            t = max(t, b.end)
        }
        if t < day.end { out.append(Slot(t, day.end)) }
        return out.filter { $0.end > $0.start }
    }

    public static func plan(_ items: [PlanItem], day: Slot, busy: [Slot], pause: Int = 10, maxBlock: Int = 45, now: Date) -> (blocks: [PlannedBlock], left: [PlanItem]) {
        let order = items.sorted { a, b in
            let da = a.due?.timeIntervalSince(now) ?? .infinity, db = b.due?.timeIntervalSince(now) ?? .infinity
            let ua = da < 36 * 3600, ub = db < 36 * 3600
            if ua != ub { return ua }
            if a.priority != b.priority { return a.priority > b.priority }
            return da != db ? da < db : a.id < b.id
        }
        var gaps = free(in: day, busy: busy), blocks: [PlannedBlock] = [], left: [PlanItem] = []
        for item in order {
            var rest = max(item.minutes, 5)
            for i in gaps.indices {
                while rest > 0, gaps[i].end - gaps[i].start >= min(rest, 15) {
                    let n = min(rest, maxBlock, gaps[i].end - gaps[i].start)
                    blocks.append(PlannedBlock(id: "\(item.id)#\(blocks.count)", title: item.title, slot: Slot(gaps[i].start, gaps[i].start + n)))
                    gaps[i].start += n + pause
                    rest -= n
                }
                if rest == 0 { break }
            }
            if rest > 0 { var r = item; r.minutes = rest; left.append(r) }
        }
        return (blocks.sorted { $0.slot.start < $1.slot.start }, left)
    }

    public static func conflicts(_ slots: [(id: String, slot: Slot)]) -> [(String, String)] {
        var out: [(String, String)] = []
        for (i, a) in slots.enumerated() { for b in slots.dropFirst(i + 1) where a.slot.overlaps(b.slot) { out.append((a.id, b.id)) } }
        return out
    }
}
