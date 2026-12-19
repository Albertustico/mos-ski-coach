import XCTest
@testable import MosCore

let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
    c.locale = Locale(identifier: "de_DE")
    return c
}()
func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? .distantPast
}
/// Wednesday
let now = day(2026, 1, 14, 15, 0)

final class GermanTextTests: XCTestCase {
    func testNumbers() {
        XCTAssertEqual(GermanText.number("fünfzehn"), 15)
        XCTAssertEqual(GermanText.number("fünfundzwanzig"), 25)
        XCTAssertEqual(GermanText.number("zweihundertdrei"), 203)
        XCTAssertEqual(GermanText.number("tausend"), 1000)
        XCTAssertEqual(GermanText.number("zweitausendfünfhundert"), 2500)
        XCTAssertNil(GermanText.number("hund"))
        XCTAssertNil(GermanText.number("hundert-x"))
    }

    func testCents() {
        XCTAssertEqual(GermanText.cents("1.234,56"), 123_456)
        XCTAssertEqual(GermanText.cents("1234.56"), 123_456)
        XCTAssertEqual(GermanText.cents("1.234"), 123_400)
        XCTAssertEqual(GermanText.cents("1,234.50"), 123_450)
        XCTAssertEqual(GermanText.cents("-12,5 €"), -1250)
        XCTAssertEqual(GermanText.cents("\u{2212}3,99"), -399)
        XCTAssertEqual(GermanText.cents("12,00-"), -1200)
        XCTAssertNil(GermanText.cents("abc"))
        XCTAssertNil(GermanText.cents("1,2345"))
        XCTAssertNil(GermanText.cents(""))
    }

    func testAmounts() {
        XCTAssertEqual(GermanText.amount(in: "heute 15 Euro für Essen"), 1500)
        XCTAssertEqual(GermanText.amount(in: "15,50 € bezahlt"), 1550)
        XCTAssertEqual(GermanText.amount(in: "fünfzehn Euro fünfzig"), 1550)
        XCTAssertEqual(GermanText.amount(in: "12 Euro und 30 Cent"), 1230)
        XCTAssertEqual(GermanText.amount(in: "80 Cent"), 80)
        XCTAssertEqual(GermanText.amount(in: "5 Euro 3 Kugeln Eis"), 500)
        XCTAssertNil(GermanText.amount(in: "viel Geld"))
    }

    func testDates() {
        func d(_ s: String) -> Date? { GermanText.date(in: s, now: now, calendar: cal)?.date }
        XCTAssertEqual(d("bis morgen"), day(2026, 1, 15))
        XCTAssertEqual(d("übermorgen"), day(2026, 1, 16))
        XCTAssertEqual(d("bis Freitag"), day(2026, 1, 16))
        XCTAssertEqual(d("am Mittwoch"), day(2026, 1, 21))
        XCTAssertEqual(d("bis 20.1."), day(2026, 1, 20))
        XCTAssertEqual(d("am 3. März"), day(2026, 3, 3))
        XCTAssertEqual(d("in drei Tagen"), day(2026, 1, 17))
        XCTAssertEqual(d("in zwei Wochen"), day(2026, 1, 28))
        XCTAssertEqual(d("2026-02-01"), day(2026, 2, 1))
        XCTAssertNil(d("31.2."))
        XCTAssertNil(d("am Morgen"))
        XCTAssertNil(d("S. 48 Nr. 3"))
    }

    func testDoubtfulDatesAreMarked() {
        XCTAssertEqual(GermanText.date(in: "nächsten Freitag", now: now, calendar: cal)?.certain, false)
        XCTAssertEqual(GermanText.date(in: "bis 10.1.", now: now, calendar: cal)?.certain, false)
        XCTAssertEqual(GermanText.date(in: "bis Freitag", now: now, calendar: cal)?.certain, true)
    }

    func testTimes() {
        XCTAssertEqual(GermanText.time(in: "um 15:30"), 930)
        XCTAssertEqual(GermanText.time(in: "15.30 Uhr"), 930)
        XCTAssertEqual(GermanText.time(in: "um acht Uhr"), 480)
        XCTAssertEqual(GermanText.time(in: "halb acht"), 450)
        XCTAssertEqual(GermanText.time(in: "viertel vor neun"), 525)
        XCTAssertNil(GermanText.time(in: "25:00"))
    }
}

final class IntentTests: XCTestCase {
    let modules = ["Alpine": "alpine", "Finanzen": "finance", "Schule": "academy", "Karte": "flights"]
    func p(_ s: String) -> JarvisIntent { IntentParser.parse(s, modules: modules, themes: ["Stealth": "stealth"], now: now, calendar: cal) }

    func testCommands() {
        XCTAssertEqual(p("JARVIS, starte Ski-Aufzeichnung."), .startSki)
        XCTAssertEqual(p("Stoppe die Skiaufzeichnung"), .stopSki)
        XCTAssertEqual(p("Wie schnell bin ich?"), .currentSpeed)
        XCTAssertEqual(p("Starte Ghost-Runner"), .startRun(ghost: true))
        XCTAssertEqual(p("Was habe ich heute auf?"), .homework)
        XCTAssertEqual(p("Öffne Finanzen"), .open("finance"))
        XCTAssertEqual(p("Stopp"), .stopSpeaking)
        XCTAssertEqual(p("Lies dieses Dokument vor"), .readDocument)
        XCTAssertEqual(p("Wann ist die nächste Klassenarbeit?"), .nextExam)
        XCTAssertEqual(p("Wie ist der Status von meinem Projekt?"), .projectStatus)
        XCTAssertEqual(p("Aktiviere Design Stealth"), .theme("stealth"))
        XCTAssertEqual(p("Aktiviere den Modus Schule"), .context(.school))
    }

    func testIdeaKeepsTheText() {
        XCTAssertEqual(p("Speichere eine Projektidee: Ein Spiel mit Öffne Finanzen"), .saveIdea("Ein Spiel mit Öffne Finanzen"))
    }

    func testBooking() {
        guard case .addBooking(let b) = p("Ich habe heute 15 Euro für Essen ausgegeben") else { return XCTFail() }
        XCTAssertEqual(b.cents, -1500)
        XCTAssertEqual(b.category, "Essen")
        XCTAssertTrue(b.uncertain.isEmpty)
    }

    func testStopName() { XCTAssertEqual(p("Weck mich an der Haltestelle Marktplatz"), .armStop("Marktplatz")) }
    func testTaskWithDate() {
        guard case .addTask(let t, let d) = p("Erinnere mich an Turnbeutel packen morgen") else { return XCTFail() }
        XCTAssertTrue(t.contains("Turnbeutel"))
        XCTAssertEqual(d, day(2026, 1, 15))
    }
    func testUnknownIsNotGuessed() { XCTAssertEqual(p("Blaue Elefanten tanzen"), .unknown("Blaue Elefanten tanzen")) }
}

final class AnnouncementTests: XCTestCase {
    func testPriorityAndInterrupt() {
        var q = AnnouncementQueue()
        XCTAssertEqual(q.add(Announcement("a", created: 0), now: 0), .queued)
        XCTAssertEqual(q.next(now: 0)?.text, "a")
        XCTAssertEqual(q.add(Announcement("b", priority: .low, created: 1), now: 1), .queued)
        XCTAssertEqual(q.add(Announcement("c", priority: .alarm, created: 1), now: 1), .interrupt)
        XCTAssertEqual(q.next(now: 1)?.text, "c")
        XCTAssertEqual(q.next(now: 1)?.text, "b")
        XCTAssertNil(q.next(now: 1))
    }
    func testCooldownReplaceExpire() {
        var q = AnnouncementQueue()
        _ = q.add(Announcement("40", key: "v", cooldown: 30, expires: 5, created: 0), now: 0)
        XCTAssertEqual(q.add(Announcement("50", key: "v", cooldown: 30, expires: 5, created: 1), now: 1), .rejected(.duplicate))
        XCTAssertEqual(q.next(now: 2)?.text, "50")
        q.finished()
        XCTAssertEqual(q.add(Announcement("60", key: "v", cooldown: 30, created: 10), now: 10), .rejected(.cooldown))
        XCTAssertEqual(q.add(Announcement("70", key: "v", cooldown: 30, expires: 5, created: 40), now: 40), .queued)
        XCTAssertNil(q.next(now: 50), "too old")
    }
    func testMuteAndQuiet() {
        var q = AnnouncementQueue()
        q.muted = true
        XCTAssertEqual(q.add(Announcement("a", priority: .important, created: 0), now: 0), .rejected(.muted))
        XCTAssertEqual(q.add(Announcement("a", priority: .alarm, created: 0), now: 0), .queued)
        q.muted = false
        q.minimum = .alarm
        XCTAssertEqual(q.add(Announcement("b", created: 0), now: 0), .rejected(.quiet))
        XCTAssertEqual(q.add(Announcement("  ", priority: .alarm, created: 0), now: 0), .rejected(.empty))
    }
}

final class AutomationTests: XCTestCase {
    func testTimeRuleOncePerDay() {
        var e = AutomationEngine()
        let r = [AutomationRuleSpec(name: "Morgen", trigger: .time(minutes: 420, weekdays: []), action: .briefing)]
        XCTAssertEqual(e.handle(.tick, rules: r, now: day(2026, 1, 14, 6, 59), calendar: cal), [])
        XCTAssertEqual(e.handle(.tick, rules: r, now: day(2026, 1, 14, 7, 1), calendar: cal), [.briefing])
        XCTAssertEqual(e.handle(.tick, rules: r, now: day(2026, 1, 14, 7, 5), calendar: cal), [])
        XCTAssertEqual(e.handle(.tick, rules: r, now: day(2026, 1, 15, 7, 0), calendar: cal), [.briefing])
        XCTAssertEqual(e.log.count, 2)
    }
    func testDisabledAndDuplicates() {
        var e = AutomationEngine()
        var r = AutomationRuleSpec(name: "a", trigger: .sessionStarted("ski"), action: .switchContext(.ski))
        let twin = AutomationRuleSpec(name: "b", trigger: .sessionStarted("ski"), action: .switchContext(.ski))
        XCTAssertEqual(e.handle(.sessionStarted("ski"), rules: [r, twin], now: now, calendar: cal).count, 1)
        r.enabled = false
        XCTAssertEqual(e.handle(.sessionStarted("ski"), rules: [r], now: now.addingTimeInterval(999), calendar: cal), [])
        XCTAssertEqual(e.handle(.sessionStarted("run"), rules: [twin], now: now.addingTimeInterval(999), calendar: cal), [])
    }
}
