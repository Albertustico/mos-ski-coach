import Foundation
import MosCoachCore
import MosFusion
import XCTest

final class SkiClockTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!, vancouver = TimeZone(identifier: "America/Vancouver")!
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    private func ski(_ zone: TimeZone) -> Calendar { var c = Calendar.ski; c.timeZone = zone; return c }
    private func day(_ s: String, in zone: TimeZone, now: TimeZone) -> String { SkiDayBook.key(SkiClock.shown(utc(s), recordedIn: zone, now: now), now) }

    func testADayStaysWholeAfterAJourney() {
        // 13:30 and 15:30 in Vancouver are 22:30 and 00:30 in Berlin
        for now in [vancouver, berlin, TimeZone(identifier: "Asia/Tokyo")!] {
            XCTAssertEqual(day("2026-12-15T21:30:00Z", in: vancouver, now: now), "2026-12-15")
            XCTAssertEqual(day("2026-12-15T23:30:00Z", in: vancouver, now: now), "2026-12-15")
        }
        XCTAssertNotEqual(SkiDayBook.key(utc("2026-12-15T21:30:00Z"), berlin), SkiDayBook.key(utc("2026-12-15T23:30:00Z"), berlin))
    }

    func testMonthAndSeasonStay() {
        for now in [vancouver, berlin] {
            let june = SkiClock.shown(utc("2026-06-30T22:30:00Z"), recordedIn: vancouver, now: now)
            XCTAssertEqual(SeasonCalendar.year(of: june, calendar: ski(now)), 2025)
            let november = SkiClock.shown(utc("2026-11-30T23:30:00Z"), recordedIn: vancouver, now: now)
            XCTAssertEqual(ski(now).component(.month, from: ProgressSpan.month.start(of: november, calendar: ski(now))), 11)
        }
    }

    func testDaysWithAnotherLength() {
        // 23 and 25 hours in Berlin; the second 02:30 is shown like the first, the moments stay different
        for (a, b, name) in [("2026-03-28T23:30:00Z", "2026-03-29T21:30:00Z", "2026-03-29"), ("2026-10-25T00:30:00Z", "2026-10-25T01:30:00Z", "2026-10-25")] {
            for now in [berlin, vancouver] {
                XCTAssertEqual(day(a, in: berlin, now: now), name)
                XCTAssertEqual(day(b, in: berlin, now: now), name)
            }
        }
        // 02:30 does not exist in Berlin on this day
        XCTAssertEqual(day("2026-03-29T09:30:00Z", in: vancouver, now: berlin), "2026-03-29")
        // nor does midnight in Cairo
        let cairo = TimeZone(identifier: "Africa/Cairo")!
        XCTAssertEqual(day("2026-04-23T22:30:00Z", in: berlin, now: cairo), "2026-04-24")
    }

    func testOldRunsKeepOneZone() {
        let name = "SkiClockTests", d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        d.removePersistentDomain(forName: name)
        XCTAssertEqual(SkiClock.zoneOfOldRuns(d, now: berlin), berlin)
        XCTAssertEqual(SkiClock.zoneOfOldRuns(d, now: vancouver), berlin)
    }

    func testTheZoneIsStoredNextToTheSummary() throws {
        let id = UUID(), data = StoredRun.data(RunSummary(), id: id, zone: "America/Vancouver")
        XCTAssertEqual(StoredRun.timeZone(data), "America/Vancouver")
        XCTAssertEqual(StoredRun.runID(data), id)
        XCTAssertNotNil(StoredRun.summary(data))
        XCTAssertEqual(StoredRun.timeZone(try XCTUnwrap(StoredRun.summary(data, confirmed: true))), "America/Vancouver")
        XCTAssertNil(StoredRun.timeZone(StoredRun.data(RunSummary(), id: id)))
    }

    func testMonthsAreGregorian() {
        XCTAssertEqual(Calendar.ski.identifier, .gregorian)
        XCTAssertEqual(Calendar.ski.timeZone, .current)
    }
}
