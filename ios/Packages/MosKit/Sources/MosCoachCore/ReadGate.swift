import Foundation

/// Lets either any number of readers beside the screen or one removal at the database. SwiftData ends the app if a run disappears
/// while another context still reads it. A removal has priority: readers look at `isWanted` between two runs and go on afterwards.
public final class ReadGate: @unchecked Sendable {
    private let state = NSCondition()
    private var readers = 0, waiting = 0, removing = false

    public init() {}

    /// True while a removal waits. A reader should then return from `read` soon.
    public var isWanted: Bool {
        state.lock(); defer { state.unlock() }
        return waiting > 0
    }

    public func read<T>(_ body: () throws -> T) rethrows -> T {
        state.lock()
        while removing || waiting > 0 { state.wait() }
        readers += 1
        state.unlock()
        defer { leave { readers -= 1 } }
        return try body()
    }

    /// Not from inside `read` or `remove`.
    public func remove<T>(_ body: () throws -> T) rethrows -> T {
        state.lock()
        waiting += 1
        while removing || readers > 0 { state.wait() }
        waiting -= 1
        removing = true
        state.unlock()
        defer { leave { removing = false } }
        return try body()
    }

    private func leave(_ change: () -> Void) {
        state.lock()
        change()
        state.broadcast()
        state.unlock()
    }
}
