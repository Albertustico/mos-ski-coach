import MosFusion
import XCTest
@testable import MosCoachCore

/// Everything the coach can say has German words, and a sentence without them is noticed here and not on the slope.
final class GermanCoachTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Mos")
    private static let folder = root.appendingPathComponent("Resources/Voice")
    private var catalog: VoiceCatalog!, english = [String: String](), german: GermanCoach!

    override func setUpWithError() throws {
        catalog = try VoiceCatalog(folder: Self.folder)
        english = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: Self.folder.appendingPathComponent("english.json")))
        german = try GermanCoach(json: Data(contentsOf: Self.folder.appendingPathComponent("german.json")), english: catalog.clips.compactMapValues(\.text).merging(english) { $1 })
    }
    private func text(_ clip: String) throws -> String { try XCTUnwrap(english[clip] ?? catalog.clips[clip]?.text, clip) }
    private func check(_ text: String?, line: UInt = #line) {
        guard let text else { return XCTFail("no text", line: line) }
        guard let said = german.say(text) else { return XCTFail("no German words: \(text)", line: line) }
        XCTAssertFalse(said.contains("{"), said, line: line)
    }

    func testEveryRecordingHasGermanWords() throws {
        let clips = catalog.triggers.values.flatMap(\.clips).filter { catalog.clips[$0]?.isSound != true }
        XCTAssertGreaterThan(clips.count, 200)
        for clip in clips { check(try text(clip)) }
        let tips = english.filter { $0.key.hasPrefix("mx_") }
        XCTAssertEqual(tips.count, 546)
        XCTAssertEqual(Set(tips.values.compactMap(german.say)).count, Set(tips.values).count, "every tip has words of its own")
        XCTAssertEqual(german.say("On a slick patch, apply pressure gradually."), "Auf einer glatten Stelle: Gib den Druck nach und nach.")
    }

    func testTheHintsOfTheDescentFitIntoFourSeconds() throws {
        for trigger in catalog.triggers.values where trigger.phases.contains(.ride) {
            for clip in trigger.clips where catalog.clips[clip]?.isSound != true {
                let line = try XCTUnwrap(german.say(try text(clip)))
                XCTAssertNotNil(RideSpeech.line(line, clip: nil, voice: "de", pace: SpeechPace()), "\(clip): \(line)")
            }
        }
        let targets = Metric.focusable.map { "\($0.rawValue) target, " + ($0.lowerIsBetter ? "14.5 degrees or less." : "97 percent.") }
        for text in ["Target raised!", "12 in a row.", "Start", "3"] + targets + SkillAxis.allCases.map({ "\($0.rawValue) target, 97." }) {
            let line = try XCTUnwrap(german.say(text))
            XCTAssertNotNil(RideSpeech.line(line, clip: nil, voice: "de", pace: SpeechPace()), line)
        }
    }

    func testTheReviewOfARunHasGermanWords() {
        for variant in 0..<2 {
            var r = LiftReview(iq: 121, previous: nil, left: nil, right: nil, scores: [90, 91, 92, 93])
            r.sides = [28.6, 48]; r.variant = variant
            for part in r.parts { check(part) }
            r.context = ScoreContext(version: AltoScore.currentVersion, discipline: .carving, conditions: "", contract: nil)
            for before in [120, 122] { r.recordBefore = before; r.recordLines().forEach { check($0) } }
        }
        XCTAssertEqual(german.say("Your left turns had 29 degrees of edge, your right turns 48."), "Deine Linksschwünge hatten 29 Grad Kantwinkel, deine Rechtsschwünge 48.")
        for scores in [[60.0, 90, 90, 90], [90, 60, 90, 90], [90, 90, 60, 90], [90, 90, 90, 60], [90, 91, 92, 93]] {
            for (iq, previous) in [(100, nil), (100, 100), (101, 100), (99, 100), (120, 100), (90, 100)] as [(Int, Int?)] {
                for variant in 0..<4 {
                    var r = LiftReview(iq: iq, previous: previous, left: 41.4, right: 43.6, scores: scores)
                    r.variant = variant
                    for old in [nil, [88.0, 70, 80, 75], [60, 60, 60, 60], [95, 95, 95, 95]] as [[Double]?] {
                        r.previousScores = old
                        for contract in [nil, ScoreContract.standard.id] as [String?] {
                            r.context = ScoreContext(version: AltoScore.currentVersion, discipline: .short, conditions: "a", contract: contract)
                            for part in r.parts + r.partsWithoutScore { check(part) }
                            check(r.parts.joined(separator: " "))
                        }
                    }
                    for (late, gap, even) in [(true, false, false), (false, true, false), (false, false, true)] {
                        r.lateSwitch = late; r.edgeGap = gap; r.evenTiming = even
                        for part in r.parts { check(part) }
                    }
                    for evidence in ["Your turns differed in length by 14 percent.", "Possible backseat finish on 3 of 12 turns.", "Early edging was 41 percent.",
                                     "One ski changed its edge 180 milliseconds after the other.", "Median boot angle difference was 9 degrees."] {
                        r.evidence = evidence
                        for part in r.parts { check(part) }
                    }
                    for before in [iq - 7, iq - 1, iq, iq + 1, iq + 7] {
                        r.recordBefore = before
                        for style in Discipline.allCases.map(Optional.some) + [nil] {
                            r.context = ScoreContext(version: "v", discipline: style, conditions: "a")
                            for line in r.recordLines() { check(line) }
                        }
                    }
                }
            }
        }
        for drill in Exercise.allCases { check(LiftReview.offer(drill)); check(drill.rawValue + " selected.") }
        for kind in TurnStyle.allCases { check("Mostly " + kind.rawValue) }
        var r = LiftReview(iq: 118, previous: 110, left: 41, right: 43, scores: [90, 60, 90, 90])
        for ask in ["left", "right", "why", "next", "last run", "temperature"] {
            for hiding in [false, true] {
                check(LiftReview.answer(ask, review: r, temperatures: [-4, 3], hidingScore: hiding))
                check(LiftReview.answer(ask, review: nil, temperatures: [], hidingScore: hiding))
            }
        }
        r.peakKPH = 45; r.terrain = "long"; r.focusReading = "Edge Similarity 62.0%"
        let summary = StopSummary(scoreOnly: true, score: true, focus: true, terrain: true, achievements: true, angles: true, speed: true)
        let cues = summary.cues(r, debrief: [], phase: .lift)
        XCTAssertEqual(cues.count, 5)
        for cue in cues { check(cue.spoken) }
        XCTAssertEqual(german.say("Edge Similarity 62.0%"), "Ähnlichkeit der Kantwinkel: 62 Prozent.")
    }

    func testNamesOfTheAppHaveGermanWords() {
        for metric in Metric.allCases {
            check("\(metric.rawValue) 4.5\(metric.unit)")
            check("\(metric.rawValue) target, " + (metric.lowerIsBetter ? "4.5 degrees or less." : "75 percent."))
        }
        for axis in SkillAxis.allCases {
            check("\(axis.rawValue) target, 75.")
            for advice in axis.advices { check(advice) }
        }
        for mode in SkiMode.allCases { check(mode.rawValue + " selected.") }
        for style in Discipline.allCases {
            check(Milestone(discipline: style, goal: 120, iq: 124, version: "v", run: UUID()).spoken)
            for card in style.path + style.extras {
                for turns in [1, 2] {
                    var run = PracticeRun()
                    for _ in 0..<turns { run.record(.card(card), hit: true) }
                    check(run.text)
                }
            }
        }
        for style in TurnStyle.allCases {
            check("Best \(ScoreName.title) in \(style.title.lowercased()), 120.")
            check("Your best for \(style.title.lowercased()) today is 120, compared with 110 yesterday.")
        }
        for track in BeatTrack.allCases { check(track.title + " is playing.") }
        for text in ["Music off.", "Training stopped.", "No training is running."] { check(text) }
    }

    func testTheMessagesOfATurn() {
        for text in ["41 degrees", "3 degrees, 120 milliseconds", "140 milliseconds", "1.24 seconds", "83 percent", "-35 degrees per second", "118"] { check(text) }
        XCTAssertEqual(german.say("1.24 seconds"), "1,24 Sekunden")
    }

    func testARunWithoutAScore() {
        var s = RunSummary()
        func recap() -> String { "Run saved. " + (RunRecap(run: 1, summary: s, review: nil, mode: .flow, scoreOnly: false, hidingScore: false)?.text ?? "") }
        check(recap())
        s.turnCount = 12; check(recap())
        s.hasGap = true; check(recap())
        s.damaged = true; check(recap())
        for (score, run) in [(nil, 0), (nil, 1), (LastRunScore(run: 1, summary: s), 1)] as [(LastRunScore?, Int)] { check(LastRunScore.sentence(score, run: run)) }
        check("\(ScoreName.title) 118 for your last run.")
        check("No \(ScoreName.title). It needs \(AltoScore.turnsNeeded) measured turns in a row in one style.")
        check("No reliable boot measurement. Edge angles and technique are unknown for this run.")
        check("Recorded with the iPhone only. Technique needs both boot sensors.")
        check(ScoreCurtain.answer)
        check(TopSpeed.sentence(12, phase: .lift))
    }

    /// The sentences in AppModel. Those without a value are read from its source, so a new one cannot be forgotten.
    func testTheSentencesOfTheApp() throws {
        let source = try String(contentsOf: Self.root.appendingPathComponent("App/AppModel.swift"), encoding: .utf8)
        let spoken = try NSRegularExpression(pattern: #"(?:announce\(|status\(|voice\.latest\(|otherwise: |reply = |missing = |result = |\? |: )"([A-Z][^"\\]+[.!])""#)
        var found = Set<String>()
        for (start, end) in [("func respond(to", "\n    }\n"), ("private func answer(_ intent", "\n    }\n")] {
            let from = try XCTUnwrap(source.range(of: start)), to = try XCTUnwrap(source.range(of: end, range: from.upperBound..<source.endIndex))
            let part = String(source[from.lowerBound..<to.lowerBound])
            for m in spoken.matches(in: part, range: NSRange(part.startIndex..., in: part)) { found.insert(String(part[Range(m.range(at: 1), in: part)!])) }
        }
        let direct = try NSRegularExpression(pattern: #"(?:announce\(|status\(|voice\.latest\(|otherwise: )"([A-Z][^"\\]+)""#)
        for m in direct.matches(in: source, range: NSRange(source.startIndex..., in: source)) { found.insert(String(source[Range(m.range(at: 1), in: source)!])) }
        XCTAssertGreaterThan(found.count, 12)
        for text in found { check(text) }
        for text in ["Edge similarity over your last five turns was 83 percent.", "2400 vertical meters to your ten thousand meter goal.",
                     "7600 vertical meters in completed runs today.", "212 turns in completed runs today.", "At least 212 turns in completed runs today.",
                     "9 completed runs today.", "Longest Active Coach streak, 14.", "Last run, 95 seconds.", "Peak edge angle, 47 degrees.", "38 turns per minute.",
                     "The left sensor has about 18 percent battery left.", "The right sensor has about 9 percent battery left.",
                     "The left sensor reports a low battery.", "The right sensor reports a low battery.", "Best \(ScoreName.title), 118."] { check(text) }
    }

    func testNothingIsHalfTranslated() {
        XCTAssertNil(german.say("Run saved. Something nobody has translated."))
        XCTAssertNil(german.say("Hammock target, 75."), "a name nobody knows")
        XCTAssertNil(german.say(""))
        XCTAssertNil(GermanCoach.empty.say("Music off."))
    }

    func testTheNameInGerman() throws {
        func greet(_ clip: String, _ name: String) throws -> String {
            SpokenText.greet(try XCTUnwrap(german.say(try text(clip))), name: name, language: .german)
        }
        XCTAssertTrue(try greet("mod_c_242", "Moritz Beispiel").hasPrefix("Guten Morgen, Moritz! Wir"))
        XCTAssertTrue(try greet("mod_c_252", "Moritz").hasPrefix("Moritz, Zur Tagesmitte"))
        XCTAssertTrue(try greet("mod_a_721", "Moritz").hasPrefix("Moritz, Das war unser Skitag"))
        XCTAssertTrue(try greet("mod_c_242", "Ich").hasPrefix("Guten Morgen! Wir"), "no name was given")
        for clip in ["sys_001", "mod_c_242"] { XCTAssertFalse(try XCTUnwrap(german.say(try text(clip))).contains("mate")) }
    }

    func testItListensInTheLanguageItSpeaks() {
        XCTAssertEqual(SpokenLanguage.german.recognizers.first, "de-DE")
        XCTAssertEqual(SpokenLanguage.english.recognizers.first, "en-US")
        for word in ["Ja", "Ja, bitte", "Ja gerne", "Klar"] { XCTAssertTrue(Agreement.given(word)) }
        XCTAssertFalse(Agreement.given("Ja, aber nicht jetzt"))
    }
}
