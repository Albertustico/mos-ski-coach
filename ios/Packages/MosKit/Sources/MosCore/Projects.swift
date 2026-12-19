import Foundation

public struct ProjectOrder: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable { case queued, sent, done, failed }
    public var id: UUID, project: String, title: String, text: String, tags: [String], priority: Int, created: Date
    public var state: State, attempts: Int, lastError: String?
    public init(id: UUID = UUID(), project: String, title: String, text: String, tags: [String] = [], priority: Int = 1, created: Date,
                state: State = .queued, attempts: Int = 0, lastError: String? = nil) {
        self.id = id; self.project = project; self.title = title; self.text = text; self.tags = tags; self.priority = priority
        self.created = created; self.state = state; self.attempts = attempts; self.lastError = lastError
    }
}

/// Offline queue for orders to the computer. Failed orders are tried again a limited number of times.
public struct OrderQueue: Codable, Equatable, Sendable {
    public private(set) var orders: [ProjectOrder] = []
    public static let maxAttempts = 5
    public init(_ orders: [ProjectOrder] = []) { self.orders = orders }

    /// false = the same order is already waiting
    @discardableResult public mutating func add(_ o: ProjectOrder) -> Bool {
        guard !orders.contains(where: { $0.id == o.id || ($0.state == .queued && $0.project == o.project && GermanText.fold($0.text) == GermanText.fold(o.text)) }) else { return false }
        orders.append(o)
        return true
    }
    public var next: ProjectOrder? {
        orders.filter { $0.state == .queued }.min { $0.priority != $1.priority ? $0.priority > $1.priority : $0.created < $1.created }
    }
    public mutating func sent(_ id: UUID) { change(id) { $0.state = .sent; $0.lastError = nil } }
    public mutating func failed(_ id: UUID, error: String) {
        change(id) { $0.attempts += 1; $0.lastError = error; if $0.attempts >= Self.maxAttempts { $0.state = .failed } }
    }
    public mutating func retry(_ id: UUID) { change(id) { $0.state = .queued; $0.attempts = 0; $0.lastError = nil } }
    public mutating func finish(_ id: UUID, ok: Bool) { change(id) { $0.state = ok ? .done : .failed } }
    public mutating func remove(_ id: UUID) { orders.removeAll { $0.id == id } }
    private mutating func change(_ id: UUID, _ f: (inout ProjectOrder) -> Void) { if let i = orders.firstIndex(where: { $0.id == id }) { f(&orders[i]) } }

    /// Short title from a spoken idea: first sentence, at most eight words.
    public static func title(from text: String) -> String {
        let s = SentenceSplitter.split(text).first ?? text
        let w = s.split(separator: " ")
        return w.prefix(8).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + (w.count > 8 ? " …" : "")
    }
}
