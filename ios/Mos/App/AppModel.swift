import Foundation
import MosBLE
import MosCoach
import MosCoachCore
import MosFusion
import MosMap
import MosStore
import Observation
import SwiftData
import UIKit

@MainActor
@Observable
final class AppModel {
    private(set) var live = LiveState()
    private(set) var sensors: [Side: SensorInfo] = [:]
    private(set) var active = false
    private(set) var started: Date?
    private(set) var problem: String?
    /// Bluetooth switched off or not allowed. Does not matter for the phone mode.
    private(set) var sensorProblem: String?
    /// The running session uses the iPhone in the pocket.
    private(set) var recordsWithPhone = false
    /// Summary after STOP in the phone mode.
    struct Report: Identifiable {
        let id = UUID()
        var start: Date
        var runs: Int, turns: Int, descent: Double, topSpeed: Double
        var check: PhoneCheck
        var whole: FinishedRun?
    }
    var report: Report?
    @ObservationIgnored private var ended: (PhoneCheck, FinishedRun?)?
    /// What the user has chosen for the next session.
    var prefersPhone: Bool { didSet { UserDefaults.standard.set(!prefersPhone, forKey: "skiBootSensors") } }
    /// Without a single connected boot sensor the iPhone measures in any case.
    var usesPhone: Bool { active ? recordsWithPhone : prefersPhone || !Side.allCases.contains { sensors[$0]?.connected == true } }
    private(set) var focus = Focus.balance
    /// The phone can only judge the rhythm.
    var shownFocus: Focus { usesPhone ? .rhythm : focus }
    /// Roll angle of the last 12 s for the glowing line, 10 Hz.
    private(set) var rolls: [Double] = []
    /// Track of the running session for the map.
    private(set) var track: [TrackPoint] = []
    private(set) var lastCue = ""
    private(set) var memory: CoachMemory
    private(set) var crew: [CrewEntry] = []

    let assistant = VoiceCommandEngine()
    private static let profileKey = "mos.rider.binary.v1"
    private var agent = AdaptiveCoachAgent()
    private(set) var progress: DrillProgress?
    private(set) var profileRuns = 0
    private var lastSpeech = Date.distantPast
    private var history: [RunSummary] {
        let request = FetchDescriptor<Run>()
        return ((try? store.context.fetch(request)) ?? []).sorted { $0.start > $1.start }.map(\.summary)
    }
    var targetStyle = TargetStyle.monitor { didSet { focusTarget = FocusTarget() } }
    var fixedGoal = 40.0 { didSet { focusTarget = FocusTarget() } }
    var focusTarget = FocusTarget()
    var streakSpeech = true
    var rewardSounds = true
    var metric = Metric.angle { didSet { focusTarget = FocusTarget() } }
    private(set) var latestTurn: TurnMetrics?
    @ObservationIgnored private let feedbackMotor = SkiHaptics()
    @ObservationIgnored private var lastMedia = -1.0
    var useRemote = UserDefaults.standard.bool(forKey:"remoteHUD") {
        didSet {
            UserDefaults.standard.set(useRemote,forKey:"remoteHUD")
            if active {
                if useRemote { voice.enableRemoteCommands() } else { voice.disableRemoteCommands() }
            }
        }
    }
    func selectLevel(_ level: Int) {
        window.select(level)
        UserDefaults.standard.set(try? PropertyListEncoder().encode(window),forKey:windowKey)
    }
    func markRun() {
        guard active else { return }
        let d = UserDefaults.standard
        var marks = d.array(forKey:"runMarkers") as? [Date] ?? []
        marks.append(Date())
        d.set(marks,forKey:"runMarkers")
        lastCue = "Markierung gesetzt"
        feedbackMotor.tap()
    }
    func nextMode() {
        let options = SkiMode.primary.filter { !usesPhone || $0 != .challenge }
        let index = options.firstIndex(of:mode) ?? 0
        mode = options[(index+1)%options.count]
    }
    var exercise = Exercise.outside { didSet { loadWindow() } }
    var window = LevelWindow()
    var beat = BeatSession()
    var challenge = Consistency()
    var fastBest = UserDefaults.standard.integer(forKey:"fastBest")
    var peakBest = UserDefaults.standard.double(forKey:"peakBest")
    var legacyGoal = "Rhythm"
    var bestConsistency = UserDefaults.standard.integer(forKey:"consistent30")
    var gpsOK = false
    var sideResult = ""
    func verifyLeft() { ski.verifyLeft() }
    var skew: Double?
    var liveAudio = false { didSet { if !liveAudio { voice.stop() } } }
    struct Tip: Codable, Identifiable {
        let id: UUID
        let text: String
        let time: Date
    }
    private(set) var tips = UserDefaults.standard.data(forKey:"spokenTips").flatMap {
        try? PropertyListDecoder().decode([Tip].self,from:$0)
    } ?? []
    private func remember(_ text: String) {
        guard mode != .monitor, text.count > 12, tips.first?.text != text else { return }
        tips.removeAll { !Calendar.current.isDateInToday($0.time) }
        tips.insert(Tip(id:UUID(),text:text,time:Date()),at:0)
        UserDefaults.standard.set(try? PropertyListEncoder().encode(tips),forKey:"spokenTips")
    }
    func repeatTip(_ text:String) { if live.state != .run { announce(text) } }
    var discipline = Discipline.carving
    var skill: SkiSkill?
    private var earned = UserDefaults.standard.dictionary(forKey:"skillLevels.v1") as? [String:Int] ?? [:]
    func earnedLevel(_ skill:SkiSkill,discipline:Discipline,average:Double?) -> Int? {
        let saved = earned[discipline.rawValue + "." + skill.rawValue]
        return [saved,average.map(skill.level)].compactMap { $0 }.max()
    }
    var skillLevel = 1
    var skillHits = [Bool]()
    var scoreOnly = false
    var reportIQ = true
    var reportFocus = false
    var reportTerrain = false
    var reportAchievements = false
    var reportAngles = false
    var reportSpeed = false
    var liftOnly = false
    func train(_ next:SkiSkill,discipline:Discipline,level:Int) {
        mode = .pro
        exercise = next.exercise
        skill = next
        self.discipline = discipline
        skillLevel = min(30,max(1,level))
        skillHits = []
    }
    var flowCoach = ActiveCoach()
    var axis: SkillAxis? { didSet { flowCoach = ActiveCoach() } }
    var monitorIQ = false
    var offered: Exercise?
    var music = 0 { didSet { voice.music(mode == .track ? 0 : music) } }
    var angleChain = 0
    var angleBest = UserDefaults.standard.integer(forKey:"angleChain")
    var symBest = UserDefaults.standard.integer(forKey:"symBest")
    var longest = UserDefaults.standard.integer(forKey:"longest")
    var review = UserDefaults.standard.data(forKey:"liftReview").flatMap { try? PropertyListDecoder().decode(LiftReview.self,from:$0) }
    var mode = SkiMode.flow {
        didSet {
            if oldValue != mode {
                feedbackMotor.tap()
                progress = nil; voice.stop(); lastCue = ""; skill = nil; skillHits = []
                beat = BeatSession(); challenge = Consistency()
                focusTarget = FocusTarget(); flowCoach = ActiveCoach(); offered = nil; pendingBrief = nil; angleChain = 0
                voice.music(mode == .track ? 0 : music)
                liveAudio = mode != .track && mode != .flow && mode != .restart
            }
        }
    }
    var countdown = -1
    private var lastTurn = 0.0
    private var warned = Set<String>()
    private var absent = [Side:Double]()
    private var gpsSince: Double?
    private var indexed = true
    private var liftBuilder = LiftBuilder()
    private var pendingReviewID: String?
    private var pendingBrief: String?
    private var lastBrief = Date.distantPast
    private var lastStatus = [String:Date]()
    private var windowKey: String { "levels.v1." + exercise.rawValue }
    private func loadWindow() {
        window = UserDefaults.standard.data(forKey:windowKey).flatMap { try? PropertyListDecoder().decode(LevelWindow.self,from:$0) } ?? LevelWindow()
    }
    private func status(_ text: String) {
        guard Date().timeIntervalSince(lastStatus[text] ?? .distantPast) >= 90 else { return }
        lastStatus[text] = Date()
        announce(text)
    }
    private func recover() {
        do {
            let journal = try RunJournal()
            let entries = try journal.recover()
            guard !entries.isEmpty, !store.isTemporary else { return }
            var known = try store.context.fetch(FetchDescriptor<Run>()).map(\.start)
            for entry in entries {
                let start = entry.epoch.addingTimeInterval(entry.run.summary.start)
                if known.contains(where:{ abs($0.timeIntervalSince(start)) < 0.001 }) { continue }
                let session = store.beginSession(at:start)
                let end = entry.epoch.addingTimeInterval(entry.run.summary.end)
                guard store.add(entry.run,number:1,start:start,end:end,to:session) else { throw CocoaError(.fileWriteUnknown) }
                store.finish(session,at:end)
                known.append(start)
            }
            try journal.flush(end:true)
            lastCue = "Aufzeichnung aus dem Journal wiederhergestellt."
        } catch { problem = "Wiederherstellung fehlgeschlagen. Journal bleibt erhalten."; indexed = false }
    }
    private func completeJournal(_ ok: Bool) {
        guard ok, indexed, !store.isTemporary else { problem = "Speicherung unvollständig. Journal prüfen."; return }
        do {
            try RunJournal().flush(end:true)
            status("Ski day saved. Find your runs under Activity.")
        } catch { problem = "Journalabschluss fehlgeschlagen." }
    }
    var coaching = CoachingFocus.automatic {
        didSet { updateCoaching(); if coaching != oldValue { progress = nil } }
    }

    func rhythmIntro() {
        if live.state != .run { status("Link five even turns to set the beat.") }
    }
    func acceptDrill() {
        guard let drill = offered else { return }
        mode = .pro
        exercise = drill
        offered = nil
        announce("\(drill.rawValue) selected.")
    }

    func listen() {
        guard live.state != .run, mode != .track else { return }
        voice.stop()
        assistant.begin { [weak self] phrase in
            guard let self else { return }
            if ["ja","yes","okay","ok"].contains(phrase.lowercased().trimmingCharacters(in:.punctuationCharacters)), self.offered != nil {
                self.acceptDrill()
            } else if let reply = LiftReview.answer(phrase,review:self.review,temperatures:self.sensors.values.compactMap({ $0.connected ? $0.temperature : nil })) {
                self.announce(reply)
            } else { self.respond(to:CoachCommand(phrase)) }
        }
    }

    func respond(to command: CoachCommand) {
        let result: String
        switch command {
        case .mode(let choice):
            mode = choice
            result = choice.rawValue + " selected."
        case .focus(let choice):
            coaching = choice
            mode = .monitor
            targetStyle = .monitor
            monitorIQ = false
            metric = choice == .rhythm ? .rhythm : choice == .angle ? .angle : .sync
            result = usesPhone && choice != .rhythm
                ? "Connect both boot sensors for this focus."
                : "Focus selected."
        case .lastRun:
            result = review?.parts.joined(separator:" ") ?? "No reliable run recorded yet."
        case .unknown:
            result = "Ask about your last run."
        }
        announce(result)
    }

    private func announce(_ text: String) {
        lastCue = text
        guard mode != .track, !assistant.listening else { return }
        lastSpeech = Date()
        voice.say([.speech(text)])
    }

    private func evaluate(_ m: TurnMetrics) {
        guard active && !recordsWithPhone && live.state == .run else { return }
        let now = MosClock.now
        guard m.reliable == true, now-m.end < 1 else {
            focusTarget = FocusTarget(); flowCoach.interrupt(); angleChain = 0
            beat.pause(); voice.stopBeat()
            if mode == .challenge { challenge = Consistency(); countdown = -1 }
            return
        }
        latestTurn = m
        let pm = Calendar.current.component(.hour,from: Date()) >= 13
        if mode == .pro && progress == nil {
            progress = agent.start(steep:(m.prediction?.grade ?? 0) >= 18,afternoon:pm,challenge:false,focus:coaching)
        }
        progress = agent.observe(m,afternoon:pm)
        lastTurn = now
        switch mode {
        case .track, .restart: break
        case .flow:
            if liveAudio, !assistant.listening, Date().timeIntervalSince(lastSpeech) >= 90, let q = m.quality {
                let ids = ["bal_001","edg_001","rot_001","rhy_001"]
                if let i = q.axes.indices.min(by:{ q.axes[$0] < q.axes[$1] }) {
                    lastSpeech = Date()
                    voice.say([Cue(ids[i])])
                }
            }
        case .active:
            guard let q = m.quality else { flowCoach.interrupt(); return }
            let d = UserDefaults.standard
            let flex = d.integer(forKey:"bootFlex")
            let offset = Double(d.integer(forKey:"riderLevel")) + Double(d.integer(forKey:"skiStyle")) * 0.5
                + (flex == 0 ? 0 : Double(flex-100)/40)
            let event = flowCoach.turn(q.axes,selected:axis,adjustment:offset)
            if flowCoach.streak > longest { longest = flowCoach.streak; d.set(longest,forKey:"longest") }
            guard liveAudio, !assistant.listening else { return }
            if event.ping && rewardSounds { voice.ping(angle:m.maxEdge) }
            if event.raised && streakSpeech {
                let streak = flowCoach.streak
                Task { @MainActor in
                    try? await Task.sleep(for:.milliseconds(180))
                    if active && mode == .active && liveAudio && flowCoach.streak == streak {
                        announce("\(streak) in a row. Target raised!")
                    }
                }
            } else if flowCoach.count == 10, let target = flowCoach.target, let axis = flowCoach.axis {
                announce("\(axis.rawValue) target, \(Int(target)).")
            }
        case .monitor:
            if targetStyle != .monitor && !monitorIQ {
                let hit = focusTarget.record(metric.reading(m),fixed:targetStyle == .fixed ? fixedGoal : nil,
                                             limit:metric == .angle ? 90 : 100)
                if liveAudio && !assistant.listening {
                    if hit && streakSpeech && focusTarget.streak.isMultiple(of:10) {
                        voice.latest("\(focusTarget.streak) in a row.")
                    } else if hit && rewardSounds { voice.ping(angle:m.maxEdge) }
                }
                return
            }
            let number = monitorIQ ? m.quality.map { String($0.iq) } : metric.message(m)
            if let text = number?.replacingOccurrences(of:"Grad pro Sekunde",with:"degrees per second")
                .replacingOccurrences(of:"Grad",with:"degrees").replacingOccurrences(of:"Millisekunden",with:"milliseconds")
                .replacingOccurrences(of:"Sekunden",with:"seconds").replacingOccurrences(of:"Prozent",with:"percent")
                .replacingOccurrences(of:",",with:".") {
                lastCue = text
                if liveAudio && !assistant.listening { voice.latest(text) }
            }
        case .pro:
            if let skill {
                guard Discipline(m) == discipline, let value = skill.measurement(m) else { return }
                let hit = value >= skill.target(skillLevel)
                skillHits = Array((skillHits+[hit]).suffix(20))
                if liveAudio && !assistant.listening && hit { voice.ping(angle:m.maxEdge) }
                if skillHits.count == 20 && skillHits.filter({$0}).count >= 16 {
                    let key = discipline.rawValue + "." + skill.rawValue
                    earned[key] = max(earned[key] ?? 0,skillLevel)
                    UserDefaults.standard.set(earned,forKey:"skillLevels.v1")
                    skillLevel = min(30,skillLevel + 1)
                    skillHits = []
                    lastCue = "Level \(skillLevel) · \(skill.rawValue)"
                }
                return
            }
            let pass = exercise.check(m,level:window.level)
            window.record(pass)
            UserDefaults.standard.set(try? PropertyListEncoder().encode(window),forKey:windowKey)
            if let pass {
                lastCue = pass ? "Treffer" : "Außerhalb des Zielbereichs"
                if liveAudio && !assistant.listening { voice.ping(angle:pass ? 70 : 20) }
            }
        case .beat:
            beat.turn(m.duration)
            if let period = beat.period, liveAudio && !assistant.listening {
                voice.beat(after:m.end+period-now)
            }
        case .challenge:
            let clean = (m.edgeReversal ?? 100) < 5 && m.parallelism >= 90 && m.prediction?.kind != .drift
            angleChain = clean && m.maxEdge >= 45 ? angleChain+1 : 0
            if angleChain > angleBest { angleBest = angleChain; UserDefaults.standard.set(angleBest,forKey:"angleChain") }
            let similarity = Int(m.edgeSimilarity.rounded(.down))
            if similarity > symBest { symBest = similarity; UserDefaults.standard.set(similarity,forKey:"symBest") }
            guard clean else { challenge = Consistency(); countdown = -1; return }
            if challenge.start == nil { challenge.begin(now); countdown = -1 }
            let before = challenge.turnCount
            _ = challenge.tick(now,duration:m.duration)
            if challenge.turnCount > before {
                challenge.peakAngle = max(challenge.peakAngle,m.maxEdge)
            }
        }
    }

    private func feedback(_ l: LiveState) {
        let now = MosClock.now
        if mode == .beat && (l.state != .run || now-lastTurn > max(2,(beat.period ?? 4)*1.6)) && beat.phase != .summary {
            beat.pause(); voice.stopBeat()
        }
        if mode == .challenge && challenge.start != nil {
            if l.state != .run || now-lastTurn > 6 || (skew ?? 1) > 0.03 {
                if challenge.score == nil { challenge = Consistency() }
            } else if let n = challenge.tick(now), countdown != n {
                countdown = n
                if liveAudio && !assistant.listening { voice.latest(n == 0 ? "Start" : String(n)) }
            }
            if challenge.score != nil {
                if challenge.turnCount > fastBest {
                    fastBest = challenge.turnCount
                    UserDefaults.standard.set(fastBest,forKey:"fastBest")
                }
                if challenge.peakAngle > peakBest {
                    peakBest = challenge.peakAngle
                    UserDefaults.standard.set(peakBest,forKey:"peakBest")
                }
            }
            if let result = challenge.score, result > bestConsistency {
                bestConsistency = result
                UserDefaults.standard.set(result,forKey:"consistent30")
            }
        }
        if gpsOK { gpsSince = nil } else if gpsSince == nil { gpsSince = now }
        if !recordsWithPhone {
            for side in Side.allCases {
                if sensors[side]?.connected == true { absent[side] = nil }
                else if absent[side] == nil { absent[side] = now }
            }
        }
        guard l.state == .lift || (l.state == .pause && l.speed < 1) else { return }
        if !recordsWithPhone {
            for side in Side.allCases {
                let name = side == .left ? "left" : "right"
                if let time = absent[side], now-time > 3 {
                    status("The \(name) sensor is missing. Feedback paused.")
                }
                guard sensors[side]?.connected == true, let b = sensors[side]?.battery else { continue }
                let threshold = b <= 10 ? 10 : 20
                if b <= threshold && warned.insert(name+String(threshold)).inserted {
                    warned.insert(name+"20")
                    let number = String(b)
                    status("The \(name) sensor has \(number) percent battery left.")
                }
            }
        }
        if let since = gpsSince, now-since > 10 { status("GPS accuracy is low.") }
        if let brief = pendingBrief, mode != .track, !assistant.listening, !liftOnly || l.state == .lift {
            lastBrief = Date()
            pendingBrief = nil
            if let id = pendingReviewID, let review {
                offered = scoreOnly ? nil : review.focus?.drill
                var cues = scoreOnly ? [Cue.speech("Ski IQ \(review.iq)")] : liftBuilder.build(review,runID:id,stopped:true,enabled:!muted)
                if !reportIQ && !scoreOnly && !cues.isEmpty { cues.removeFirst() }
                if reportFocus,let value = review.focusReading { cues.append(.speech(value)) }
                if reportTerrain,let kind = review.terrain { cues.append(.speech("Mostly " + kind)) }
                if reportAchievements,review.personalBest == true { cues.append(.speech("New best since tracking began!")) }
                if reportAngles, let left = review.left, let right = review.right {
                    cues.append(.speech("Left \(Int(left.rounded())), right \(Int(right.rounded())) degrees."))
                }
                if reportSpeed, let peak = review.peakKPH {
                    cues.append(.speech("Top speed \(peak) kilometers per hour."))
                }
                voice.say(cues)
            } else { announce(brief) }
            pendingReviewID = nil
        }
    }

    func resetLearning() {
        agent = AdaptiveCoachAgent()
        progress = nil
        profileRuns = 0
        if let data = try? agent.profile.encoded() { UserDefaults.standard.set(data,forKey: Self.profileKey) }
    }
    var sensitivity = 1.0 { didSet { updateCoaching() } }
    var edgeOffset = 0.0 { didSet { updateCoaching() } }
    var ping = false { didSet { UserDefaults.standard.set(ping, forKey: "carvePing") } }

    private func updateCoaching() {
        let d = UserDefaults.standard
        d.set(coaching.rawValue, forKey: "bootFocus")
        d.set(sensitivity, forKey: "iceSensitivity")
        d.set(edgeOffset, forKey: "edgeOffset")
        ski.configure(coaching, sensitivity: sensitivity, offset: edgeOffset)
    }

    var muted: Bool {
        didSet {
            voice.muted = muted
            UserDefaults.standard.set(muted, forKey: "muted")
        }
    }
    var userName: String {
        didSet { UserDefaults.standard.set(userName, forKey: "name") }
    }

    let store = MosStore()
    let maps = MapDownloader(baseURL:nil)
    @ObservationIgnored private let voice: MosVoice
    @ObservationIgnored private let ski = SkiSession()
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private let userID: UUID

    init() {
        MosClock.prepare()
        let d = UserDefaults.standard
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        voice = MosVoice(folder: resources.appendingPathComponent("Voice"))
        muted = d.bool(forKey: "muted")
        prefersPhone = !d.bool(forKey: "skiBootSensors")
        userName = d.string(forKey: "name") ?? "Ich"
        userID = d.string(forKey: "userID").flatMap(UUID.init(uuidString:)) ?? UUID()
        memory = CoachMemory()
        d.set(userID.uuidString, forKey: "userID")
        memory = store.memory()
        focus = memory.plan.focus
        crew = d.data(forKey: "crew").flatMap { try? CrewEntry.decode($0) } ?? []
        voice.muted = muted
        voice.onSpoken = { [weak self] text in self?.remember(text) }
        voice.onMarker = { [weak self] in self?.markRun() }
        voice.onMode = { [weak self] in self?.nextMode() }
        voice.onMuteToggle = { [weak self] in guard let self else { return }
            if self.live.state == .run { self.muted.toggle() }
            else if self.offered != nil { self.acceptDrill() }
            else { self.listen() } }
        ski.onLive = { [weak self] l, p in self?.show(l, p) }
        ski.onSay = { [weak self] cues in self?.say(cues) }
        ski.onRun = { [weak self] r in self?.save(r) }
        ski.onFocus = { [weak self] f in self?.focus = f }
        ski.onProblem = { [weak self] p in self?.problem = p }
        ski.onEnd = { [weak self] c, r in self?.ended = (c, r) }
        ski.onSensorProblem = { [weak self] p in self?.sensorProblem = p }
        ski.onInfo = { [weak self] side, info in self?.update(side, info) }
        // Snapshot all three values before any observable setter can write defaults.
        let savedSensitivity = d.object(forKey: "iceSensitivity") as? Double ?? 1
        let savedOffset = d.double(forKey: "edgeOffset")
        let savedFocus = CoachingFocus(rawValue: d.string(forKey: "bootFocus") ?? "") ?? .automatic
        coaching = savedFocus
        sensitivity = clamp(savedSensitivity, 0.6, 1.4)
        edgeOffset = clamp(savedOffset, -4, 4)
        ping = d.bool(forKey: "carvePing")
        loadWindow()
        recover()
        ski.onSideCheck = { [weak self] value in self?.sideResult = value }
        ski.onCommit = { [weak self] ok in self?.completeJournal(ok) }
        ski.onReady = { [weak self] in self?.status("Both sensors ready. Recording your ski day.") }
        ski.onGPS = { [weak self] ok in self?.gpsOK = ok }
        ski.onSkew = { [weak self] value in self?.skew = value }
        if let data = d.data(forKey: Self.profileKey), let learned = try? RiderProfile.decode(data) {
            agent = AdaptiveCoachAgent(profile: learned)
            profileRuns = learned.runs
        }
        else if d.data(forKey: Self.profileKey) == nil {
            let query = FetchDescriptor<Run>()
            let previous = ((try? store.context.fetch(query)) ?? []).sorted { $0.start < $1.start }
            for run in previous where run.summary.phone == nil {
                let pm = Calendar.current.component(.hour,from: run.start) >= 13
                for record in run.turns.sorted(by: { $0.start < $1.start }) {
                    if let m = try? JSONDecoder().decode(TurnMetrics.self,from: record.metricsData), m.quality != nil {
                        _ = agent.observe(m,afternoon: pm)
                    }
                }
                agent.end()
            }
            profileRuns = agent.profile.runs
            if let data = try? agent.profile.encoded() { d.set(data,forKey: Self.profileKey) }
        }
        ski.onBootTurn = { [weak self] turn in self?.evaluate(turn) }
        ski.onPing = { [weak self] angle in
            guard let self, self.ping, self.active, self.mode == .pro, self.liveAudio, !self.assistant.listening else { return }
            self.voice.ping(angle: angle)
        }
        updateCoaching()
        ski.sensors.activate()
    }

    // MARK: session

    func toggleSession() { guard closing == nil else { return }; active ? stop() : start() }

    private func start() {
        progress = nil
        sideResult = ""
        beat = BeatSession(); challenge = Consistency()
        absent = [:]; warned = []; gpsSince = nil; gpsOK = false; pendingBrief = nil
        if !indexed { indexed = true; recover() }
        recordsWithPhone = usesPhone
        lastMedia = -1
        latestTurn = nil
        feedbackMotor.tap()
        active = true
        problem = nil
        report = nil
        ended = nil
        let now = Date()
        started = now
        track = []
        rolls = []
        session = store.beginSession(at: now)
        // in the pocket the screen has to switch off, otherwise the leg presses buttons
        UIApplication.shared.isIdleTimerDisabled = false
        if useRemote { voice.enableRemoteCommands() }
        ski.start(memory: memory, phone: recordsWithPhone)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "skiDemo") { playDemo(still: false, seconds: 50) }
        if UserDefaults.standard.bool(forKey: "skiStill") { playDemo(still: true, seconds: 12) }
        #endif
    }

    #if DEBUG
    /// Screenshots of the simulator workflow: a calculated run that ends by itself.
    private func playDemo(still: Bool, seconds: Double) {
        ski.playDemo(still: still)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if active { stop() }
            guard still else { return }
            try? await Task.sleep(for: .seconds(12))
            saveWhole()
        }
    }
    #endif

    private func stop() {
        music = 0
        assistant.finish(cancel: true)
        voice.stop()
        active = false
        started = nil
        UIApplication.shared.isIdleTimerDisabled = false
        feedbackMotor.tap()
        if useRemote { voice.disableRemoteCommands() }
        ski.stop()      // may still deliver the last run
        let s = session
        session = nil
        // the last run arrives through the engine queue, so close the session behind it
        ski.queue.async {
            DispatchQueue.main.async { MainActor.assumeIsolated { if let s { self.finish(s) } } }
        }
        closing = s
    }
    @ObservationIgnored private var closing: Session?
    private func finish(_ s: Session) {
        let runs = s.runs, start = s.start
        let totals = (runs.count, runs.map(\.turnCount).reduce(0, +), runs.map(\.descent).reduce(0, +), runs.map(\.topSpeed).max() ?? 0)
        store.finish(s, at: Date())
        HealthExport.finish(s)
        closing = nil
        guard let (check, whole) = ended else { return }
        ended = nil
        Task {
            // the STOP dialog has to be gone before the next sheet can appear
            try? await Task.sleep(for: .milliseconds(700))
            guard !active else { return }
            report = Report(start: start, runs: totals.0, turns: totals.1, descent: totals.2, topSpeed: totals.3, check: check, whole: whole)
        }
    }

    /// Keeps the session of the report although no descent was recognised.
    func saveWhole() {
        guard let r = report, r.runs == 0, let f = r.whole else { return }
        let s = store.beginSession(at: r.start)
        store.add(f, number: 1, start: MosClock.date(f.summary.start), end: MosClock.date(f.summary.end), to: s)
        store.finish(s, at: Date())
        report = nil
    }

    func recalibrate() { ski.recalibrate() }
    func blink(_ side: Side) { ski.sensors.send(.blink, to: side) }
    func sleep(_ side: Side) { ski.sensors.send(.sleep, to: side) }
    func testVoice() { if mode != .track { voice.say([Cue("sys_002")]) } }

    // MARK: callbacks

    private func show(_ l: LiveState, _ p: TrackPoint?) {
        if live.state == .run && l.state != .run {
            angleChain = 0
            flowCoach.interrupt()
            if mode == .monitor || mode == .active { voice.stop() }
        }
        if l.state == .run && live.state != .run {
            pendingBrief = nil; pendingReviewID = nil; offered = nil; focusTarget = FocusTarget(); flowCoach = ActiveCoach(); angleChain = 0
            if challenge.score != nil { challenge = Consistency() }
            if beat.phase == .summary { beat = BeatSession() }
        }
        if active, l.turnsTotal > live.turnsTotal, l.turnsTotal.isMultiple(of:10) { feedbackMotor.tap() }
        if active && useRemote && l.t-lastMedia >= 1 {
            lastMedia = l.t
            let score = l.quality.map { String($0.iq) } ?? "–"
            let angle = recordsWithPhone ? "iPhone" : "L \(Show.int(l.edgeLeft))°  R \(Show.int(l.edgeRight))°"
            voice.media(title:"Ski:IQ \(score)  ·  \(angle)", mode:mode.rawValue)
        }
        live = l
        guard active else { return }
        feedback(l)
        rolls.append(l.roll)
        if rolls.count > 120 { rolls.removeFirst(rolls.count - 120) }
        if let p, l.state != .pause, track.last.map({ $0.lat != p.lat || $0.lon != p.lon }) ?? true { track.append(p) }
    }

    private func say(_ cues: [Cue]) {
        guard mode != .track, !assistant.listening else { return }
        if let cue = cues.first, ["calib_start","calib_done","shifted_run"].contains(cue.id), live.state != .run {
            let ids = ["calib_start":"sys_003","calib_done":"sys_004","shifted_run":"sys_011"]
            if let id = ids[cue.id], Date().timeIntervalSince(lastStatus[id] ?? .distantPast) >= 90 {
                lastStatus[id] = Date()
                voice.say([Cue(id)])
            }
        }
    }

    private func save(_ r: SkiSession.RunResult) {
        memory = r.memory
        store.save(memory: r.memory)
        guard let s = closing ?? session else { return }
        if r.run.summary.phone == nil {
            agent.end()
            progress = nil
            profileRuns = agent.profile.runs
            if let data = try? agent.profile.encoded() {
                UserDefaults.standard.set(data,forKey: Self.profileKey)
            }
        }
        var run = r.run
        let reference = run.summary.phone == nil && run.summary.hasGap != true ? RunReference(run.turns,restart:mode == .restart) : nil
        var brief: String
        if let reference {
            let key = mode.rawValue + "." + reference.context
            let d = UserDefaults.standard
            run.summary.moIQ = reference.iq
            run.summary.baselineIQ = d.object(forKey:"base."+key) as? Int ?? reference.iq
        }
        guard store.add(run,number:r.number,start:MosClock.date(run.summary.start),end:MosClock.date(run.summary.end),to:s) else {
            indexed = false; problem = "Lauf konnte nicht gespeichert werden."; return
        }
        if let reference {
            let key = mode.rawValue + "." + reference.context
            UserDefaults.standard.set(run.summary.baselineIQ,forKey:"base."+key)
            UserDefaults.standard.set(try? PropertyListEncoder().encode(reference),forKey:key)
        }
        voice.stopBeat()
        if mode == .beat { beat.finish() }
        if run.summary.phone == nil {
            if let q = run.summary.quality, run.summary.hasGap != true {
                let valid = run.turns.filter { $0.reliable == true }
                var item = LiftReview(iq:run.summary.moIQ ?? q.iq, previous:review?.iq,
                    left:valid.map { $0.isRight ? $0.maxEdge : $0.maxEdgeInside }.max(),
                    right:valid.map { $0.isRight ? $0.maxEdgeInside : $0.maxEdge }.max(),scores:q.axes)
                item.analyze(valid,prior:review)
                if let value = metric.meanValue(valid) {
                    item.focusReading = metric.rawValue + " " + String(format:"%.1f",value) + metric.unit
                }
                let styles = valid.compactMap { Discipline($0) }
                if styles.count >= 3, let style = Dictionary(grouping:styles,by:{ $0 }).first(where:{ $0.value.count > styles.count/2 })?.key {
                    item.terrain = style.rawValue
                }
                let priorBest = UserDefaults.standard.integer(forKey:"spokenRunBest")
                item.personalBest = priorBest > 0 && item.iq > priorBest
                UserDefaults.standard.set(max(priorBest,item.iq),forKey:"spokenRunBest")
                item.peakKPH = Int((run.summary.topSpeed*3.6).rounded())
                pendingReviewID = String(run.summary.start)
                review = item
                UserDefaults.standard.set(try? PropertyListEncoder().encode(item),forKey:"liftReview")
                brief = item.parts.joined(separator:" ")
            } else {
                review = nil
                pendingReviewID = nil
                UserDefaults.standard.removeObject(forKey:"liftReview")
                brief = "Run saved. Insufficient data for a reliable score."
            }
            guard mode != .track else { updateCrew(); return }
            lastCue = brief
            if active {
                pendingBrief = brief
                if live.state != .run { feedback(live) }
            }
            else if live.speed < 1 && Date().timeIntervalSince(lastBrief) >= 90 { announce(brief); lastBrief = Date() }
        }
        updateCrew()
    }

    private func update(_ side: Side, _ info: SensorInfo) {
        sensors[side] = info
        if info.connected, let f = info.firmware, let b = info.battery { store.update(side: side, firmware: f, battery: b) }
    }

    // MARK: crew

    func updateCrew() {
        let runs = (try? store.context.fetch(FetchDescriptor<Run>())) ?? []
        let best = runs.compactMap { $0.summary.quality?.iq }.max() ?? 0
        let edge = runs.filter { $0.turnCount >= 8 }.map(\.medianEdge).max() ?? 0
        let moguls = runs.filter(\.rough).compactMap { $0.summary.quality?.iq }.max() ?? 0
        let me = CrewEntry(id: userID, name: userName, msi: best, edge: Int(edge.rounded()), moguls: moguls, updated: Date())
        crew = CrewEntry.merge(crew, [me])
        saveCrew()
    }

    func isMe(_ e: CrewEntry) -> Bool { e.id == userID }

    func crewFile() -> URL? {
        guard let me = crew.first(where: isMe), let d = try? CrewEntry.encode([me]) else { return nil }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("mos_crew.json")
        do { try d.write(to: u, options: .atomic) } catch { return nil }
        return u
    }

    func importCrew(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let others = try CrewEntry.decode(Data(contentsOf: url)).filter { $0.id != userID }
        crew = CrewEntry.merge(crew, others)
        saveCrew()
    }

    func removeFromCrew(_ e: CrewEntry) {
        crew.removeAll { $0.id == e.id }
        saveCrew()
    }

    private func saveCrew() { UserDefaults.standard.set(try? CrewEntry.encode(crew), forKey: "crew") }
}
