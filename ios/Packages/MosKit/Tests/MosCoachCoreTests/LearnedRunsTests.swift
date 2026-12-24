import Foundation
import XCTest
@testable import MosCoachCore

final class LearnedRunsTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_700_086_400)

    private func run(_ minute: Double, id: UUID? = UUID()) -> RunMark {
        RunMark(id: id, start: day.addingTimeInterval(minute * 60), end: day.addingTimeInterval(minute * 60 + 40))
    }

    func testARunIsAdmittedOnce() throws {
        var learned = LearnedRuns(since: day)
        let a = run(1)
        XCTAssertTrue(learned.admit(a))
        XCTAssertFalse(learned.admit(a))
        // after writing and reading the profile again
        var read = try PropertyListDecoder().decode(LearnedRuns.self, from: PropertyListEncoder().encode(learned))
        XCTAssertEqual(read.since, day)
        XCTAssertFalse(read.admit(a))
    }

    func testRunsFromBeforeAreNeverLearned() {
        var learned = LearnedRuns(since: day.addingTimeInterval(3600))
        XCTAssertFalse(learned.admit(run(1)))
        XCTAssertEqual(learned.pending([run(1), run(2)]), [])
    }

    func testPendingIsWhatWasStoredButNotLearned() {
        var learned = LearnedRuns(since: day)
        let a = run(1), b = run(2), c = run(3)
        XCTAssertTrue(learned.admit(b))
        XCTAssertEqual(learned.pending([c, b, a, c]), [a, c])
        // asking does not learn
        XCTAssertFalse(learned.contains(a))
    }

    func testTheSameRunFromTheDatabaseWithoutID() {
        var learned = LearnedRuns(since: day)
        let a = run(1)
        XCTAssertTrue(learned.admit(a))
        XCTAssertFalse(learned.admit(RunMark(id: nil, start: a.start, end: a.end)))
        // two IDs decide alone
        XCTAssertTrue(learned.admit(RunMark(id: UUID(), start: a.start, end: a.end)))
    }
}
