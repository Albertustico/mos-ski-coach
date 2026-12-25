import Foundation
import XCTest
@testable import MosCoachCore
import MosFusion

/// The real catalog of the repository against the real recordings.
final class VoiceCatalogTests: XCTestCase {
    private let folder = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { u, _ in u.deletingLastPathComponent() }
        .appendingPathComponent("ios/Mos/Resources/Voice")

    func testEveryClipHasATriggerOrAReason() throws {
        let c = try VoiceCatalog(folder: folder)
        XCTAssertEqual(c.clips.count, 873)
        XCTAssertEqual(Dictionary(grouping: c.clips.values, by: \.pack).mapValues(\.count),
                       ["studio": 150, "p0": 100, "p1": 200, "p2": 300, "sfx": 120, "reward": 3])
        XCTAssertEqual(Set(c.triggers.keys), Set(VoiceEvent.allCases.map(\.rawValue)))
        let used = c.triggers.values.flatMap(\.clips)
        XCTAssertEqual(used.count, Set(used).count, "a clip belongs to one trigger")
        XCTAssertTrue(Set(used).isSubset(of: Set(c.clips.keys)))
        for clip in c.clips.values {
            XCTAssertEqual(clip.unused == nil, used.contains(clip.id), clip.id)
            XCTAssertLessThanOrEqual(clip.gain, 0, clip.id)
            if clip.pack != "studio" {
                XCTAssertEqual(clip.sha256?.count, 64, clip.id)
                XCTAssertGreaterThan(clip.size ?? 0, 1000, clip.id)
            }
        }
        for t in c.triggers.values {
            XCTAssertFalse(t.clips.isEmpty, t.id)
            XCTAssertFalse(t.phases.contains(.uncertain), t.id)
        }
    }

    /// "Today's Tips" keeps corrections and ideas for the next run, and nothing else the voice says.
    func testOnlyAdviceIsATip() {
        let advice = VoiceEvent.allCases.filter(\.isAdvice)
        XCTAssertEqual(Set(advice), [.rideEdge, .rideTransition, .ridePair, .rideStance, .rideRhythm, .rideLeftStart, .debriefRhythm, .nextSwitch, .nextBalance,
                                     .nextEdging, .nextRotary, .nextRhythm, .nextKeep, .nextDrill, .nextWithoutBeat])
    }

    func testStudioClipsAreTheRecordingsOfTheApp() throws {
        let c = try VoiceCatalog(folder: folder)
        let texts = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent("english.json")))
        let recorded = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mp3") }
        XCTAssertEqual(Set(recorded.map { String($0.dropLast(4)) }), Set(c.clips.values.filter { $0.pack == "studio" }.map(\.id)))
        for clip in c.clips.values where clip.pack == "studio" { XCTAssertNotNil(texts[clip.id], clip.id) }
        for clip in c.clips.values where clip.pack != "studio" { XCTAssertNil(texts[clip.id], clip.id) }
    }

    func testOnlyShortStudioClipsWhileSkiing() throws {
        let c = try VoiceCatalog(folder: folder)
        for t in c.triggers.values where t.phases.contains(.ride) {
            XCTAssertEqual(t.phases, [.ride], t.id)
            for id in t.clips {
                let clip = try XCTUnwrap(c.clips[id])
                XCTAssertEqual(clip.pack, "studio", id)
                XCTAssertLessThan(clip.seconds, 4.5, id)
            }
        }
    }

    func testListeningHoldsAreNeverUsed() throws {
        let c = try VoiceCatalog(folder: folder)
        let hold = ["mod_b_661", "mod_b_1361", "mod_c_721", "mod_c_021", "mod_d_211", "mod_d_582",
                    "mod_c_022", "mod_d_042", "mod_a_432", "mod_a_452", "mod_b_222"]
        for id in hold { XCTAssertEqual(c.clips[id]?.unused, "listening_hold", id) }
        XCTAssertEqual(c.clips.values.filter { $0.unused == "listening_hold" }.count, hold.count)
    }

    func testNoClipNamesTheScoreDifferently() throws {
        let c = try VoiceCatalog(folder: folder)
        let texts = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent("english.json")))
        for id in c.triggers.values.flatMap(\.clips) {
            let text = (c.clips[id]?.text ?? texts[id] ?? "").lowercased()
            XCTAssertFalse(text.contains("ski iq") || text.contains("ski:iq") || text.contains("mal arc"), id)
        }
    }

    func testLibraryReportsMissingAndDamagedPacks() throws {
        let c = try VoiceCatalog(folder: folder)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let good = try XCTUnwrap(c.clips["mod_a_101"]), wrong = try XCTUnwrap(c.clips["mod_a_581"])
        try Data(count: good.size!).write(to: temp.appendingPathComponent("mod_a_101.mp3"))
        try Data(count: wrong.size!).write(to: temp.appendingPathComponent("mod_a_581.mp3"))
        try Data(count: 5).write(to: temp.appendingPathComponent("mod_a_571.mp3"))
        let library = VoiceLibrary(catalog: c, folders: [folder, temp]) { $0.count == good.size ? good.sha256 : "other" }
        XCTAssertEqual(library.packs["studio"], .init(installed: 150))
        XCTAssertEqual(library.packs["p0"], .init(installed: 1, missing: 97, damaged: 2))
        XCTAssertEqual(library.packs["sfx"], .init(missing: 120))
        XCTAssertNotNil(library.files["mod_a_101"])
        XCTAssertNil(library.files["mod_a_581"])
        XCTAssertFalse(library.packs["p0"]!.complete)

        // import: subfolders are searched, only intact files of the catalog are taken
        let source = temp.appendingPathComponent("source/P0"), target = temp.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(count: good.size!).write(to: source.appendingPathComponent("mod_a_101.mp3"))
        try Data(count: 5).write(to: source.appendingPathComponent("mod_a_571.mp3"))
        try Data(count: 5).write(to: source.appendingPathComponent("other.mp3"))
        for _ in 0..<2 {
            let count = try VoiceLibrary.install(from: temp.appendingPathComponent("source"), to: target, catalog: c) { _ in good.sha256 }
            XCTAssertEqual(count, 1)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), ["mod_a_101.mp3"])
    }

    /// The tone Moritz chose. The original stays unchanged and outside the repository, the candidates are not in the catalog.
    func testRewardTonesAreTheApprovedFiles() throws {
        let c = try VoiceCatalog(folder: folder)
        let approved: [RewardTone: String] = [
            .hit: "ab63986f0d968fc76b1153ef2e3896c884a4a7bfa6408d8a7ac0d56e8d88055b",
            .five: "9576a1e8f60d69128cbfe387e604227bf6b38f72f66041377f35a41324b5c14f",
            .ten: "3c219a05125f196f6c1ee8a86e5e5674f6093110b3cae1ef40913384bd34ffd2"]
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), source = temp.appendingPathComponent("source"), target = temp.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        for tone in RewardTone.allCases {
            let clip = try XCTUnwrap(c.clips[tone.rawValue])
            XCTAssertEqual(clip.sha256, approved[tone])
            XCTAssertTrue(clip.isSound)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(clip.fileName).path), "the repository is public")
            try Data(count: clip.size!).write(to: source.appendingPathComponent(clip.fileName))
        }
        XCTAssertEqual(try VoiceLibrary.install(from: source, to: target, catalog: c) { _ in nil }, 3)
        let library = VoiceLibrary(catalog: c, folders: [target]) { _ in nil }
        XCTAssertEqual(library.packs["reward"], .init(installed: 3))
        for tone in RewardTone.allCases { XCTAssertEqual(tone.clip(in: library.files), tone.rawValue) }
    }

    func testLedgerRotatesRestsAndSurvivesARestart() throws {
        let c = try VoiceCatalog(folder: folder)
        let trigger = try XCTUnwrap(c[.rideStance]), all = Set(c.clips.keys)
        var ledger = CueLedger(), now = Date(timeIntervalSince1970: 1_800_000_000), heard: [String] = []
        for _ in 0..<8 {
            let clip = try XCTUnwrap(ledger.choose(trigger, catalog: c, installed: all, phase: .ride, now: now))
            ledger.used(trigger.id, clip: clip, now: now)
            heard.append(clip)
            XCTAssertNil(ledger.choose(trigger, catalog: c, installed: all, phase: .ride, now: now + 44))
            ledger = try JSONDecoder().decode(CueLedger.self, from: JSONEncoder().encode(ledger))
            now += 46
        }
        XCTAssertEqual(heard, trigger.clips + trigger.clips)
        XCTAssertNil(ledger.choose(trigger, catalog: c, installed: all, phase: .lift, now: now))
        XCTAssertNil(ledger.choose(trigger, catalog: c, installed: all, phase: .uncertain, now: now))
        XCTAssertNil(ledger.choose(trigger, catalog: c, installed: [], phase: .ride, now: now))
        XCTAssertEqual(ledger.choose(trigger, catalog: c, installed: ["bal_008"], phase: .ride, now: now), "bal_008")
        XCTAssertNotNil(ledger.choose(trigger, catalog: c, installed: all, phase: .ride, now: now - 9999), "clock set back")
    }
}

final class SpeechGateTests: XCTestCase {
    private let cue = [Cue("a")]

    func testNeverTwoAtOnce() throws {
        // 20000 random events: the player may only start when nothing plays
        var gate = SpeechGate(), playing: Int?, random = SystemRandomNumberGenerator(), now = 0.0, starts = 0
        let ranks: [VoicePriority] = [.tip, .praise, .correction, .system, .answer]
        func apply(_ s: SpeechGate.Step) {
            if s.stop { XCTAssertNotNil(playing); playing = nil }
            if let item = s.start { XCTAssertNil(playing); playing = item.ticket; starts += 1 }
            XCTAssertEqual(gate.active?.ticket, playing)
            XCTAssertLessThanOrEqual(gate.waiting.count, SpeechGate.capacity)
        }
        for _ in 0..<20000 {
            now += Double.random(in: 0...3, using: &random)
            switch Int.random(in: 0...11, using: &random) {
            case 0...4: apply(gate.submit(cue, priority: ranks.randomElement()!, phases: [[.ride], [.lift, .stopped], nil].randomElement()!,
                                          patience: Double.random(in: 0...20), now: now))
            case 5...7:
                let ticket = (playing ?? 0) - Int.random(in: 0...1)     // sometimes the callback of an older clip
                if ticket == playing { playing = nil }
                apply(gate.finished(ticket, now: now))
            case 8: apply(gate.enter([.ride, .lift, .stopped, .uncertain].randomElement()!, now: now))
            case 9: apply(gate.hold([.interruption, .headphones, .muted].randomElement()!, now: now))
            case 10: [.interruption, .headphones, .muted].forEach { gate.release($0) }
            default: apply(gate.cancel())
            }
        }
        XCTAssertGreaterThan(starts, 500)
    }

    func testPriorityOrderAndExpiry() {
        var g = SpeechGate()
        let first = g.submit(cue, priority: .tip, patience: 5, now: 0).start!
        XCTAssertEqual(g.submit([Cue("tip")], priority: .tip, patience: 5, now: 0), .nothing)
        XCTAssertEqual(g.submit([Cue("system")], priority: .system, patience: 5, now: 0), .nothing)
        XCTAssertEqual(g.submit([Cue("old")], priority: .system, patience: 0.5, now: 0), .nothing)
        let second = g.finished(first.ticket, now: 1).start!
        XCTAssertEqual(second.cues, [Cue("system")])
        XCTAssertEqual(g.finished(first.ticket, now: 1), .nothing, "a repeated callback changes nothing")
        XCTAssertEqual(g.finished(second.ticket, now: 1).start?.cues, [Cue("tip")], "the expired one is skipped")
    }

    func testAnswerCutsATipButNotAnotherAnswer() {
        var g = SpeechGate()
        _ = g.submit(cue, priority: .tip, patience: 5, now: 0)
        let step = g.submit([Cue("answer")], priority: .answer, patience: 5, now: 0)
        XCTAssertTrue(step.stop)
        XCTAssertEqual(step.start?.cues, [Cue("answer")])
        XCTAssertEqual(g.submit([Cue("second")], priority: .answer, patience: 5, now: 0), .nothing)
    }

    func testDebriefEndsWhenTheDescentBegins() {
        var g = SpeechGate()
        XCTAssertEqual(g.enter(.lift, now: 0), .nothing)
        XCTAssertNotNil(g.submit(cue, priority: .system, phases: [.lift, .stopped], patience: 60, now: 0).start)
        _ = g.submit([Cue("more")], priority: .tip, phases: [.lift], patience: 60, now: 0)
        XCTAssertEqual(g.enter(.stopped, now: 1), .nothing, "standing still at the top is fine")
        XCTAssertEqual(g.enter(.ride, now: 2), .init(stop: true))
        XCTAssertTrue(g.waiting.isEmpty)
        XCTAssertEqual(g.submit(cue, priority: .system, phases: [.lift, .stopped], patience: 60, now: 3), .nothing)
        XCTAssertNotNil(g.submit(cue, priority: .correction, phases: [.ride], patience: 3, now: 3).start)
        XCTAssertTrue(g.enter(.uncertain, now: 4).stop)
        XCTAssertEqual(g.submit(cue, priority: .answer, phases: [.lift, .stopped, .ride], patience: 3, now: 4), .nothing)
    }

    /// The mode without audio also silences what the rider or the app asks for, and headphones or a call do not end it.
    func testTheModeWithoutAudioLetsNothingThrough() {
        var g = SpeechGate()
        _ = g.enter(.stopped, now: 0)
        _ = g.submit(cue, priority: .system, patience: 99, now: 0)
        XCTAssertEqual(g.hold(.silentMode, now: 1), .init(stop: true))
        g.release(.headphones); g.release(.interruption); g.release(.muted)
        for priority in [VoicePriority.tip, .praise, .correction, .system, .answer] {
            XCTAssertEqual(g.submit(cue, priority: priority, patience: 9, now: 5000), .nothing)
        }
        XCTAssertEqual(g.test(now: 5000), .nothing)
        XCTAssertFalse(g.allowsTone(5000))
        g.release(.silentMode)
        XCTAssertTrue(g.waiting.isEmpty, "nothing is said later")
        XCTAssertNotNil(g.submit(cue, priority: .system, patience: 9, now: 5001).start)
    }

    func testCallsAndHeadphonesDropEverythingWithoutReplay() {
        var g = SpeechGate()
        _ = g.submit(cue, priority: .system, patience: 99, now: 0)
        _ = g.submit(cue, priority: .system, patience: 99, now: 0)
        XCTAssertEqual(g.hold(.headphones, now: 1), .init(stop: true))
        XCTAssertEqual(g.submit(cue, priority: .answer, patience: 9, now: 5000), .nothing, "silent until they are back")
        g.release(.headphones)
        XCTAssertNil(g.active)
        XCTAssertTrue(g.waiting.isEmpty)
        _ = g.hold(.interruption, now: 6000)
        XCTAssertEqual(g.submit(cue, priority: .answer, patience: 9, now: 6010), .nothing)
        XCTAssertNotNil(g.submit(cue, priority: .answer, patience: 9, now: 6061).start, "iOS may never report the end")
    }
}

final class RideCoachTests: XCTestCase {
    private func turn(_ i: Int, _ change: (inout TurnMetrics) -> Void = { _ in }) -> TurnMetrics {
        var m = TurnMetrics()
        m.start = Double(i) * 2
        m.duration = 2
        m.isRight = i % 2 == 0
        m.reliable = true
        m.maxEdge = 45; m.earlyEdging = 80; m.transitionMS = 200; m.syncMS = 40; m.speed = 11
        change(&m)
        return m
    }
    private func ride(_ turns: Range<Int>, _ c: inout RideCoach, _ change: (inout TurnMetrics) -> Void = { _ in }) -> [(Int, VoiceEvent)] {
        turns.compactMap { i in
            let m = turn(i, change)
            return c.turn(m, now: m.end + 0.1, speed: m.speed).map { (i, $0) }
        }
    }

    func testGoodSkiingStaysSilent() {
        var c = RideCoach()
        XCTAssertTrue(ride(0..<200, &c).isEmpty)
    }

    func testNeedsFiveReliableTurnsOnBothSides() {
        var c = RideCoach()
        let spoken = ride(0..<6, &c) { $0.backseat = true }
        XCTAssertEqual(spoken.first?.0, 4)
        XCTAssertEqual(spoken.first?.1, .rideStance)
        c = RideCoach()
        XCTAssertTrue(ride(0..<60, &c) { $0.backseat = true; $0.isRight = true }.isEmpty)
    }

    func testDoubtfulDataIsSilence() {
        var c = RideCoach()
        XCTAssertTrue(ride(0..<60, &c) { $0.backseat = true; $0.reliable = false }.isEmpty)
        XCTAssertTrue(ride(0..<60, &c) { $0.backseat = true; $0.reliable = nil }.isEmpty)
        // every fourth turn doubtful: never five in a row
        XCTAssertTrue(ride(0..<60, &c) { $0.backseat = true; $0.reliable = Int($0.start / 2) % 4 != 0 }.isEmpty)
        let late = turn(100) { $0.backseat = true }
        XCTAssertNil(c.turn(late, now: late.end + 5, speed: 11))
        XCTAssertNil(RideCoach.missShare(.transition, (0..<6).map { turn($0) { $0.transitionMS = nil } }), "unknown is not a miss")
    }

    func testFastOrIcyIsSilence() {
        var c = RideCoach()
        XCTAssertTrue(ride(0..<60, &c) { $0.backseat = true; $0.speed = 20 }.isEmpty)
        c = RideCoach()
        XCTAssertTrue(ride(0..<60, &c) {
            $0.backseat = true
            var p = try! JSONDecoder().decode(SwingPrediction.self, from: Data(#"{"kind":"\#(SwingKind.allCases[0].rawValue)","confidence":90,"highBand":0}"#.utf8))
            p.surface = .ice; p.surfaceConfidence = 80
            $0.prediction = p
        }.isEmpty)
    }

    func testBacksOffWhenNothingChanges() {
        var c = RideCoach()
        let spoken = ride(0..<300, &c) { $0.backseat = true }
        XCTAssertEqual(spoken.map(\.1), [.rideStance, .rideStance], "then the topic rests until the next run")
        XCTAssertGreaterThanOrEqual(2 * (spoken[1].0 - spoken[0].0), 90)
        c.runStarted()
        XCTAssertEqual(ride(300..<310, &c) { $0.backseat = true }.first?.1, .rideStance)
    }

    func testPraisesOnlyARealChange() {
        var c = RideCoach()
        let first = ride(0..<5, &c) { $0.syncMS = 200 }
        XCTAssertEqual(first.map(\.1), [.ridePair])
        let after = ride(5..<40, &c)
        XCTAssertEqual(after.map(\.1), [.praisePair])
        XCTAssertGreaterThanOrEqual(2 * (after[0].0 - 4), 20)
    }

    func testTopics() {
        func first(_ change: (inout TurnMetrics) -> Void) -> VoiceEvent? { var c = RideCoach(); return ride(0..<8, &c, change).first?.1 }
        XCTAssertEqual(first { $0.earlyEdging = 30 }, .rideEdge)
        XCTAssertNil(first { $0.earlyEdging = 30; $0.maxEdge = 20 }, "a flat easy turn needs no early edge")
        XCTAssertEqual(first { $0.transitionMS = 500 }, .rideTransition)
        XCTAssertEqual(first { if !$0.isRight { $0.earlyEdging = 55 } }, .rideLeftStart)
        XCTAssertEqual(first { if $0.isRight { $0.earlyEdging = 55 } }, .rideEdge, "no recording names the right side, so the one for both")
    }

    /// The same turns with the sides changed over are judged the same way.
    func testBothSidesAreJudgedAlike() {
        for early in stride(from: 40.0, through: 80, by: 5) {
            let left = (0..<6).map { turn($0) { if !$0.isRight { $0.earlyEdging = early } } }
            let right = left.map { m -> TurnMetrics in var m = m; m.isRight.toggle(); return m }
            XCTAssertEqual(RideCoach.missShare(.leftStart, left), RideCoach.missShare(.rightStart, right))
            XCTAssertEqual(RideCoach.missShare(.rightStart, left), RideCoach.missShare(.leftStart, right))
        }
        for changed in [false, true] {
            var c = RideCoach()
            XCTAssertEqual(ride(0..<5, &c) { if $0.isRight == changed { $0.earlyEdging = 55 } }.count, 1)
            XCTAssertEqual(ride(5..<40, &c).map(\.1), [changed ? .praiseEdge : .praiseLeftStart])
        }
    }

    func testTheChosenVoiceIsWhatSpeaks() {
        XCTAssertEqual(VoiceChoice(nil, language: nil), .studio)
        XCTAssertEqual(VoiceChoice("", language: nil), .studio)
        XCTAssertEqual(VoiceChoice("a", language: "en-GB"), .system("a", .english))
        XCTAssertEqual(VoiceChoice("a", language: nil), .missing)
        XCTAssertEqual(VoiceChoice("a", language: "de-DE"), .system("a", .german))
        XCTAssertEqual(VoiceChoice("a", language: "fr-FR"), .missing, "no texts for this voice")
        XCTAssertEqual(VoiceChoice("a", language: "de-AT").language, .german)
        XCTAssertEqual([VoiceChoice.studio, .missing].map(\.language), [.english, .english], "the recordings are English")
    }

    func testUnevenRhythm() {
        var c = RideCoach(), t = 0.0, spoken: [VoiceEvent] = []
        for (i, d) in [1.5, 3, 1.5, 1.5, 3, 1.5, 1.5].enumerated() {
            let m = turn(i) { $0.start = t; $0.duration = d }
            t += d
            if let e = c.turn(m, now: m.end, speed: m.speed) { spoken.append(e) }
        }
        XCTAssertEqual(spoken, [.rideRhythm])
    }

    func testKnownWeaknessGoesFirst() {
        func first(_ drill: Drill) -> VoiceEvent? {
            var c = RideCoach()
            for i in 0..<5 {
                let m = turn(i) { $0.backseat = true; $0.syncMS = 200 }
                if let e = c.turn(m, now: m.end, speed: m.speed, personal: { $0 == drill ? 0.8 : 0.2 }) { return e }
            }
            return nil
        }
        XCTAssertEqual(first(.parallel), .ridePair)
        XCTAssertEqual(first(.center), .rideStance)
    }

    func testEngineCoachIgnoresDoubtfulTurns() {
        var c = Coach()
        for i in 0..<40 { XCTAssertNil(c.turn(turn(i) { $0.reliable = false; $0.backseat = true }, t: Double(i) * 2)) }
    }

    func testEngineCues() {
        XCTAssertEqual(VoiceEvent(Cue("phone_uneven"), phone: true), .rideRhythm)
        XCTAssertNil(VoiceEvent(Cue("phone_uneven"), phone: false))
        XCTAssertNil(VoiceEvent(Cue("backseat_run"), phone: true))
        XCTAssertEqual(VoiceEvent(Cue("lost_left"), phone: false), .sensorLeftMissing)
    }

    func testNextStepFollowsTheMeasurement() {
        XCTAssertEqual(LiftBuilder.next(LiftReview(iq: 90, previous: nil, left: 40, right: 40, scores: [50, 80, 80, 80])), .nextBalance)
        XCTAssertEqual(LiftBuilder.next(LiftReview(iq: 130, previous: nil, left: 40, right: 40, scores: [90, 95, 92, 91])), .nextKeep)
        XCTAssertNil(LiftBuilder.next(LiftReview(iq: 90, previous: nil, left: nil, right: nil, scores: [])))
    }
}

final class CoachQuestionTests: XCTestCase {
    func testQuestions() {
        let cases: [(String, VoiceEvent?)] = [
            ("Kannst du meinen Druck messen?", .askWeight), ("Erkennst du Rücklage?", .askBackseat),
            ("Siehst du meine Schultern?", .askUpperBody), ("Can you measure my edge angle?", .askBootRoll),
            ("Kannst du messen, ob ich carve?", .askCarve), ("Warum sagst du nichts?", .askSilent),
            ("Was ist der \(ScoreName.title)?", .askScore), ("Was ist Alto IQ?", .askScore), ("Was bedeutet Alto I Q?", .askScore), ("Wie genau bist du?", .askAccuracy),
            ("Funktionierst du ohne Internet?", .askOffline),
            ("Ich bin müde", .reportTired), ("Mein Knie tut weh", .reportPain), ("Mir ist kalt", .reportCold),
            ("Die Piste ist eisig", .reportIce), ("Es ist sehr voll hier", .reportCrowded),
            ("Ich bin nicht müde", nil), ("Ist es eisig?", nil),
            // questions of the older answers stay theirs
            ("Wie war mein linker Kantwinkel?", nil), ("Wie warm?", nil), ("Warum niedriger?", nil), ("Next drill", nil),
            ("Fahre ich in Rücklage?", nil), ("Wie schnell war ich?", nil), ("Symmetrie", nil), ("Flow Modus", nil), ("Letzter Run", nil),
            ("Wie viele Schwünge?", nil), ("xyz", nil),
        ]
        for (phrase, expected) in cases { XCTAssertEqual(CoachQuestion.parse(phrase), expected, phrase) }
    }

    func testTheVoiceSpellsTheScore() {
        XCTAssertEqual(SpokenText.prepare("Alto:IQ 99. Best Ski IQ, 101."), "Alto I Q 99. Best Ski I Q, 101.")
        XCTAssertEqual(SpokenText.prepare("Unique line: next run."), "Unique line: next run.")
    }

    func testStoredKeysStayGermanAndTitlesAreEnglish() {
        XCTAssertEqual(CoachingFocus.allCases.map(\.rawValue),
                       ["Auto-Fokus", "Kantenwinkel", "Symmetrie", "Parallelität", "Kantenwechsel", "Rhythmus"])
        XCTAssertEqual(Drill.allCases.map(\.rawValue),
                       ["Früh aufkanten", "Mittig bleiben", "Beide Seiten angleichen", "Parallel führen", "Gleichmäßiger Takt"])
        let shown = CoachingFocus.allCases.map(\.title) + Drill.allCases.flatMap { [$0.title, $0.prompt] }
            + Exercise.allCases.map(\.instruction) + Focus.allCases.map(\.title) + Metric.allCases.map(\.rawValue)
        for text in shown { XCTAssertTrue(text.allSatisfy(\.isASCII), text) }
    }

    func testTrophyKeysStay() {
        let wall = Trophy.wall(iq: 100, even: 20, chain: 0, vertical: 0, early: false, conditions: 0)
        XCTAssertEqual(wall[0].name, "Ski:IQ 100 Club")
        XCTAssertEqual(wall.filter { $0.name.hasSuffix("Even Edge Turns") }.map(\.unlocked), [true, true, false, false])
        XCTAssertFalse(wall.contains { $0.name.contains("Angle") || $0.name.contains("Speed") })
        XCTAssertEqual(wall[0].title, ScoreName.title + " 100 Club")
    }
}
