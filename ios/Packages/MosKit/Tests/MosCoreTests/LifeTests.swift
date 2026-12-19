import XCTest
@testable import MosCore

final class FinanceTests: XCTestCase {
    func testMoneyText() {
        XCTAssertEqual(Money.text(123_456), "1.234,56 €")
        XCTAssertEqual(Money.text(-5), "−0,05 €")
        XCTAssertEqual(Money.text(100_000_000), "1.000.000,00 €")
    }
    func testIncome() {
        let b = BookingParser.parse("Ich habe 20 Euro Taschengeld bekommen", now: now, calendar: cal)
        XCTAssertEqual(b?.cents, 2000)
        XCTAssertEqual(b?.category, "Taschengeld")
    }
    func testUnclearBookingIsMarked() {
        XCTAssertEqual(BookingParser.parse("12 Euro irgendwas", now: now, calendar: cal)?.uncertain, ["Art", "Kategorie"])
    }
    func testCsvQuotes() {
        XCTAssertEqual(CSV.parse("a;b\r\n\"x;1\";\"er sagte \"\"ja\"\"\"\n"), [["a", "b"], ["x;1", "er sagte \"ja\""]])
        XCTAssertEqual(CSV.parse("a,b,c\n1,\"2\n3\",4"), [["a", "b", "c"], ["1", "2\n3", "4"]])
        XCTAssertEqual(CSV.line(["a;b", "=1+1"]), "\"a;b\";'=1+1")
    }
    func testImportWithDuplicatesAndProblems() {
        let t = CSV.parse("Buchungstag;Verwendungszweck;Betrag\n12.01.2026;Kino;-9,50\n12.01.2026;Kino;-9,50\n13.01.26;Bäcker;-2,10\nkaputt;x;1\n14.01.2026;y;abc\n")
        let m = BankImport.suggest(header: t[0])
        XCTAssertEqual(m, BankImport.Mapping(date: 0, amount: 2, text: 1))
        let k = BankImport.key(day(2026, 1, 12), -950, "Kino", cal)
        let r = BankImport.run(t, mapping: m, known: [k: 1], calendar: cal)
        XCTAssertEqual(r.rows.map(\.cents), [-950, -950, -210])
        XCTAssertEqual(r.rows.map(\.duplicate), [true, false, false])
        XCTAssertEqual(r.rows.map(\.category), ["Freizeit", "Freizeit", "Essen"])
        XCTAssertEqual(r.problems.map(\.line), [5, 6])
    }
    func testSavings() {
        let p = Savings.plan(target: 10_000, saved: 4000, due: now.addingTimeInterval(21 * 86400), now: now)
        XCTAssertEqual(p.remaining, 6000)
        XCTAssertEqual(p.perWeek, 2000)
        XCTAssertEqual(p.progress, 0.4, accuracy: 1e-9)
        XCTAssertTrue(Savings.plan(target: 100, saved: 0, due: now.addingTimeInterval(-1), now: now).overdue)
        XCTAssertEqual(Savings.plan(target: 100, saved: 200, due: nil, now: now).progress, 1)
        XCTAssertEqual(Savings.plan(target: 0, saved: 0, due: nil, now: now).progress, 0)
    }
    func testMonth() {
        let r = MonthReport([(5000, "Taschengeld"), (-1000, "Essen"), (-1500, "Freizeit"), (-500, "Essen")])
        XCTAssertEqual(r.income, 5000)
        XCTAssertEqual(r.expenses, 3000)
        XCTAssertEqual(r.categories.first?.name, "Essen")
        XCTAssertEqual(r.savingsRate ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertNil(MonthReport([]).savingsRate)
    }
    func testPaperPortfolio() throws {
        var p = PaperPortfolio(cash: 1000)
        try p.buy("btc", units: 2, price: 300)
        XCTAssertEqual(p.cash, 400, accuracy: 1e-9)
        XCTAssertThrowsError(try p.buy("btc", units: 2, price: 300))
        XCTAssertThrowsError(try p.sell("eth", units: 1, price: 1))
        XCTAssertThrowsError(try p.buy("x", units: -1, price: 1))
        XCTAssertEqual(p.value(["btc": 400]), 1200, accuracy: 1e-9)
        try p.sell("btc", units: 2, price: 350)
        XCTAssertTrue(p.units.isEmpty)
        XCTAssertEqual(p.cash, 1100, accuracy: 1e-9)
    }
}

final class SchoolTests: XCTestCase {
    let table = Timetable([
        Lesson(subject: "Mathe", weekday: 2, start: 480, end: 525), Lesson(subject: "Mathe", weekday: 5, start: 600, end: 645, room: "204"),
        Lesson(subject: "Englisch", weekday: 4, start: 480, end: 525), Lesson(subject: "Kunst", weekday: 6, start: 480, end: 570, week: .a),
    ])

    func testNextLesson() {
        XCTAssertEqual(table.nextLesson(of: "Mathe", after: now, calendar: cal)?.day, day(2026, 1, 15))
        XCTAssertEqual(table.nextLesson(of: "englisch", after: now, calendar: cal)?.day, day(2026, 1, 21))
        XCTAssertNil(table.nextLesson(of: "Physik", after: now, calendar: cal))
    }
    func testWeekKinds() {
        // ISO week 3 of 2026 is odd, week 4 even
        XCTAssertEqual(table.kind(of: day(2026, 1, 16, 12)), .b)
        XCTAssertTrue(table.lessons(on: day(2026, 1, 16, 12), calendar: cal).isEmpty)
        XCTAssertEqual(table.lessons(on: day(2026, 1, 23, 12), calendar: cal).count, 1)
    }
    func testCurrent() {
        XCTAssertEqual(table.current(at: day(2026, 1, 15, 10, 15), calendar: cal)?.subject, "Mathe")
        XCTAssertNil(table.current(at: day(2026, 1, 15, 10, 45), calendar: cal))
    }

    func parse(_ l: [String], _ c: Double = 0.9) -> [HomeworkDraft] {
        HomeworkParser.parse(l.map { ($0, c) }, timetable: table, now: now, calendar: cal)
    }
    func testHomeworkPage() {
        let h = parse(["Mittwoch 14.1.", "Mathe: S. 48 Nr. 3 bis Freitag", "Englisch Vokabeln Unit 4 lernen", "zur nächsten Stunde", "Bio: Arbeitsblatt fertig machen"])
        XCTAssertEqual(h.map(\.subject), ["Mathe", "Englisch", "Biologie"])
        XCTAssertEqual(h[0].task, "S. 48 Nr. 3")
        XCTAssertEqual(h[0].due, day(2026, 1, 16))
        XCTAssertTrue(h[0].doubts.isEmpty)
        XCTAssertEqual(h[1].due, day(2026, 1, 21))
        XCTAssertNil(h[2].due, "no date is invented")
        XCTAssertEqual(h[2].doubts, [.due])
    }
    func testUnclearLines() {
        let h = parse(["Seite 12 lesen bis morgen"], 0.3)
        XCTAssertEqual(h.count, 1)
        XCTAssertEqual(h[0].doubts, [.subject, .task])
        XCTAssertEqual(h[0].due, day(2026, 1, 15))
        XCTAssertTrue(parse(["", "---", "Donnerstag"]).isEmpty)
    }
    func testDuplicates() {
        XCTAssertEqual(parse(["Mathe: S. 48 Nr. 3", "Mathe S. 48, Nr. 3"]).count, 1)
        XCTAssertEqual(parse(["Mathe: S. 48 Nr. 3", "Mathe: S. 48 Nr. 4"]).count, 2)
    }

    func testGrades() {
        let g = [GradeEntry(value: 2, kind: "S"), GradeEntry(value: 4, kind: "S"), GradeEntry(value: 1, kind: "M")]
        XCTAssertEqual(Grades.average(g, weights: ["S": 2, "M": 1]) ?? 0, 7.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(Grades.average([GradeEntry(value: 1, kind: "M")], weights: ["S": 2, "M": 1]), 1)
        XCTAssertNil(Grades.average([], weights: [:]))
    }
    func testSpacedRepetition() {
        var s = CardState()
        s = s.answered(.good); XCTAssertEqual(s.interval, 1)
        s = s.answered(.good); XCTAssertEqual(s.interval, 6)
        s = s.answered(.good); XCTAssertEqual(s.interval, 15)
        s = s.answered(.again)
        XCTAssertEqual(s.interval, 0)
        XCTAssertEqual(s.lapses, 1)
        for _ in 0..<20 { s = s.answered(.again) }
        XCTAssertEqual(s.ease, 1.3, accuracy: 1e-9)
    }
    func testAnswers() {
        XCTAssertEqual(AnswerCheck.check("das Haus", solution: "Haus"), .right)
        XCTAssertEqual(AnswerCheck.check("to leave", solution: "verlassen / leave"), .right)
        XCTAssertEqual(AnswerCheck.check("definitly", solution: "definitely"), .almost)
        XCTAssertEqual(AnswerCheck.check("Hund", solution: "Katze"), .wrong)
        XCTAssertEqual(AnswerCheck.check("", solution: "x"), .wrong)
    }
    func testSentences() {
        XCTAssertEqual(SentenceSplitter.split("Am 3. März kam z. B. Dr. Maier. Er ging! Warum?"), ["Am 3. März kam z. B. Dr. Maier.", "Er ging!", "Warum?"])
        XCTAssertEqual(SentenceSplitter.split("Das ist ein Trenn-\nstrich im Text."), ["Das ist ein Trennstrich im Text."])
        XCTAssertTrue(SentenceSplitter.split("  ").isEmpty)
    }
    func testSpeechReport() {
        let r = SpeechReport(segments: [("Ähm", 0, 0.5), ("hallo", 0.6, 0.4), ("Welt", 3, 0.5)], duration: 6)
        XCTAssertEqual(r.wordsPerMinute, 30, accuracy: 1e-9)
        XCTAssertEqual(r.fillers.first?.count, 1)
        XCTAssertEqual(r.pauses, 1)
        XCTAssertEqual(r.longestPause, 2, accuracy: 1e-9)
    }
}

final class PlannerTests: XCTestCase {
    func testFreeTime() {
        XCTAssertEqual(DayPlanner.free(in: Slot(0, 100), busy: [Slot(50, 60), Slot(10, 20), Slot(15, 30)]), [Slot(0, 10), Slot(30, 50), Slot(60, 100)])
        XCTAssertTrue(DayPlanner.free(in: Slot(0, 10), busy: [Slot(0, 20)]).isEmpty)
    }
    func testUrgentFirstAndNothingLost() {
        let items = [PlanItem(id: "a", title: "wichtig", minutes: 45, priority: 3), PlanItem(id: "b", title: "morgen fällig", minutes: 60, due: now.addingTimeInterval(20 * 3600)),
                     PlanItem(id: "c", title: "lang", minutes: 300)]
        let busy = [Slot(960, 1020)]
        let r = DayPlanner.plan(items, day: Slot(900, 1260), busy: busy, now: now)
        XCTAssertEqual(r.blocks.first?.title, "morgen fällig")
        XCTAssertTrue(r.blocks.allSatisfy { b in !busy.contains { $0.overlaps(b.slot) } && b.slot.end <= 1260 })
        for (x, y) in zip(r.blocks, r.blocks.dropFirst()) { XCTAssertLessThanOrEqual(x.slot.end, y.slot.start) }
        let planned = r.blocks.map { $0.slot.end - $0.slot.start }.reduce(0, +)
        XCTAssertEqual(planned + r.left.map(\.minutes).reduce(0, +), 405)
    }
    func testConflicts() {
        XCTAssertEqual(DayPlanner.conflicts([("a", Slot(0, 10)), ("b", Slot(5, 15)), ("c", Slot(15, 20))]).count, 1)
    }
}

final class LegalTests: XCTestCase {
    let text = """
    Allgemeine Geschäftsbedingungen

    § 3 Laufzeit
    Der Vertrag verlängert sich automatisch um zwölf Monate, wenn er nicht gekündigt wird. Die Kündigungsfrist beträgt 4 Wochen.

    § 4 Alter
    Die Nutzung ist erst ab Vollendung des 16. Lebensjahres erlaubt, Nutzer müssen mindestens 16 Jahre alt sein.

    § 7 Inhalte
    Du räumst uns ein weltweites, unentgeltliches Nutzungsrecht an allen Inhalten ein. Wir können deine Daten an Partner weitergeben.
    """
    func testFindingsPointToRealText() {
        let f = TermsGuard.analyse(text)
        let kinds = Set(f.map(\.kind))
        XCTAssertTrue(kinds.isSuperset(of: [.renewal, .notice, .age, .contentRights, .dataSharing]))
        for x in f {
            let original = (text as NSString).substring(with: NSRange(location: x.location, length: x.length))
            XCTAssertEqual(original.trimmingCharacters(in: .whitespacesAndNewlines), x.quote)
        }
        XCTAssertEqual(f.first { $0.kind == .renewal }?.section, "§ 3 Laufzeit")
        XCTAssertEqual(Set(f.map(\.id)).count, f.count)
    }
    func testHarmlessText() { XCTAssertTrue(TermsGuard.analyse("Heute scheint die Sonne. Wir gehen schwimmen.").isEmpty) }
    func testDeadlines() {
        let d = TermsGuard.deadlines("Die Kündigung muss bis spätestens 31.03.2026 eingehen. Gegründet am 01.02.1999 in Ulm.", now: now, calendar: cal)
        XCTAssertEqual(d.map(\.date), [day(2026, 3, 31)])
    }
    func testCompare() {
        let c = TermsGuard.compare(old: "Das kostet 5 Euro. Es gilt immer.", new: "Das kostet 8 Euro. Es gilt immer.")
        XCTAssertEqual(c, TermsGuard.Change(added: ["Das kostet 8 Euro."], removed: ["Das kostet 5 Euro."]))
    }
    func testLinksAndPages() {
        XCTAssertTrue(TermsGuard.isTermsLink(text: "Unsere AGB", href: "/x"))
        XCTAssertTrue(TermsGuard.isTermsLink(text: "hier", href: "/privacy-policy"))
        XCTAssertFalse(TermsGuard.isTermsLink(text: "Startseite", href: "/home"))
        let p = TermsGuard.check(pages: ["Name: ______", "Ort, Datum, Unterschrift"])
        XCTAssertEqual(p.map(\.blanks), [1, 0])
        XCTAssertEqual(p.map(\.signature), [false, true])
    }
}

final class ProjectTests: XCTestCase {
    func testQueue() {
        var q = OrderQueue()
        let a = ProjectOrder(project: "p", title: "t", text: "Mach das", created: now)
        XCTAssertTrue(q.add(a))
        XCTAssertFalse(q.add(a))
        XCTAssertFalse(q.add(ProjectOrder(project: "p", title: "t", text: "mach DAS", created: now)))
        XCTAssertTrue(q.add(ProjectOrder(project: "p", title: "u", text: "wichtig", priority: 3, created: now)))
        XCTAssertEqual(q.next?.title, "u")
        for _ in 0..<OrderQueue.maxAttempts { q.failed(a.id, error: "weg") }
        XCTAssertEqual(q.orders[0].state, .failed)
        q.retry(a.id)
        XCTAssertEqual(q.orders[0].state, .queued)
        q.sent(a.id)
        q.finish(a.id, ok: true)
        XCTAssertEqual(q.orders[0].state, .done)
    }
    func testTitle() {
        XCTAssertEqual(OrderQueue.title(from: "Ein Spiel im Schnee. Mit Yetis."), "Ein Spiel im Schnee")
        XCTAssertEqual(OrderQueue.title(from: "eins zwei drei vier fünf sechs sieben acht neun"), "eins zwei drei vier fünf sechs sieben acht …")
    }
}
