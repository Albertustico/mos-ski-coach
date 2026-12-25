import Foundation
@testable import MosCoachCore
@testable import MosFusion
import XCTest

final class PracticeRunTests: XCTestCase {
    private let card = PathSkill.card(.control, .carving)
    private let utc = TimeZone(identifier: "UTC")!
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date { Calendar.ski.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private func turn(_ start: Double) -> TurnMetrics { var m = TurnMetrics(); m.start = start; m.duration = 1.2; m.reliable = true; return m }

    func testANewChoiceCountsFromTheNextWholeTurnAndTakesNoHitAlong() {
        var run = PracticeRun()
        XCTAssertTrue(run.covers(turn(5)))
        XCTAssertNil(run.text)
        run.record(.card(card), hit: true)
        run.record(.card(card), hit: true)
        run.record(.card(card), hit: nil)
        XCTAssertEqual(run.text, "Turning without skidding: 2 of 2 counted turns on target.")
        run.choose(at: 10.5)
        XCTAssertNil(run.text)
        XCTAssertFalse(run.covers(turn(10)), "began before the choice")
        XCTAssertTrue(run.covers(turn(11.2)))
        run.record(.drill(.tracks), hit: false)
        XCTAssertEqual(run.text, "Railroad Tracks: 0 of 1 counted turn on target.")
        run.newRun()
        XCTAssertNil(run.text)
        XCTAssertFalse(run.covers(turn(10)), "the choice still holds")
    }

    func testEveryCardKeepsItsOwnWindow() throws {
        var open = SkillWindows(), training = SkillTraining(level: 3)
        for i in 0..<10 { _ = training.record(i % 2 == 0) }
        training.skip(.mediumTurn)
        open.keep(training, for: card)
        open = try PropertyListDecoder().decode(SkillWindows.self, from: PropertyListEncoder().encode(open))
        XCTAssertEqual(open.training(card, level: 3, finished: false).hits, training.hits)
        XCTAssertEqual(open.training(card, level: 3, finished: false).skippedCount, 0)
        XCTAssertTrue(open.training(card, level: 4, finished: false).hits.isEmpty)
        XCTAssertTrue(open.training(.card(.grip, .carving), level: 3, finished: false).hits.isEmpty)
    }

    func testADrillIsPartOfTheDay() {
        var days = TrainingDays()
        days.record(.drill(.steps), earned: nil, at: day(2027, 1, 5), utc)
        days.record(.drill(.steps), earned: 2, at: day(2027, 1, 5), utc)
        days.record(.card(card), earned: nil, at: day(2027, 1, 5), utc)
        XCTAssertEqual(days.entries(on: day(2027, 1, 5), utc),
                       [.init(practice: .card(card), turns: 1, earned: nil), .init(practice: .drill(.steps), turns: 2, earned: 2)])
    }

    // MARK: seasons

    private func run(_ iq: Int?, descent: Double) -> RunSummary {
        var s = RunSummary()
        s.turnCount = 10; s.descent = descent; s.maxEdge = 30
        if let iq { s.moIQ = iq }
        return s
    }

    func testEverySeasonBeginsWithoutBadges() throws {
        var b = SeasonBadges()
        XCTAssertTrue(b.earn(.symmetry, at: day(2027, 2, 1)))
        XCTAssertFalse(b.earn(.symmetry, at: day(2027, 3, 1)), "only once in a season")
        XCTAssertEqual(b.day(.symmetry, season: 2026), day(2027, 2, 1))
        XCTAssertNil(b.day(.symmetry, season: 2027))
        XCTAssertEqual(b.earlier(than: 2027), [2026])
        XCTAssertTrue(b.earn(.symmetry, at: day(2027, 12, 1)))
        XCTAssertEqual(b.count(season: 2026), 1, "it stays")
        XCTAssertEqual(try PropertyListDecoder().decode(SeasonBadges.self, from: PropertyListEncoder().encode(b)), b)
    }

    func testARunThatIsAddedLaterCountsForItsOwnSeason() {
        var b = SeasonBadges()
        XCTAssertFalse(b.earn(from: [(day(2027, 1, 1), run(nil, descent: 6000)), (day(2027, 12, 1), run(nil, descent: 6000))]), "two seasons")
        // a run from the journal, restored a year later
        XCTAssertTrue(b.earn(from: [(day(2027, 1, 1), run(nil, descent: 6000)), (day(2027, 12, 1), run(nil, descent: 6000)), (day(2027, 1, 3), run(nil, descent: 5000))]))
        XCTAssertEqual(b.day(.vertical, season: 2026), day(2027, 1, 3))
        XCTAssertNil(b.day(.vertical, season: 2027))
        XCTAssertFalse(b.earn(from: []))
        XCTAssertNotNil(b.day(.vertical, season: 2026), "a deleted run takes nothing back")
    }

    func testTheClubNeedsARunOfThisSeason() {
        var b = SeasonBadges()
        XCTAssertNotNil(run(130, descent: 100).altoIQ)
        XCTAssertTrue(b.earn(from: [(day(2026, 3, 1), run(130, descent: 100)), (day(2026, 12, 1), run(119, descent: 100))]))
        XCTAssertNotNil(b.day(.club, season: 2025))
        XCTAssertNil(b.day(.club, season: 2026))
        var cut = run(130, descent: 100)
        cut.interrupted = true
        XCTAssertFalse(b.earn(from: [(day(2026, 12, 2), cut)]))
    }

    // MARK: the iOS voice during the descent

    func testNoSentenceOfTheDescentTakesLongerThanFourSeconds() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Mos/Resources/Voice")
        let catalog = try VoiceCatalog(folder: folder)
        let english = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent("english.json")))
        let clips = Set(catalog.triggers.values.filter { $0.phases.contains(.ride) }.flatMap(\.clips)).filter { catalog.clips[$0]?.isSound != true }
        XCTAssertGreaterThan(clips.count, 15)
        for clip in clips {
            let text = try XCTUnwrap(english[clip] ?? catalog.clips[clip]?.text, clip)
            let line = try XCTUnwrap(RideSpeech.line(text, clip: clip, voice: "a", pace: SpeechPace()), "\(clip) is silent")
            XCTAssertLessThanOrEqual(SpeechPace().seconds(line, voice: "a"), 4)
        }
        for clip in RideSpeech.short.keys { XCTAssertTrue(clips.contains(clip), "\(clip) is not said during a descent") }
    }

    func testThePaceIsMeasuredForEachVoice() throws {
        let text = "Keep the skis travelling as a pair through the change."      // 54 characters
        var pace = SpeechPace()
        XCTAssertEqual(RideSpeech.line(text, clip: "rot_005", voice: "a", pace: pace), RideSpeech.short["rot_005"])
        XCTAssertFalse(pace.learn("Start", voice: "a", seconds: 1), "too short")
        XCTAssertTrue(pace.learn(text, voice: "a", seconds: 3.4))                 // 18 per second
        XCTAssertEqual(RideSpeech.line(text, clip: "rot_005", voice: "a", pace: pace), text)
        XCTAssertFalse(pace.isMeasured("b"))
        XCTAssertTrue(pace.learn(text, voice: "a", seconds: 9.4))                 // 6 per second
        XCTAssertNil(RideSpeech.line(text, clip: "rot_005", voice: "a", pace: pace), "even the short one takes 5.6 s")
        XCTAssertTrue(RideSpeech.note(["rot_005": text], voice: "a", pace: pace).contains("1 hint is left out"))
        XCTAssertTrue(RideSpeech.note(["rot_005": text], voice: "b", pace: pace).contains("not measured yet"))
        XCTAssertEqual(try JSONDecoder().decode(SpeechPace.self, from: JSONEncoder().encode(pace)), pace)
    }

    // MARK: headset, beats, "Hey Coach"

    func testAPressNeverOpensTheMicrophoneDuringADescent() {
        XCTAssertEqual(HeadsetPress(riding: true, muted: false, offered: true), .mute)
        XCTAssertEqual(HeadsetPress(riding: true, muted: true, offered: true), .unmute)
        XCTAssertEqual(HeadsetPress(riding: false, muted: false, offered: true), .accept)
        XCTAssertEqual(HeadsetPress(riding: false, muted: false, offered: false), .listen)
        XCTAssertEqual(HeadsetPress(riding: false, muted: true, offered: false), .unmute, "its answer would not be heard")
    }

    func testTheBeatsRepeatWithoutAClickAndDiffer() {
        XCTAssertEqual(BeatTrack.allCases.map { Int($0.beatsPerMinute.rounded()) }, [96, 112, 126])
        XCTAssertEqual([0, 1, 2, 3].map { BeatTrack.after($0) }, [.glide, .pulse, .summit, .glide])
        for track in BeatTrack.allCases {
            let loop = track.loop
            XCTAssertEqual(Double(loop.count) / Double(BeatTrack.rate), 8 * 60 / track.beatsPerMinute, accuracy: 0.001)
            XCTAssertLessThan(loop.map(abs).max()!, 0.3)
            XCTAssertGreaterThan(loop.map(abs).max()!, 0.05)
            XCTAssertEqual(loop[0], 0)
            XCTAssertEqual(loop.last!, 0, accuracy: 0.001)
            XCTAssertLessThan(zip(loop, loop.dropFirst()).map { abs($0 - $1) }.max()!, 0.03, "no step between two samples")
        }
    }

    func testHeyCoachOpensTheQuestionAndNothingElseDoes() {
        var ear = Listening(wake: true)
        XCTAssertEqual(ear.hear("nice weather today"), [])
        XCTAssertEqual(ear.hear("the coach said hey"), [])
        XCTAssertTrue(ear.armed)
        XCTAssertEqual(ear.hear("nice weather hey coach"), [.woke])
        XCTAssertEqual(ear.hear("nice weather hey coach how was"), [.heard("how was")])
        XCTAssertEqual(ear.hear("nice weather hey coach how was my last run", final: true), [.heard("how was my last run"), .finish])
        XCTAssertEqual(ear.question, "how was my last run")
        var quick = Listening(wake: true)
        XCTAssertEqual(quick.hear("Hey Coach, how fast was I?"), [.woke, .heard("how fast was i")])
        var nobody = Listening(wake: true)
        XCTAssertEqual(nobody.hear("no", final: true), [.cancel])
        XCTAssertEqual(nobody.hear(nil, failed: true), [.cancel])
        XCTAssertEqual(nobody.question, "")
        var button = Listening(wake: false)
        XCTAssertEqual(button.hear("Yes"), [.heard("Yes")])
        XCTAssertEqual(button.hear(nil, failed: true), [.finish])
        XCTAssertEqual(button.question, "Yes")
    }

    func testTheGreetingUsesAReadableFirstName() {
        XCTAssertEqual(SpokenText.greet("Morning, mate — let's go.", name: "Mo Berg"), "Morning, Mo — let's go.")
        XCTAssertEqual(SpokenText.greet("Welcome to the day.", name: "Mo"), "Mo, welcome to the day.")
        XCTAssertEqual(SpokenText.greet("Alto:IQ 118.", name: "Mo Berg"), "Mo, Alto:IQ 118.")
        for name in ["", "Ich", "x", "mo_123"] { XCTAssertEqual(SpokenText.greet("Welcome.", name: name), "Welcome.") }
    }
}
