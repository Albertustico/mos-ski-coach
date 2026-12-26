import Foundation
import XCTest
@testable import MosCoachCore

final class ReadGateTests: XCTestCase {
    /// Stands for the database: whoever reads a run that is gone would end the app.
    private final class Runs: @unchecked Sendable {
        private let lock = NSLock()
        private var ids = Set(0..<40), lost = 0, seen = 0
        func has(_ id: Int) -> Bool { lock.withLock { ids.contains(id) } }
        func use(_ id: Int) { lock.withLock { if ids.contains(id) { seen += 1 } else { lost += 1 } } }
        func remove(_ id: Int) { _ = lock.withLock { ids.remove(id) } }
        var result: (lost: Int, seen: Int) { lock.withLock { (lost, seen) } }
    }

    func testNoRunDisappearsWhileItIsRead() {
        let gate = ReadGate(), runs = Runs(), done = DispatchGroup()
        for _ in 0..<3 {
            DispatchQueue.global().async(group: done) {
                var left = Array(0..<40)
                while !left.isEmpty {
                    gate.read {
                        // what is there now, as the reader fetches it
                        left.removeAll { !runs.has($0) }
                        while let id = left.first, !gate.isWanted {
                            Thread.sleep(forTimeInterval: 0.0005)
                            runs.use(id)
                            left.removeFirst()
                        }
                    }
                }
            }
        }
        for id in stride(from: 39, to: 19, by: -1) {
            gate.remove { runs.remove(id) }
            Thread.sleep(forTimeInterval: 0.0005)
        }
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(runs.result.lost, 0)
        XCTAssertGreaterThanOrEqual(runs.result.seen, 60)       // the 20 runs that stay, by every reader
    }

    /// The screen waits for one run at most, not for a whole season.
    func testARemovalComesBeforeTheRest() {
        let gate = ReadGate(), began = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            gate.read {
                began.signal()
                for _ in 0..<2000 where !gate.isWanted { Thread.sleep(forTimeInterval: 0.005) }
            }
            ended.signal()
        }
        began.wait()
        let start = Date()
        gate.remove {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(ended.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(gate.isWanted)
    }

    func testAFailedRemovalOpensTheGateAgain() {
        struct Full: Error {}
        let gate = ReadGate()
        XCTAssertThrowsError(try gate.remove { throw Full() })
        XCTAssertEqual(gate.read { 1 }, 1)
        XCTAssertEqual(gate.remove { 2 }, 2)
    }
}
