import Foundation

/// Results that are asked for again and again. It holds at most twice `capacity` of them: when the newer half is full, the older half,
/// in which nothing was used since, goes. Safe on every thread.
public final class RecentCache<Key: Hashable, Value>: @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var newer = [Key: Value](), older = [Key: Value]()

    public init(capacity: Int) { self.capacity = max(1, capacity) }

    public var count: Int { lock.withLock { newer.count + older.count } }

    public subscript(_ key: Key) -> Value? {
        get {
            lock.withLock {
                if let v = newer[key] { return v }
                guard let v = older.removeValue(forKey: key) else { return nil }
                keep(v, key)
                return v
            }
        }
        set {
            lock.withLock {
                older[key] = nil
                if let newValue { keep(newValue, key) } else { newer[key] = nil }
            }
        }
    }

    private func keep(_ value: Value, _ key: Key) {
        if newer.count >= capacity, newer[key] == nil { older = newer; newer = [:] }
        newer[key] = value
    }
}

/// Bytes as a key. `Data` alone looks at its first 80 bytes only, and stored summaries often begin alike.
struct BytesKey: Hashable {
    let data: Data
    static func == (a: Self, b: Self) -> Bool { a.data == b.data }
    func hash(into hasher: inout Hasher) { data.withUnsafeBytes { hasher.combine(bytes: $0) } }
}
