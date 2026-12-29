import Foundation
import MosBLE
import MosCoach
import MosCoachCore
import MosFusion
import MosMap
import MosMapCore
import MosStore
import Observation
import SwiftData
import UIKit

@MainActor
@Observable
final class AppModel {
    private(set) var live = LiveState()
    private(set) var sensors: [Side: SensorInfo] = [:]
    /// Found for a side whose sensor was forgotten. The rider chooses.
    private(set) var foundSensors: [Side: [SensorPairing.Candidate]] = [:]
    private(set) var pairings = Dictionary(uniqueKeysWithValues: Side.allCases.map { ($0, SensorPairing().state($0)) })
    private(set) var active = false
    private(set) var started: Date?
    /// The rider has paused the recording by hand. Nothing is recorded and the coach is silent until `togglePause()`.
    private(set) var paused = false
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var pausedSeconds = 0.0
    /// Time of the running session without the pauses made by hand.
    func recordingTime(at now: Date) -> TimeInterval {
        guard let started else { return 0 }
        return max(0, (pausedAt ?? now).timeIntervalSince(started) - pausedSeconds)
    }
    func togglePause() {
        guard active, !isClosing else { return }
        #if DEBUG
        if staged { return }
        #endif
        feedbackMotor.tap()
        let now = Date()
        if recordsWithPhone { resetPhoneFeedback() }
        if paused {
            if let pausedAt { pausedSeconds += now.timeIntervalSince(pausedAt) }
            pausedAt = nil
            // the summary of the run before the pause is on the screen, nobody wants to hear it after lunch
            pendingBrief = nil; pendingReviewID = nil; afterRun = []
            latestTurn = nil
            paused = false
            ski.resume()
        } else {
            pausedAt = now
            paused = true
            assistant.finish(cancel: true)
            voice.stop()
            ski.pause()
        }
    }
    /// What is wrong, the storage first. It stays until it works again; everything else can only change the lines after it.
    var problem: String? { storageProblem ?? deviceProblem ?? locationProblem ?? notice ?? settingsProblem ?? coachProblem }
    /// Why START does not record, or what of a running recording is not saved.
    var storageProblem: String? { waitsForDisk ? Self.notSavedYet : storage.message(recording: active) }
    private var storage = StorageGate()
    /// The coach's targets cannot be read or were not saved. It never stands in the way of a recording.
    private var coachProblem: String?
    /// The settings of another iPhone were not taken over at this start.
    private let settingsProblem: String?
    private func readMemory() {
        memory = store.memory()
        coachProblem = store.isTemporary ? nil : store.storedMemory.problem      // without the database `storageProblem` says it
        focus = memory.plan.focus
    }
    /// Location and motion sensors.
    private var deviceProblem: String?
    private var locationProblem: String?
    /// What has happened to earlier recordings.
    private var notice: String?
    /// Counts how often the database was opened after the start of the app.
    private(set) var storeOpened = 0
    /// Bluetooth switched off or not allowed. Does not matter for the phone mode.
    private(set) var sensorProblem: String?
    /// The running session uses the iPhone in the pocket.
    private(set) var recordsWithPhone = false
    private(set) var phoneExercise = PhoneExercise(rawValue: UserDefaults.standard.string(forKey:"phoneExercise") ?? "") ?? .steady
    private(set) var phonePractice = PhonePractice()
    private(set) var phoneLast: PhoneRunTiming?
    @ObservationIgnored private var phoneBrief: (line: String, at: Double)?
    var phoneCanChoose: Bool { !active || paused || currentPhase.resting }
    func choosePhone(_ choice: PhoneExercise?, liveHints: Bool = false) {
        guard usesPhone, phoneCanChoose else { return }
        resetPhoneFeedback()
        guard let choice else { mode = .track; return }
        phoneExercise = choice
        UserDefaults.standard.set(choice.rawValue, forKey:"phoneExercise")
        mode = .flow
        liveAudio = liveHints
    }
    private func resetPhoneFeedback() {
        phoneBrief = nil
        phonePractice.interrupt(at: MosClock.now)
        if active && recordsWithPhone { voice.stop() }
    }
    private func phoneTurn(_ turn: TurnMetrics, _ snapshot: LiveState) {
        guard active, recordsWithPhone, !paused, mode != .track else { return }
        let now = MosClock.now
        guard hasFreshPhoneGPS(at: now) else {
            phonePractice.interrupt(at: now)
            return
        }
        let canSpeak = liveAudio && !liftOnly && !muted && !assistant.listening &&
            !voice.speaking && voice.hasPrivateOutput && currentPhase == .ride
        if let message = phonePractice.turn(turn, live:snapshot, now:now, exercise:phoneExercise, audio:canSpeak) {
            voice.say([.speech(message)], live:.turn(turn))
        }
    }

    private func hasFreshPhoneGPS(at now: Double) -> Bool {
        let age = now - gpsGoodAt
        return gpsOK && locationProblem == nil && age >= 0 && age <= FusionConfig().speedAge
    }

    /// Summary after STOP in the phone mode.
    struct Report: Identifiable {
        let id = UUID()
        var start: Date
        var runs: Int, turns: Int, descent: Double, topSpeed: Double
        var lifts = 0
        var check: PhoneCheck
        var whole: FinishedRun?
        /// The runs are only in the journal.
        var secured = false
        /// Set when "Save anyway" did not reach the disk. The report and its recording stay.
        var failure: String?
        /// Nothing was saved, and the rider still has to say whether the recording is kept.
        var isOpen: Bool { runs == 0 && whole != nil }
    }
    var report: Report?
    /// From the end of the engine until the report is on the screen.
    private var ended: (PhoneCheck, FinishedRun?)?
    /// From STOP until the last run is saved and the report of the recording is there. START does nothing meanwhile, and nothing starts
    /// by itself afterwards.
    var isSaving: Bool { isClosing || ended != nil }
    /// Why START has to wait, for Siri and the screens. nil: it does not wait for the last recording.
    var startWaits: String? {
        if active { return nil }
        if waitsForDisk { return "Your last recording is not saved yet. START works again as soon as it is." }
        if isSaving { return "The last ski day is still being saved. Try START again in a moment." }
        if isTransferring { return "Alto is working on your data. Try START again in a moment." }
        if settingsWait { return "Close Alto and open it again. Then your settings from the other iPhone are here, and START works." }
        return report?.isOpen == true ? "Your last recording has no descent. Choose in Alto whether to keep it, then tap START again." : nil
    }
    private var source: SourceChoice
    /// What the user has chosen for the next session.
    var prefersPhone: Bool { source.preferred == .iPhone }
    /// The source of the running session, otherwise the chosen one. Missing sensors never change it.
    var usesPhone: Bool { source.current == .iPhone }
    /// false: a session runs or is paused, its source stays and so does the choice.
    @discardableResult func prefer(phone: Bool) -> Bool {
        guard source.prefer(phone ? .iPhone : .bootSensors) else { return false }
        switchPhoneAudio(phone)
        UserDefaults.standard.set(!phone, forKey: "skiBootSensors")
        return true
    }
    /// START was asked for with boot sensors, but not both are connected. The ski screen then asks the rider.
    var asksForSource = false
    /// START has found that the database does not take a recording. The ski screen then asks whether to record into the journal only,
    /// with this source.
    var asksToSecure: RecordingSource?
    private var connectedSensors: Int { Side.allCases.filter { sensors[$0]?.connected == true }.count }
    /// Both boot sensors are connected, but the iPhone is chosen.
    var offersSensors: Bool { source.offersSensors(connected: connectedSensors) }

    // MARK: focus mode

    /// Hides Alto:IQ, best values, places and trophies until the session has ended. See `ScoreCurtain`.
    private(set) var focusOnly = false
    private var curtain: ScoreCurtain { ScoreCurtain(on: focusOnly, recording: active, closing: isClosing) }
    /// For everything that can be seen or asked for.
    var hidesScores: Bool { curtain.hides }
    /// Since when the coach has said nothing about the score. Older sentences may contain one.
    private var curtainSince: Date?
    var canSwitchFocusOnly: Bool { ScoreCurtain.maySwitch(on: !focusOnly, recording: active, paused: paused, phase: currentPhase) }
    func setFocusOnly(_ on: Bool) {
        guard on != focusOnly, ScoreCurtain.maySwitch(on: on, recording: active, paused: paused, phase: currentPhase) else { return }
        focusOnly = on
        guard active else { return }
        // what is being said may be a score, and nothing that was held back is said later
        voice.stop()
        if on { drawCurtain() } else { curtainSince = nil; pendingBrief = nil; pendingReviewID = nil }
        showMedia(live)
    }
    private func drawCurtain() {
        curtainSince = Date()
        milestones.expire()
        lastCue = ""
    }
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
    private static let profileKey = "mos.rider.binary.v2"
    /// Set while the profile may still hold something of a deleted run.
    private static let relearnKey = "riderRelearn"
    @ObservationIgnored private var learning: Task<Void,Never>?
    private static let oldProfileKey = "mos.rider.binary.v1"
    private var agent = AdaptiveCoachAgent()
    private(set) var profileRuns = 0
    private var lastSpeech = Date.distantPast
    @ObservationIgnored private var rideCoach = RideCoach()
    @ObservationIgnored private var runHadGap = false
    /// The sensors may have moved during this run. Then nothing is missing, but the turns are not rated.
    @ObservationIgnored private var runHadDoubt = false
    private static let results: Set<VoiceEvent> = [.levelUp,.drillHits5,.drillHits10,.drillHits15]
    @ObservationIgnored private var afterRun: [VoiceEvent] = []       // events of the descent that are announced at the next stop
    /// How long the hints of the descent take with the chosen iOS voice.
    var ridePaceNote: String? { _ = sentences; return voice.ridePaceNote }
    private var sentences = 0
    /// Which private recordings are on this phone, for the settings.
    private(set) var voicePacks: [String: VoiceLibrary.Pack] = [:]
    func refreshVoicePacks() { voicePacks = voice.packs }
    func importVoicePacks(_ folder: URL) async throws -> Int {
        let count = try await voice.importPacks(from: folder)
        voicePacks = voice.packs
        return count
    }
    /// Silence for every mode at an unknown or high speed and on difficult snow.
    private func voicePhase(_ l: LiveState) -> VoicePhase { VoicePhase(l, turn: latestTurn) }
    /// nil if the database does not answer. That is something else than no runs: what was made from them before stays then.
    private var savedRuns: [Run]? { try? store.context.fetch(FetchDescriptor<Run>()) }
    /// The own crew entry or the trophies are older than the runs. Tried again when the app comes to the front.
    @ObservationIgnored private var crewWaits = false
    @ObservationIgnored private var awardsWait = false
    private var history: [RunSummary] {
        let request = FetchDescriptor<Run>()
        return ((try? store.context.fetch(request)) ?? []).sorted { $0.start > $1.start }.map(\.summary)
    }
    var targetStyle = TargetStyle.monitor { didSet { focusTarget.restart(); newTarget() } }
    var fixedGoal = 40.0 { didSet { focusTarget.restart(); newTarget() } }
    var focusTarget = FocusTarget()
    var streakSpeech = true
    var rewardSounds = true
    var metric = Metric.angle { didSet { focusTarget.restart(); newTarget() } }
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
        if level != window.level { newTarget() }
        window.select(level)
        UserDefaults.standard.set(try? PropertyListEncoder().encode(window),forKey:windowKey)
    }
    func markRun() {
        guard active else { return }
        let d = UserDefaults.standard
        var marks = d.array(forKey:"runMarkers") as? [Date] ?? []
        marks.append(Date())
        d.set(marks,forKey:"runMarkers")
        lastCue = "Marker set"
        feedbackMotor.tap()
    }
    func nextMode() {
        if usesPhone {
            guard phoneCanChoose else { return }
            if mode == .track { choosePhone(.steady) }
            else if phoneExercise == .steady { choosePhone(.pairs, liveHints: liveAudio) }
            else { choosePhone(nil) }
            return
        }
        let options = SkiMode.primary
        let index = options.firstIndex(of:mode) ?? 0
        mode = options[(index+1)%options.count]
    }
    var exercise = Exercise.outside { didSet { if exercise != oldValue { newTarget() }; loadWindow() } }
    /// What Train judges, shows and saves.
    var practice: Practice { Practice(card:card,exercise:exercise) }
    /// The hits of this run, only for what was chosen last.
    @ObservationIgnored private var practised = PracticeRun()
    /// Another mode, card, exercise, level or focus: it counts from the next whole turn on, and nothing of the choice before is carried over.
    private func newTarget() {
        streak.interrupt()
        practised.choose(at:MosClock.now)
        afterRun.removeAll { Self.results.contains($0) }
    }
    var window = LevelWindow()
    var beat = BeatSession()
    var challenge = Consistency()
    var legacyGoal = "Rhythm"
    var bestConsistency = UserDefaults.standard.integer(forKey:"consistent30")
    var gpsOK = false
    var sideResult = ""
    func verifyLeft() { voice.play(.sidesCheck); ski.verifyLeft() }
    var skew: Double?
    /// Sound during the run in the present mode. A change by the rider is remembered for that mode. Muting is separate.
    var liveAudio = false {
        didSet {
            if !liveAudio { voice.stop() }
            if !restoring, !changingMode { liveChoice[mode] = liveAudio }
        }
    }
    private var liveChoice = [SkiMode: Bool]()
    @ObservationIgnored private var changingMode = false
    /// Confirmed hits in a row for the present target.
    private(set) var streak = TurnStreak()
    @ObservationIgnored private var turnOrder = TurnOrder()
    /// The kind of turns the present target belongs to.
    @ObservationIgnored private var context = TrainingContext()
    @ObservationIgnored private var counter = RunCounter()
    typealias Tip = SpokenTip
    private var tipLog = TipLog(UserDefaults.standard.data(forKey:"spokenTips").flatMap {
        try? PropertyListDecoder().decode([Tip].self,from:$0)
    } ?? []) {
        didSet {
            guard tipLog.tips != oldValue.tips else { return }
            UserDefaults.standard.set(try? PropertyListEncoder().encode(tipLog.tips),forKey:"spokenTips")
        }
    }
    var tips: [Tip] { hidesScores ? tipLog.tips.filter { $0.time >= curtainSince ?? .distantFuture } : tipLog.tips }
    private func remember(_ text: String, advice: Bool) {
        tipLog.begin(Tip(text:text,time:Date(),discipline:active ? latestTurn.flatMap { Discipline($0,chosen:chosenStyle) } : nil,
                         run:active && counter.number > 0 ? counter.number : nil,focus:focusTitle),
                     advice:advice)
    }
    /// The recommendation for a saved run. It is written down in every mode, also without sound.
    private func recommend(_ review: LiftReview, for run: RunSummary, id: UUID) {
        // "Alto:IQ only" asks for no advice
        guard !scoreOnly, !isDemo, let tip = SpokenTip.recommendation(review,for:run,id:id,number:counter.number,focus:focusTitle,time:Date(),hidingScore:curtain.silences) else { return }
        tipLog.write(tip)
    }

    // MARK: what the rider asks to hear

    private func refusal(byTap: Bool) -> SpokenRequest.Refusal? {
        SpokenRequest(recording:active,phase:currentPhase,byTap:byTap,muted:muted,
                      silentMode:mode == .track,liftOnly:liftOnly,listening:assistant.listening).refusal
    }
    /// A measurement that is out of date, or a pause by hand, says nothing about the movement.
    private var currentPhase: VoicePhase {
        let current = active && !paused && liveAt.map { -$0.timeIntervalSinceNow <= VoicePhase.stopSpeedAge } == true
        return current ? voicePhase(live) : .uncertain
    }
    /// Says a tip of the list again. It stays one tip, and nothing counts as practised.
    func repeatTip(_ text:String) {
        if let refusal = refusal(byTap:true) { lastCue = refusal.text; return }
        if let tip = tipLog.tips.first(where:{ $0.text == text }) { tipLog.expect(text,as:tip.id) }
        restVoice()
        announce(text)
    }
    /// For Siri: the recommendation for the last run. false: silent, the reason is on the screen.
    @discardableResult func repeatLastTip() -> Bool {
        let tip = started.flatMap { tipLog.current(run:counter.number,since:hidesScores ? curtainSince ?? .distantFuture : $0) }
        if let refusal = refusal(byTap:false) ?? (tip == nil ? .nothing : nil) { lastCue = refusal.text; return false }
        if let tip {
            tipLog.expect(tip.text,as:tip.id)
            announce(tip.text)
        }
        return true
    }
    private var lastRun: (score: LastRunScore, summary: RunSummary, practice: String?)?
    /// The last run of this recording, until the next one begins. After STOP it stays until the next START.
    var recap: RunRecap? {
        lastRun.flatMap { RunRecap(run:$0.score.run,summary:$0.summary,review:review,mode:mode,practice:$0.practice,scoreOnly:scoreOnly,hidingScore:hidesScores) }
    }
    /// For Siri: the Alto:IQ of the last run of this recording.
    @discardableResult func readIQ() -> Bool {
        if let refusal = refusal(byTap:false) ?? (hidesScores ? .scoreHidden : nil) { lastCue = refusal.text; return false }
        announce(LastRunScore.sentence(lastRun?.score,run:counter.number))
        return true
    }
    /// What is practised now, for the tips.
    private var focusTitle: String? {
        switch mode {
        case .pro: return card?.title ?? exercise.rawValue
        case .active: return flowCoach.focusName
        default: return nil
        }
    }
    var discipline = Discipline.carving {
        didSet {
            guard discipline != oldValue, let old = card, old.discipline != discipline else { return }
            // the same skill in the other style, if it exists there, with its own level
            let next = old.skill.flatMap { discipline.skills.contains($0) ? PathSkill.card($0,discipline) : nil }
            card = next
            if let next { training = windows.training(next,level:(levels.earned(next) ?? 0)+1,finished:levels.completed(next)) }
        }
    }
    /// Only in training does the choice say something about the snow: moguls and powder cannot be recognised for certain.
    private var chosenStyle: Discipline? { mode == .pro && card != nil ? discipline : nil }
    /// The chosen card of the training path. It stays when the mode changes.
    var card: PathSkill? { didSet { if card != oldValue { newTarget() } } }
    /// The older skill behind the card.
    var skill: SkiSkill? {
        get { card?.skill }
        set { card = newValue.map { .card($0,discipline) } }
    }
    /// Earned levels, separate from what the season average suggests.
    private(set) var levels = SkillLevels(UserDefaults.standard.dictionary(forKey:"skillLevels.v1") as? [String:Int] ?? [:],
        records:UserDefaults.standard.data(forKey:"skillLevelRecords.v1").flatMap { try? PropertyListDecoder().decode([String:LevelRecord].self,from:$0) } ?? [:])
    /// What was trained on which day.
    private(set) var trainingDays = UserDefaults.standard.data(forKey:"trainingDays.v1")
        .flatMap { try? PropertyListDecoder().decode(TrainingDays.self,from:$0) } ?? TrainingDays()
    /// The higher of the earned and the estimated level. Prefer `levels.earned` and `levels.estimate`.
    func earnedLevel(_ skill:SkiSkill,discipline:Discipline,average:Double?) -> Int? { levels.level(.card(skill,discipline),average:average) }
    /// The same for a card of the path. nil: nothing known, or a card without a measurement.
    func level(_ card:PathSkill,average:Double?) -> Int? { levels.level(card,average:average) }
    /// Personal marks of Alto:IQ, each unlocked once.
    private(set) var milestones = UserDefaults.standard.data(forKey:"milestones.v1").flatMap {
        try? PropertyListDecoder().decode(MilestoneLedger.self,from:$0)
    } ?? MilestoneLedger()
    @ObservationIgnored private var bests = UserDefaults.standard.data(forKey:"runBests.v1").flatMap {
        try? PropertyListDecoder().decode(RunBests.self,from:$0)
    } ?? RunBests()
    /// Notes of the rider for each ski day: text, skis, boots and snow.
    private(set) var dayBook = SkiDayBook()
    func dayNote(on date: Date) -> SkiDayNote { dayBook.note(on: date) }
    /// false: not saved, nothing has changed.
    @discardableResult func saveDayNote(_ note: SkiDayNote, on date: Date) -> Bool {
        do { try dayBook.set(note, on: date); return true } catch { return false }
    }
    /// Equipment and note of one recording. false: not saved, nothing has changed.
    @discardableResult func saveRecordingNote(_ note: SkiDayNote, started start: Date) -> Bool {
        do { try dayBook.set(note, recording: start); return true } catch { return false }
    }
    /// What the rider said about one segment. false: not saved, nothing has changed.
    @discardableResult func saveSegmentNote(_ note: SegmentNote, of run: RunMark) -> Bool {
        do { try dayBook.set(note, of: run); return true } catch { return false }
    }
    @discardableResult func removeSegmentNotes(of run: RunMark) -> Bool {
        do { try dayBook.removeSegmentNotes(of: run); return true } catch { return false }
    }

    // MARK: remembered choices

    private static let settingsKey = "coachSettings.v1"
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var savedSettings = CoachSettings()
    // Keep the boot coach configuration when the phone is chosen, even for one run only.
    private var parkedBootAudio: (mode: SkiMode, live: Bool, choices: [SkiMode: Bool])?
    private func switchPhoneAudio(_ phone: Bool) {
        guard phone != (parkedBootAudio != nil) else { return }
        voice.stop()
        let previous = restoring
        restoring = true
        defer { restoring = previous }
        if phone {
            parkedBootAudio = (mode, liveAudio, liveChoice)
            mode = .track
            liveAudio = false
        } else if let boot = parkedBootAudio {
            mode = boot.mode
            liveChoice = boot.choices
            liveAudio = boot.live
            parkedBootAudio = nil
        }
    }

    private var settings: CoachSettings {
        var s = CoachSettings()
        s.mode = mode; s.discipline = discipline; s.card = card; s.skillLevel = skillLevel; s.exercise = exercise; s.axis = axis
        s.focusMetric = focusMetric; s.liveChoice = liveChoice
        s.metric = metric; s.targetStyle = targetStyle; s.fixedGoal = fixedGoal; s.monitorIQ = monitorIQ
        s.liveAudio = liveAudio; s.streakSpeech = streakSpeech; s.rewardSounds = rewardSounds
        s.scoreOnly = scoreOnly; s.liftOnly = liftOnly; s.reportIQ = reportIQ; s.reportFocus = reportFocus; s.reportTerrain = reportTerrain
        s.reportAchievements = reportAchievements; s.reportAngles = reportAngles; s.reportSpeed = reportSpeed; s.focusOnly = focusOnly
        if let boot = parkedBootAudio {
            s.mode = boot.mode
            s.liveAudio = boot.live
            s.liveChoice = boot.choices
        }
        return s
    }
    /// Without sound and vibration, nobody has pressed anything.
    private func restoreSettings() {
        #if DEBUG
        // the numbered review screens choose their mode themselves
        if UserDefaults.standard.string(forKey: "review") != nil { return }
        #endif
        let s = CoachSettings(stored: UserDefaults.standard.dictionary(forKey: Self.settingsKey))
        restoring = true
        // the mode comes first, because a new mode changes the audio
        mode = s.mode
        discipline = s.discipline; exercise = s.exercise; card = s.card; axis = s.axis; focusMetric = s.focusMetric; liveChoice = s.liveChoice
        training = card.map { windows.training($0, level: s.skillLevel, finished: levels.completed($0)) } ?? SkillTraining(level: s.skillLevel)
        metric = s.metric; targetStyle = s.targetStyle; fixedGoal = s.fixedGoal; monitorIQ = s.monitorIQ
        liveAudio = s.liveAudio; streakSpeech = s.streakSpeech; rewardSounds = s.rewardSounds
        scoreOnly = s.scoreOnly; liftOnly = s.liftOnly; reportIQ = s.reportIQ; reportFocus = s.reportFocus; reportTerrain = s.reportTerrain
        reportAchievements = s.reportAchievements; reportAngles = s.reportAngles; reportSpeed = s.reportSpeed; focusOnly = s.focusOnly
        switchPhoneAudio(prefersPhone)
        restoring = false
        savedSettings = settings
        keepSettings()
    }
    /// Saves after every change of one of the values above.
    private func keepSettings() {
        let now = withObservationTracking { settings } onChange: { [weak self] in
            Task { @MainActor in self?.keepSettings() }
        }
        guard now != savedSettings else { return }
        savedSettings = now
        UserDefaults.standard.set(now.stored, forKey: Self.settingsKey)
    }
    /// 16 of 20 turns raise the level. The window goes on over several runs, it is no streak.
    private(set) var training = SkillTraining()
    @ObservationIgnored private var windows = UserDefaults.standard.data(forKey:"skillTraining.v1")
        .flatMap { try? PropertyListDecoder().decode(SkillWindows.self,from:$0) } ?? SkillWindows()
    var skillLevel: Int { training.level }
    var skillHits: [Bool] { training.hits }
    var scoreOnly = false
    var reportIQ = true
    var reportFocus = false
    var reportTerrain = false
    var reportAchievements = true
    var reportAngles = false
    var reportSpeed = false
    var liftOnly = false
    func train(_ next:SkiSkill,discipline:Discipline,level:Int) {
        train(.card(next,discipline),level:level)
    }
    /// Starts the training. The choice of sound and the mute button stay as they are.
    func train(_ next:PathSkill,level:Int) {
        mode = .pro
        exercise = next.exercise
        discipline = next.discipline
        card = next.leveled ? next : nil       // without a level there is only the exercise
        training = windows.training(next,level:level,finished:levels.completed(next))
        newTarget()
    }
    var flowCoach = ActiveCoach()
    var axis: SkillAxis? { didSet { flowCoach.restart(); newTarget() } }
    /// One metric as the only focus of Active Coach, from `Metric.focusGroups`. nil: `axis` or the weakest area.
    var focusMetric: Metric? { didSet { flowCoach.restart(); newTarget() } }
    var monitorIQ = false
    private var offer = HeardOffer()
    var offered: Exercise? { offer.drill }
    var music = 0 { didSet { voice.music(mode == .track ? 0 : music) } }
    var evenChain = 0
    var evenBest = UserDefaults.standard.integer(forKey:"evenChain")
    var symBest = UserDefaults.standard.integer(forKey:"symBest")
    var longest = UserDefaults.standard.integer(forKey:"longest")
    var review = UserDefaults.standard.data(forKey:"liftReview").flatMap { try? PropertyListDecoder().decode(LiftReview.self,from:$0) }
    var mode = SkiMode.flow {
        didSet {
            voice.silent = mode == .track
            if oldValue != mode, !restoring {
                assistant.finish(cancel:true)
                feedbackMotor.tap()
                newTarget(); voice.stop(); lastCue = ""
                // focus, card and level stay, only what was going on in the run ends
                streak.interrupt()
                beat = BeatSession(); challenge = Consistency()
                focusTarget.restart(); flowCoach.restart(); offer.clear(); pendingBrief = nil; evenChain = 0
                voice.music(mode == .track ? 0 : music)
                changingMode = true
                liveAudio = settings.live(in:mode)
                changingMode = false
                switch mode {
                case .restart: voice.play(.modeRestart)
                case .beat: voice.play(.beatReady)
                case .challenge: voice.play(.challengeReady)
                default: break
                }
            }
        }
    }
    var countdown = -1
    private var lastTurn = 0.0
    @ObservationIgnored private var batteryWatch = BatteryWatch()
    /// Low batteries of the boot sensors. They stay on the screen until the sensor was charged, also without sound.
    private var lowBattery = Set<Side>()
    var batteryNotice: String? {
        let notes = Side.allCases.filter(lowBattery.contains).map { side in
            BatteryWatch.sentence(side,percent:sensors[side]?.power?.percent,connected:sensors[side]?.connected == true)
        }
        return notes.isEmpty ? nil : notes.joined(separator:" ")
    }
    private func checkBattery(_ side: Side, _ power: BatterySnapshot) {
        batteryWatch.add(power)
        let low = !batteryWatch.isClear(side)
        if low != lowBattery.contains(side) { if low { lowBattery.insert(side) } else { lowBattery.remove(side) } }
    }
    /// Only at rest. While the coach is muted or silent the warning waits, and the screen shows it.
    private func announceBattery(_ now: Double) {
        guard !muted, mode != .track, !assistant.listening else { return }
        for warning in batteryWatch.due(at:now) {
            // the studio has a recording for the left side only
            if warning.side == .left, voice.play(.sensorLeftBatteryLow) { lastCue = warning.sentence } else { announce(warning.sentence) }
            batteryWatch.acknowledge(warning)
        }
    }
    private var absent = [Side:Double]()
    private var gpsSince: Double?
    /// The last good position. iOS sends one every second, also at a stop.
    private var gpsGoodAt = 0.0
    var phoneSpeedAvailable: Bool {
        active && !paused && hasFreshPhoneGPS(at: MosClock.now) && live.knownSpeed != nil
    }
    var phoneLeanAvailable: Bool {
        phoneSpeedAvailable && !live.stale && live.state == .run
    }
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
    /// The database was damaged, and an empty one has taken its place. The journal still has every finished run.
    /// What the rider had answered about a run is not in there. Interrupted, it goes on at the next start.
    @ObservationIgnored private var restoringRuns = false
    private func restoreRuns() async {
        do {
            let journal = try RunJournal.historyForRebuild()
            var known = try store.context.fetch(FetchDescriptor<Run>()).map(\.mark), sessions = [Int64:Session](), count = 0
            let deleted = try journal.deletedRuns()
            var unreadable = 0
            for (recording,record) in try journal.finishedRuns(strict: true) {
                let entry: RunJournal.Entry
                do {
                    guard let checked = try journal.rebuilding(record, excluding: deleted) else { continue }
                    entry = checked
                } catch is DecodingError {
                    unreadable += 1
                    continue
                }
                let mark = entry.mark
                if entry.isAmong(known) { continue }
                guard let s = store.restore(entry.run,id:entry.id ?? UUID(),start:mark.start,end:mark.end,zone:entry.zone,into:sessions[recording]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                sessions = [recording:s]
                known.append(mark)
                count += 1
                await Task.yield()          // a season takes a while, and the app has to stay usable
            }
            guard unreadable == 0 else {
                notice = "Restored \(count) runs. \(unreadable) journal records are unreadable. Recovery remains incomplete."
                return
            }
            store.restored()
            updateCrew()
            notice = "The run database was damaged. \(count) \(count == 1 ? "run was" : "runs were") restored from the journal. The damaged file is kept."
        } catch { notice = "The run database was damaged. Restoring the runs from the journal did not finish and goes on at the next start." }
    }
    /// Brings the runs that only the journal has into the database. false: not all of them are there.
    private func recover() -> Bool {
        guard !store.isTemporary else { return false }
        do {
            // The normal writer can create an empty log or set a damaged log aside.
            // Neither is a valid source of history for a newly rebuilt database.
            let journal = try RunJournal(rebuilding: store.isRebuilt)
            try store.recoverTimelines(journal)
            let entries = try journal.recover(strict: store.isRebuilt)
            // behind the runs from below, so that it finds them in the database
            defer { if store.isRebuilt, !restoringRuns { restoringRuns = true; Task { await restoreRuns(); restoringRuns = false } } }
            guard !entries.isEmpty else { return true }
            var known = try store.context.fetch(FetchDescriptor<Run>()).map(\.mark)
            for entry in entries {
                let mark = entry.mark
                if entry.isAmong(known) { continue }
                guard store.keep(entry.run,id:entry.id ?? UUID(),start:mark.start,end:mark.end,sessionStart:mark.start,zone:entry.zone) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                known.append(mark)
                credit(entry)
            }
            try journal.flush(end:true)
            lastCue = "Recording restored from the journal."
            if journal.unreadable > 0 { notice = "Restored, but \(journal.unreadable) journal records were damaged." }
            if entries.contains(where:{ $0.run.summary.dayUnknown == true }) {
                notice = "Restored, but the day of a recording could not be read. It is kept under Activity and counts in no day and no season."
            }
            return true
        } catch { return false }
    }
    /// Tries again what has failed, for example when the phone was not unlocked yet at the start of the app. Never during a recording
    /// or a transfer, and it never starts one.
    @discardableResult private func repairStorage() -> Bool {
        guard !active, !isClosing, !isTransferring else { return false }
        guard !storage.isSound else { return true }
        defer { if storage.isSound { asksToSecure = nil } }
        let ok = storage.repair(reopen:{ reopenStore() },recover:{ recover() })
        if storeIsNew {
            storeIsNew = false
            storeOpened += 1
            readMemory()
            loadProfile()
            creditTransfer()
        } else if ok { learnSavedRuns(); keepProfile() }
        return ok
    }
    /// The database has just been opened, and nothing was read from it yet.
    @ObservationIgnored private var storeIsNew = false
    private func reopenStore() -> Bool {
        let temporary = store.isTemporary
        guard store.reopen() else { return false }
        if temporary { storeIsNew = true }
        return true
    }
    /// The start of the recording on the disk, in the journal and in the database. nil: there is no recording.
    /// `secured`: the rider wants to record without the database, then there is no session.
    private func beginStorage(phone: Bool, at now: Date, secured: Bool) -> (journal: RunJournal, session: Session?)? {
        let zone = TimeZone.current.identifier
        func journal() throws -> RunJournal {
            let journal = try RunJournal(rebuilding: store.isRebuilt)
            try journal.begin(epoch:MosClock.date(0),phone:phone,zone:zone)
            return journal
        }
        if repairStorage(), let begun = storage.begin(journal:journal,session:{ store.beginSession(at:now) }) {
            recordingZone = zone
            return (begun.journal,begun.session)
        }
        guard secured, let j = storage.beginSecured(journal:journal) else { return nil }
        recordingZone = zone
        return (j,nil)
    }
    /// Where the running or last recording was started.
    @ObservationIgnored private var recordingZone: String?
    /// Whether the journal has everything of the recording that STOP has ended.
    @ObservationIgnored private var journalTaken = false
    private func completeJournal(_ ok: Bool) {
        journalTaken = ok
        if ok { unsaved = [] }
        if waitsForDisk { closeRecording() }
    }
    /// Runs that neither the journal nor the database has taken. They are only in the memory of the app.
    @ObservationIgnored private var unsaved = [RunJournal.Entry]()
    /// After STOP: the disk takes neither the journal nor the runs. Alto tries again until one of them works.
    private(set) var waitsForDisk = false
    private static let notSavedYet = "Your last recording is not saved yet. Keep Alto open and free some storage. Alto tries again by itself."

    /// STOP is done when every run of the recording is on the disk, in the journal or in the database. Until then nobody is told that it
    /// is saved, and nothing new can start.
    private func closeRecording() {
        guard isClosing else { return }
        guard journalTaken || storeUnsaved() else {
            storage.report(.recovery)
            waitForDisk()
            return
        }
        if !journalTaken { ski.dropJournal() }
        waitsForDisk = false
        // the next START brings what is missing from the journal into the database first
        if journalTaken, storage.isSound {
            do {
                try RunJournal(rebuilding: store.isRebuilt).flush(end:true)
                lastCue = "Ski day saved. Find your runs under Activity."
                voice.play(.sessionSaved, otherwise: "Ski day saved. Find your runs under Activity.")
            } catch { storage.report(.recovery) }
        } else { storage.report(.recovery) }
        if let closing { finish(closing) } else { finishSecured() }
    }
    /// The way around a journal that cannot be written. true: no run is left that is only in memory.
    private func storeUnsaved() -> Bool {
        guard !unsaved.isEmpty else { return true }
        guard reopenStore() else { return false }
        while let entry = unsaved.first {
            let mark = entry.mark, id = entry.id ?? UUID()
            let kept = closing.map { store.add(entry.run,number:$0.runs.count+1,start:mark.start,end:mark.end,to:$0,id:id,zone:entry.zone) }
                ?? store.keep(entry.run,id:id,start:mark.start,end:mark.end,sessionStart:mark.start,zone:entry.zone)
            guard kept else { return false }
            unsaved.removeFirst()
            credit(entry)
        }
        return true
    }
    private func waitForDisk() {
        guard !waitsForDisk else { return }
        waitsForDisk = true
        // the rider locks the phone right after STOP, and then iOS would stop Alto before the second try
        background = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.endBackground() } }
        Task {
            var pause = 1.0
            while waitsForDisk {
                try? await Task.sleep(for: .seconds(pause))
                pause = 5
                if waitsForDisk { ski.retryJournal() }
            }
            endBackground()
        }
    }
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid
    private func endBackground() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
    }
    var coaching = CoachingFocus.automatic {
        didSet { updateCoaching() }
    }

    /// iOS has started its audio again, and everything that played has ended. A beat only comes back when the rider asks for it.
    private func audioReset() {
        guard music != 0 || mode == .beat else { return }
        music = 0
        if mode == .beat { mode = .flow }        // its clicks are a beat too
        lastCue = "iOS has restarted the audio, so the beat is off. Choose it again if you want it."
    }

    func rhythmIntro() {
        if live.state != .run { status("Link five even turns to set the beat.") }
    }
    /// `drill` nil: the one the voice has offered.
    func acceptDrill(_ drill: Exercise? = nil) {
        guard let drill = drill ?? offered else { return }
        mode = .pro
        card = nil
        exercise = drill
        offer.clear()
        lastCue = "\(drill.rawValue) selected."
        voice.play(.drillSelected, otherwise: lastCue)
    }

    var awards = [Trophy]()
    private(set) var badges = UserDefaults.standard.data(forKey:"seasonBadges.v1")
        .flatMap { try? PropertyListDecoder().decode(SeasonBadges.self,from:$0) } ?? SeasonBadges()
    private func earn(_ badge: SeasonBadge) {
        guard keepsResults, badges.earn(badge,at:Date()) else { return }
        saveBadges()
    }
    private func saveBadges() { UserDefaults.standard.set(try? PropertyListEncoder().encode(badges),forKey:"seasonBadges.v1") }
    var wakeEnabled = UserDefaults.standard.bool(forKey:"wakeEnabled") {
        didSet {
            UserDefaults.standard.set(wakeEnabled,forKey:"wakeEnabled")
            if !wakeEnabled { assistant.finish(cancel:true) }
        }
    }
    func listen() {
        guard live.state != .run, mode != .track else { return }
        voice.stop()
        restVoice()
        assistant.begin { [weak self] phrase in self?.handlePhrase(phrase) }
    }
    private func handlePhrase(_ phrase:String) {
            if let intent = Ask.parse(phrase) { answer(intent); return }
            if usesPhone { respond(to:CoachCommand(phrase)); return }
            if let event = CoachQuestion.parse(phrase) { voice.play(event); return }
            if Agreement.given(phrase), self.offered != nil {
                self.acceptDrill()
            } else if let reply = LiftReview.answer(phrase,review:self.review,temperatures:self.sensors.values.compactMap({ $0.connected ? $0.temperature : nil }),mode:mode,hidingScore:hidesScores) {
                self.announce(reply)
            } else { self.respond(to:CoachCommand(phrase)) }
    }

    func respond(to command: CoachCommand) {
        if usesPhone {
            guard phoneCanChoose else { return }
            switch command {
            case .lastRun: announce(phoneLast?.debrief(phoneExercise) ?? "No complete set of eight turns yet.")
            case .focus(.rhythm), .mode(.flow): choosePhone(.steady, liveHints:liveAudio); announce("Steady eight selected.")
            case .mode(.track): choosePhone(nil)
            default: announce("The iPhone coach measures turn timing.")
            }
            return
        }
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
            result = review?.parts(in:mode,hidingScore:hidesScores).joined(separator:" ") ?? "No reliable run recorded yet."
        case .unknown:
            result = "Ask about your last run."
        }
        announce(result)
    }

    private func announce(_ text: String, live moment: LiveMoment? = nil) {
        lastCue = text
        guard mode != .track, !assistant.listening else { return }
        lastSpeech = Date()
        voice.say([.speech(text)],live:moment)
    }

    private func contextualTip(_ m:TurnMetrics) -> Cue? {
        let hour = Calendar.current.component(.hour,from:Date())
        var themes = [hour < 11 ? "morning" : hour < 14 ? "noon" : "late","fun"]
        if m.maxEdge >= 30 { themes.append(m.maxEdge < 35 ? "edge30" : m.maxEdge < 42 ? "edge35" : m.maxEdge < 48 ? "edge42" : "edge48") }
        if let p = m.prediction {
            if let grade = p.grade,grade > 25 { themes.append("steep") }
            if let grade = p.grade,grade >= 0 && grade < 5 { themes.append("flat") }
            if (p.surfaceConfidence ?? 0) >= 55 {
                if p.chopped == true { themes.append("bumps") }
                else if p.surface == .soft { themes.append("slush") }
                else if p.surface == .ice { themes.append("ice") }
            }
        }
        return voice.contextual(themes)
    }

    /// The one reaction to a hit. The voice decides whether it may sound now.
    private func react(_ reward: TurnReward?, to m: TurnMetrics) {
        guard let reward, liveAudio, !assistant.listening else { return }
        switch reward {
        case .tone(let tone): voice.reward(tone,live:.turn(m))
        case .spoken(let count): voice.latest("\(count) in a row.",live:.turn(m))
        }
    }
    /// Counts the turn for the streak and gives the reward for it. `version`: target that was valid before the turn.
    private func count(_ m: TurnMetrics, hit: Bool?, in context: String, goal: String, version: Int) {
        let number = streak.record(m,hit:hit,scope:StreakScope(run:counter.number,context:context,goal:goal,version:version))
        react(.after(streak:number,sounds:rewardSounds,speech:streakSpeech),to:m)
    }

    /// What the turns of the running run have changed for good.
    private struct Counted {
        let card: PathSkill?, training: SkillTraining, windows: SkillWindows, window: LevelWindow, windowKey: String
        let levels: SkillLevels, trainingDays: TrainingDays, badges: SeasonBadges, practised: PracticeRun
        let evenBest: Int, symBest: Int, longest: Int, consistent: Int
        let flowCoach: ActiveCoach, context: TrainingContext, beat: BeatSession
    }
    @ObservationIgnored private var counted = TurnMarks<Counted>()

    /// The engine has taken back all turns that ended at `time` or later. Whatever they had earned goes with them.
    /// `latestTurn` stays: its snow may still be a reason for silence.
    private func withdraw(from time: Double) {
        let gone = counted.withdraw(from:time)
        guard let first = gone.first else { return }
        streak.interrupt(); focusTarget.restart(); evenChain = 0
        // also a result that is out already, otherwise the next live values would earn it again
        if !challenge.isOver || challenge.lastTurn.map({ $0 >= time }) == true { challenge = Consistency(); countdown = -1 }
        if mode == .beat { beat = first.beat; beat.pause(); voice.stopBeat() }
        if let before = gone.first(where: { $0.practised.sameChoice(as:practised) }) { 
            practised = before.practised
            // a target that was raised for one of these turns goes back as well
            flowCoach = before.flowCoach; context = before.context
            flowCoach.breakStreak()
        } else { flowCoach.restart() }
        if let before = gone.first(where: { $0.card == card }) {
            if before.training.level != training.level { lastCue = "" }
            training = before.training
        }
        windows = first.windows; levels = first.levels; trainingDays = first.trainingDays; badges = first.badges
        evenBest = first.evenBest; symBest = first.symBest; longest = first.longest; bestConsistency = first.consistent
        // each exercise as it was before its first turn that is gone
        let d = UserDefaults.standard, keep = keepsResults
        for before in gone.reversed() {
            if keep { d.set(try? PropertyListEncoder().encode(before.window),forKey:before.windowKey) }
            if before.windowKey == windowKey { window = before.window }
        }
        afterRun.removeAll { Self.results.contains($0) }
        guard keep else { return }
        d.set(try? PropertyListEncoder().encode(windows),forKey:"skillTraining.v1")
        d.set(levels.saved,forKey:"skillLevels.v1")
        d.set(try? PropertyListEncoder().encode(levels.records),forKey:"skillLevelRecords.v1")
        d.set(try? PropertyListEncoder().encode(trainingDays),forKey:"trainingDays.v1")
        saveBadges()
        d.set(evenBest,forKey:"evenChain"); d.set(symBest,forKey:"symBest")
        d.set(longest,forKey:"longest"); d.set(bestConsistency,forKey:"consistent30")
    }

    /// Levels, best values and badges come from turns that are kept, and never from test data.
    private var keepsResults: Bool { storage.keepsTurns && !isDemo }
    private func trained(earned: Int?) {
        trainingDays.record(practice,earned:earned,at:Date())
        UserDefaults.standard.set(try? PropertyListEncoder().encode(trainingDays),forKey:"trainingDays.v1")
    }

    private func evaluate(_ m: TurnMetrics) {
        guard active && !recordsWithPhone && live.state == .run else { return }
        let now = MosClock.now
        guard m.reliable == true, m.justEnded(at:now) else {
            streak.interrupt(); focusTarget.restart(); flowCoach.interrupt(); rideCoach.interrupt(); evenChain = 0
            beat.pause(); voice.stopBeat()
            if mode == .pro, card != nil, m.reliable != true { training.skip(.unreliable) }
            if mode == .challenge, !challenge.isSettling(m.end) { challenge = Consistency(); countdown = -1 }
            return
        }
        // level, target and streak count a turn once, also if it is delivered twice
        guard turnOrder.admit(m) else { return }
        counted.keep(Counted(card:card,training:training,windows:windows,window:window,windowKey:windowKey,levels:levels,trainingDays:trainingDays,
                             badges:badges,practised:practised,evenBest:evenBest,symBest:symBest,longest:longest,consistent:bestConsistency,
                             flowCoach:flowCoach,context:context,beat:beat),before:m.end)
        let missing = latestTurn.map { m.start - $0.end > AltoScore.maxPause } ?? false      // a turn before this one was not measured
        latestTurn = m
        voice.follow(RideMoment(live, turn: latestTurn))       // the snow of this turn already counts for what is said about it
        let pm = Calendar.current.component(.hour,from: Date()) >= 13
        lastTurn = now
        // the turn in which the rider chose something else belongs to neither
        if mode == .pro || mode == .active || mode == .monitor && targetStyle != .monitor && !monitorIQ, !practised.covers(m) { streak.interrupt(); return }
        switch mode {
        case .track, .restart: break
        case .flow:
            let steep = (m.prediction?.grade ?? 0) >= 18
            if liveAudio, !assistant.listening,
               let event = rideCoach.turn(m, now: now, speed: live.knownSpeed, personal: { agent.profile.risk($0, steep: steep, afternoon: pm) }) {
                voice.play(event,live:.turn(m))
            }
        case .active:
            if missing { flowCoach.breakStreak() }
            guard let q = m.quality else { flowCoach.interrupt(); streak.interrupt(); return }
            switch context.observe(m) {
            case .same: break
            case .changed: flowCoach.restart()
            case .unclear: flowCoach.breakStreak(); streak.interrupt(); return
            }
            // the first turn after a stop or a gap may have a rhythm that nobody knows: 50 stands for it and is no value to start from
            if focusMetric == nil, q.rhythmKnown == false, [nil,.rhythm].contains(flowCoach.axis ?? axis) { flowCoach.breakStreak(); streak.interrupt(); return }
            let d = UserDefaults.standard
            let flex = d.integer(forKey:"bootFlex")
            let offset = Double(d.integer(forKey:"riderLevel")) + Double(d.integer(forKey:"skiStyle")) * 0.5
                + (flex == 0 ? 0 : Double(flex-100)/40)
            let version = flowCoach.version, before = flowCoach.count
            let event = focusMetric.map { flowCoach.turn(m,focus:$0,adjustment:offset) } ?? flowCoach.turn(q.axes,duration:m.duration,selected:axis,usual:review?.focus,adjustment:offset)
            if event.streak > longest, keepsResults { longest = event.streak; d.set(longest,forKey:"longest") }
            count(m,hit:event.ping,in:String(context.version),goal:"active."+(flowCoach.focusName ?? ""),version:version)
            guard liveAudio, !assistant.listening else { return }
            if event.raised && streakSpeech {
                let raised = flowCoach.version
                Task { @MainActor in
                    // after the tone for the tenth hit
                    try? await Task.sleep(for:.milliseconds(650))
                    if active && mode == .active && liveAudio && flowCoach.version == raised { announce("Target raised!",live:LiveMoment(measured:m.end,limit:2)) }
                }
            } else if before == 9, let text = flowCoach.announcement {       // turns without a reading leave the count at 10
                announce(text,live:.turn(m))
            }
        case .monitor:
            if targetStyle != .monitor && !monitorIQ {
                switch context.observe(m) {
                case .same: break
                case .changed: if targetStyle == .adaptive { focusTarget.restart() }
                case .unclear: streak.interrupt(); return
                }
                if targetStyle == .fixed { focusTarget.fix(fixedGoal,limit:metric.targetLimit) }
                let version = focusTarget.version
                let hit = focusTarget.record(metric.reading(m),fixed:targetStyle == .fixed ? fixedGoal : nil,
                                             limit:metric.targetLimit,lowerIsBetter:metric.lowerIsBetter)
                // a larger angle or more force is shown, but never rewarded
                if metric.rewardable { count(m,hit:hit,in:String(context.version),goal:"monitor."+metric.rawValue,version:version) }
                return
            }
            if monitorIQ && hidesScores { return }
            let number = monitorIQ ? m.quality.map { String($0.iq) } : metric.message(m)
            if let text = number?.replacingOccurrences(of:"Grad pro Sekunde",with:"degrees per second")
                .replacingOccurrences(of:"Grad",with:"degrees").replacingOccurrences(of:"Millisekunden",with:"milliseconds")
                .replacingOccurrences(of:"Sekunden",with:"seconds").replacingOccurrences(of:"Prozent",with:"percent")
                .replacingOccurrences(of:",",with:".") {
                lastCue = text
                if liveAudio && !assistant.listening { voice.latest(text,live:.turn(m)) }
            }
        case .pro:
            if let card {
                let level = training.level
                // turns that are not kept count as a hit or a miss, but not for the level
                var next = training
                let recorded = next.record(m,skill:card)
                if storage.keepsTurns || recorded == nil { training = next }
                guard let result = recorded else { streak.interrupt(); return }
                if card.rewardable { count(m,hit:result.hit,in:card.discipline.rawValue,goal:card.key,version:level) }
                practised.record(practice,hit:result.hit)
                if keepsResults {
                    windows.keep(training,for:card)
                    UserDefaults.standard.set(try? PropertyListEncoder().encode(windows),forKey:"skillTraining.v1")
                    trained(earned:result.earned)
                }
                if let done = result.earned, storage.keepsTurns {
                    if !isDemo {
                        levels.earn(done,card)
                        UserDefaults.standard.set(levels.saved,forKey:"skillLevels.v1")
                        UserDefaults.standard.set(try? PropertyListEncoder().encode(levels.records),forKey:"skillLevelRecords.v1")
                    }
                    // announced at the next stop or on the lift, never during the descent
                    if card.rewardable, !training.finished { afterRun = [.levelUp] }
                    lastCue = training.finished ? "All 30 levels done · \(card.title)" : "Level \(training.level) · \(card.title)"
                }
                return
            }
            let pass = exercise.check(m,level:window.level)
            let level = window.level, hits = window.hits
            if storage.keepsTurns { window.record(pass) }
            if window.level > level { afterRun = [.levelUp] }
            else if !afterRun.contains(.levelUp), window.hits > hits, let event = [5: VoiceEvent.drillHits5, 10: .drillHits10, 15: .drillHits15][window.hits] { afterRun = [event] }
            practised.record(practice,hit:pass)
            if keepsResults {
                UserDefaults.standard.set(try? PropertyListEncoder().encode(window),forKey:windowKey)
                if pass != nil { trained(earned:window.level > level ? level : nil) }
            }
            if let pass {
                lastCue = pass ? "On target" : "Outside the target range"
            } else if let reason = exercise.notCounted(m) { lastCue = reason }
            if context.observe(m) == .unclear { streak.interrupt(); return }
            count(m,hit:pass,in:String(context.version),goal:"drill."+exercise.rawValue,version:level)
        case .beat:
            if missing { beat.pause(); voice.stopBeat() }
            let searching = beat.period == nil
            beat.turn(m.duration)
            if !searching && beat.period == nil { voice.stopBeat() }
            if searching && beat.period != nil && liveAudio && !assistant.listening { voice.play(.beatFound,live:.turn(m)) }
            if let period = beat.period, liveAudio && !assistant.listening {
                voice.beat(after:m.end+period-MosClock.now)
            }
        case .challenge:
            let clean = (m.edgeReversal ?? 100) < 5 && m.parallelism >= 90 && m.prediction?.kind != .drift
            let settling = challenge.isSettling(m.end)      // began or ended after the 30 s, only the result is still to come
            if missing { evenChain = 0 }
            if missing, !settling { challenge = Consistency(); countdown = -1 }
            evenChain = clean && m.evenEdges ? evenChain+1 : 0
            if evenChain > evenBest, keepsResults { evenBest = evenChain; UserDefaults.standard.set(evenBest,forKey:"evenChain") }
            if evenChain >= 10 { earn(.evenTurns) }
            let similarity = Int(m.edgeSimilarity.rounded(.down))
            if similarity > symBest, keepsResults { symBest = similarity; UserDefaults.standard.set(similarity,forKey:"symBest") }
            if similarity >= 98 { earn(.symmetry) }
            if settling { return }
            guard clean else { challenge = Consistency(); countdown = -1; return }
            if challenge.start == nil { challenge.begin(now); countdown = -1 }
            // the turn counts by its own time, however late it arrives
            _ = challenge.tick(m.end,duration:m.duration,similarity:m.edgeSimilarity,settle:SessionEngine.maxDelay)
        }
    }

    private func feedback(_ l: LiveState) {
        let now = MosClock.now
        if mode == .beat && (l.state != .run || now-lastTurn > max(2,(beat.period ?? 4)*1.6)) && beat.phase != .summary {
            beat.pause(); voice.stopBeat()
        }
        if mode == .challenge && challenge.start != nil {
            if challenge.isSettling(now) {
                _ = challenge.tick(now,settle:SessionEngine.maxDelay)
            } else if l.state != .run || now-lastTurn > 6 || (skew ?? 1) > 0.03 {
                if !challenge.isOver { challenge = Consistency() }
            } else if let n = challenge.tick(now), countdown != n {
                countdown = n
                if liveAudio && !assistant.listening && !l.stale { voice.latest(n == 0 ? "Start" : String(n),live:LiveMoment(measured:now,limit:1)) }
            }
            if let start = challenge.start, !challenge.isOver, liveAudio, !assistant.listening, !l.stale {
                if (15..<16).contains(now-start) { voice.play(.challengeHalfway,live:LiveMoment(measured:now,limit:1)) }
                if (20..<21).contains(now-start) { voice.play(.challengeTenSeconds,live:LiveMoment(measured:now,limit:1)) }
            }
            if let result = challenge.score {
                if result > 0 { earn(.rhythm) }
                if result > bestConsistency, keepsResults {
                    bestConsistency = result
                    UserDefaults.standard.set(result,forKey:"consistent30")
                }
            }
        }
        if gpsOK, recordsWithPhone ? !hasFreshPhoneGPS(at: now) : now-gpsGoodAt > 10 { gpsOK = false }
        if gpsOK { gpsSince = nil } else if gpsSince == nil { gpsSince = now }
        if !recordsWithPhone {
            for side in Side.allCases {
                if sensors[side]?.connected == true { absent[side] = nil }
                else if absent[side] == nil { absent[side] = now }
            }
        }
        let phase = voicePhase(l)
        guard phase.resting else { return }
        if recordsWithPhone && (paused || l.stale || !hasFreshPhoneGPS(at: now)) { return }
        if !recordsWithPhone {
            for side in Side.allCases {
                let name = side == .left ? "left" : "right"
                if let time = absent[side], now-time > 3 {
                    lastCue = "The \(name) sensor is missing. Feedback paused."
                    if mode != .track && !assistant.listening { voice.play(side == .left ? .sensorLeftMissing : .sensorRightMissing) }
                }
            }
            announceBattery(now)
        }
        if !recordsWithPhone, let since = gpsSince, now-since > 10 { status("GPS accuracy is low.") }
        if recordsWithPhone, let brief = phoneBrief {
            if !(0..<90).contains(now - brief.at) || mode == .track || muted || paused || !voice.hasPrivateOutput { phoneBrief = nil }
            else if !assistant.listening, !voice.speaking, !liftOnly || l.state == .lift,
                    !l.stale, hasFreshPhoneGPS(at: now) {
                phoneBrief = nil
                announce(brief.line, live: LiveMoment(measured: brief.at, limit: 90))
            }
        }
        if let brief = pendingBrief, mode != .track, !assistant.listening, !liftOnly || l.state == .lift {
            lastBrief = Date()
            pendingBrief = nil
            if let id = pendingReviewID, let review { tell(review,id:id,since:started,phase:phase) }
            else if !voice.play(runHadGap ? runHadDoubt ? .dataOrientation : .dataGap : .dataTooFewTurns) { announce(brief) }
            pendingReviewID = nil
        }
        if milestones.pending != nil, mode != .track, !assistant.listening, !voice.speaking, !liftOnly || l.state == .lift,
           let mark = milestones.announce(in:phase) { announce(mark.spoken) }
        // with "Chairlift only" a result waits for the chair as well, only the state of the recording does not
        if mode != .track, !assistant.listening, !voice.speaking,
           let next = afterRun.firstIndex(where: { !liftOnly || l.state == .lift || !Self.results.contains($0) }) { voice.play(afterRun.remove(at:next)) }
    }

    /// Says how the last run was, by the choices under "When you stop". `since`: start of its recording.
    private func tell(_ review: LiftReview, id: String, since start: Date?, phase: VoicePhase) {
        let choice = StopSummary(scoreOnly: scoreOnly, score: reportIQ, focus: reportFocus, terrain: reportTerrain,
                                 achievements: reportAchievements, angles: reportAngles, speed: reportSpeed)
        let hiding = curtain.silences
        let debrief = scoreOnly ? [] : liftBuilder.build(review,runID:id,stopped:true,enabled:!muted,hidingScore:hiding)
        let advice = LiftBuilder.tipIndex(review,hidingScore:hiding)
        // the part after the strongest area is the written tip, perhaps in the words of a recording
        if debrief.count > advice, let tip = tipLog.current(run:counter.number,since:start ?? .distantFuture) {
            tipLog.expect(voice.text(for:debrief[advice]),as:tip.id)
        }
        var cues = choice.cues(review, debrief: debrief, phase: phase, hidingScore: hiding)
        // only against runs of the same style and score version
        let records = choice.recordLines(review, hidingScore: hiding)
        if !records.isEmpty, let phrase = voice.newLine(records) { cues.append(.speech(phrase)) }
        voice.address(cues.first)
        voice.say(cues)
        offer.clear()       // a tap accepts only what was heard
        guard !scoreOnly, !muted else { return }
        if mode == .pro, let practice = lastRun?.practice { voice.say([.speech(practice)]) }      // before the words about the next run
        for task in review.tasks(in:mode) {
            switch task {
            case .idea(let event): if voice.play(event) { return }
            case .offer(let drill): voice.say([.speech(LiftReview.offer(drill))]); return
            }
        }
    }

    func resetLearning() {
        learning?.cancel()
        learning = nil
        UserDefaults.standard.removeObject(forKey:Self.relearnKey)
        agent.reset(now:Date())
        // targets that can be read stay, as before
        if store.storedMemory == .inaccessible { readMemory() }
        if [.undecodable, .ambiguous].contains(store.storedMemory), store.resetMemory() { readMemory() }
        // the profile of an older version is not needed any more
        UserDefaults.standard.removeObject(forKey:Self.oldProfileKey)
        keepProfile()
    }
    /// What later runs are compared with because of this run. Read it before the run is deleted.
    func comparisons(with run: Run) -> (summary: RunSummary, baselines: [String]) {
        let s = run.summary
        guard let iq = s.altoIQ, s.baselineIQ == iq, let version = s.scoreVersion else { return (s,[]) }
        // it was the first of its kind. In which mode it was skied is not stored
        let turns = run.turns.sorted { $0.start < $1.start }.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }
        let contexts = [false,true].compactMap { RunReference(turns,restart:$0)?.context }
        return (s,contexts.flatMap { c in SkiMode.allCases.map { "base."+version+"."+$0.rawValue+"."+c } }
            .filter { UserDefaults.standard.object(forKey:$0) as? Int == iq })
    }
    /// After that run was deleted: the next run of the kind begins a new baseline. Trophies that were earned stay.
    func release(_ held: (summary: RunSummary, baselines: [String])) {
        held.baselines.forEach(UserDefaults.standard.removeObject)
        guard held.summary.altoIQ != nil, let runs = savedRuns else { return }
        bests.release(held.summary,remaining:runs.map(\.summary))
        UserDefaults.standard.set(try? PropertyListEncoder().encode(bests),forKey:"runBests.v1")
    }
    /// After a run was deleted: what was learned from it goes too.
    func relearn() {
        // forgetting without learning again would lose everything
        guard !store.isTemporary, let runs = savedRuns else { return }
        UserDefaults.standard.set(true,forKey:Self.relearnKey)
        learn(runs,from:RiderProfile(since:agent.profile.learned.since))
    }
    /// Learns beside the screen, because a season takes seconds. Until then the old profile is used. Ended before, `relearnKey` or the
    /// runs that are still to be learned start it again.
    private func learn(_ runs: [Run], from profile: RiderProfile) {
        learning?.cancel()
        learning = Task { [weak self] in
            let new = await RunDigests.learned(profile,from:runs)
            guard !Task.isCancelled, let self else { return }
            self.learning = nil
            guard let new else { return }           // at the next start again
            self.agent.adopt(new)
            self.learnSavedRuns(beside:false)       // what was saved meanwhile
            self.keepProfile()
            UserDefaults.standard.removeObject(forKey:Self.relearnKey)
        }
    }
    private func keepProfile() {
        profileRuns = agent.profile.runs
        if let data = try? agent.profile.encoded() { UserDefaults.standard.set(data,forKey:Self.profileKey) }
    }
    private func loadProfile() {
        let d = UserDefaults.standard
        if let data = d.data(forKey:Self.profileKey) {
            // a damaged profile starts again from now, because the time of the last reset is lost with it
            agent = AdaptiveCoachAgent(profile:(try? RiderProfile.decode(data)) ?? RiderProfile(since:Date()))
        } else {
            let old = d.data(forKey:Self.oldProfileKey)
            guard let runs = savedRuns else { return }           // the old profile stays for the next start
            let saved = runs.filter { $0.summary.phone == nil }.map(\.mark)
            agent = AdaptiveCoachAgent(profile:.successor(oldRuns:old.map { RiderProfile.oldRuns($0) ?? 0 },saved:saved,now:Date()))
        }
        guard !store.isTemporary else { return }        // made without the saved runs, it must not replace anything
        if d.bool(forKey:Self.relearnKey) { relearn() } else { learnSavedRuns() }
        keepProfile()
    }
    /// Saved runs the profile does not know yet, for example after a crash or a recovery. Many of them are learned `beside` the screen.
    private func learnSavedRuns(beside: Bool = true) {
        guard !store.isTemporary, learning == nil else { return }
        let runs = (savedRuns ?? []).map { ($0,$0.mark) }.sorted { $0.1.start < $1.1.start }
        let marks = agent.profile.learned.pending(runs.map(\.1)), pending = runs.filter { marks.contains($0.1) }.map(\.0)
        guard !pending.isEmpty else { return }
        if beside, pending.count > 5 { learn(pending,from:agent.profile); return }
        var profile = agent.profile
        for run in pending { RunDigests.learn(run,into:&profile) }
        agent.adopt(profile)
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
            if muted { offer.clear() }
            UserDefaults.standard.set(muted, forKey: "muted")
        }
    }
    var userName: String {
        didSet { UserDefaults.standard.set(userName, forKey: "name"); voice.riderName = userName }
    }

    var mapNotice = ""
    var importing = false
    /// One map file, or the files of a ski pack together with its alto_pack.json.
    func installMap(_ urls:[URL]) {
        guard !active,!importing,!urls.isEmpty else { return }
        guard urls.count == 1 || urls.contains(where: { $0.lastPathComponent == MapPack.manifest }) else {
            mapNotice = "Choose one map file at a time, or select the whole ski pack including alto_pack.json."
            return
        }
        importing = true
        Task {
            defer { importing = false }
            do {
                let folder = MapStyleLoader.downloads
                let result = try await Task.detached(priority:.utility) { () throws -> (lines: PisteIndex?, message: String) in
                    let access = urls.map { $0.startAccessingSecurityScopedResource() }
                    defer { for (url, open) in zip(urls, access) where open { url.stopAccessingSecurityScopedResource() } }
                    // the same readers that load the files later
                    func lines(_ url: URL) throws -> PisteIndex {
                        let map = try PisteIndex(json:Data(contentsOf:url))
                        guard map.counts.runs > 0 else { throw CocoaError(.fileReadCorruptFile) }
                        return map
                    }
                    if urls.contains(where: { $0.lastPathComponent == MapPack.manifest }) {
                        var map: PisteIndex?
                        let pack = try MapPack.install(urls, in: folder) { copy in
                            switch copy.lastPathComponent {
                            case "ski_lines_at.json": map = try lines(copy)
                            case "ski_index_at.json": _ = try PisteDirectory(json:Data(contentsOf:copy))
                            default: _ = try PMTilesFile(contentsOf:copy, role:copy.lastPathComponent)
                            }
                        }
                        return (map, "Ski data \(pack.revision) installed")
                    }
                    var done: [String] = [], map: PisteIndex?
                    for url in urls {
                        let name = url.lastPathComponent
                        let limits = ["ski_lines_alps.json": 32_000_000, "ski_alps.pmtiles": 300_000_000,
                                      "at_base.pmtiles": 800_000_000, "contours_at.pmtiles": 300_000_000]
                        guard let limit = limits[name] else { throw CocoaError(.fileReadUnknown) }
                        let read = try MapImport.install(url, as:folder.appendingPathComponent(name), limit:limit) { copy -> PisteIndex? in
                            if name.hasSuffix("json") { return try lines(copy) }
                            _ = try PMTilesFile(contentsOf:copy, role:name); return nil
                        }
                        // a single ski file must not stay hidden behind an older pack
                        if name.hasPrefix("ski_") { MapPack.deactivate(in: folder) }
                        map = read ?? map
                        done.append(name)
                    }
                    return (map, "Installed: " + done.joined(separator: ", "))
                }.value
                if let map = result.lines { ski.useAlps(map) }
                maps.refreshImported()
                mapNotice = result.message
            } catch { mapNotice = "Import failed. Files that were installed before are unchanged. Choose at_base.pmtiles, contours_at.pmtiles or the ski pack with its alto_pack.json." }
        }
    }
    let store = MosStore()
    let maps = MapDownloader(baseURL:nil)
    @ObservationIgnored private let voice: MosVoice
    @ObservationIgnored private let ski = SkiSession()
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private let userID: UUID

    /// `settings`: what became of those from another iPhone, see `SettingsTransfer.Waiting`.
    init(settings: SettingsTransfer.Waiting.Outcome = .done) {
        settingsProblem = settings.message
        settingsWait = settings == .again
        MosClock.prepare()
        let d = UserDefaults.standard
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        voice = MosVoice(folder: resources.appendingPathComponent("Voice"))
        muted = d.bool(forKey: "muted")
        source = SourceChoice(preferred: d.bool(forKey: "skiBootSensors") ? .bootSensors : .iPhone)
        userName = d.string(forKey: "name") ?? "Ich"
        userID = d.string(forKey: "userID").flatMap(UUID.init(uuidString:)) ?? UUID()
        memory = CoachMemory()
        d.set(userID.uuidString, forKey: "userID")
        memory = store.memory()
        coachProblem = store.isTemporary ? nil : store.storedMemory.problem
        focus = memory.plan.focus
        crew = d.data(forKey: "crew").flatMap { try? CrewEntry.decode($0) } ?? []
        voice.clock = { MosClock.now }
        voice.muted = muted
        voice.riderName = userName
        voice.enter(.stopped)
        voice.onSpoken = { [weak self] text, advice in
            guard let self else { return }
            self.offer.begin(text,drill:self.usesPhone ? nil : self.review?.drill)
            self.remember(text,advice:advice)
        }
        // no tone and no question over the speaker because the headphones are gone
        voice.onAudioReset = { [weak self] in self?.audioReset() }
        voice.onHeadphonesLost = { [weak self] in self?.assistant.finish(cancel:true) }
        voice.onPhoneInterrupted = { [weak self] in self?.resetPhoneFeedback() }
        voice.onSpokenEnd = { [weak self] complete in self?.offer.end(completed:complete); self?.tipLog.end(completed:complete); self?.sentences += 1 }
        voice.onMarker = { [weak self] in self?.markRun() }
        voice.onMode = { [weak self] in self?.nextMode() }
        voice.onMuteToggle = { [weak self] in guard let self else { return }
            // a finished recording leaves an old state behind, and then nobody skis
            let riding = self.active && !self.paused && (self.live.state == .run || !self.currentPhase.resting)
            switch HeadsetPress(riding:riding,muted:self.muted,offered:self.offered != nil) {
            case .mute: self.muted = true
            case .unmute: self.muted = false
            case .accept: self.acceptDrill()
            case .listen: self.listen()
            } }
        ski.onPhoneTurn = { [weak self] turn, state in self?.phoneTurn(turn, state) }
        ski.onPhoneWithdrawal = { [weak self] _ in self?.resetPhoneFeedback() }
        ski.onLive = { [weak self] l, p in self?.show(l, p) }
        ski.onSay = { [weak self] cues in self?.say(cues) }
        ski.onCoach = { [weak self] cue, moment in self?.say([cue],live:moment) }
        ski.onLift = { [weak self] result in self?.saveLift(result) }
        ski.onRun = { [weak self] r in self?.counted.clear(); self?.save(r) }
        ski.onFocus = { [weak self] f in self?.focus = f }
        ski.onProblem = { [weak self] p in self?.deviceProblem = p }
        ski.onJournal = { [weak self] ok in if ok { self?.storage.solved(.journal); self?.unsaved = [] } else { self?.storage.report(.journal) } }
        ski.onEnd = { [weak self] c, r in self?.ended = (c, r) }
        ski.onSensorProblem = { [weak self] p in
            #if DEBUG
            if self?.staged == true { return }      // the simulator has no Bluetooth
            #endif
            self?.sensorProblem = p
        }
        ski.onInfo = { [weak self] side, info in self?.update(side, info) }
        ski.onFound = { [weak self] side, found in self?.foundSensors[side] = found }
        // Snapshot all three values before any observable setter can write defaults.
        let savedSensitivity = d.object(forKey: "iceSensitivity") as? Double ?? 1
        let savedOffset = d.double(forKey: "edgeOffset")
        let savedFocus = CoachingFocus(rawValue: d.string(forKey: "bootFocus") ?? "") ?? .automatic
        coaching = savedFocus
        sensitivity = clamp(savedSensitivity, 0.6, 1.4)
        edgeOffset = clamp(savedOffset, -4, 4)
        ping = d.bool(forKey: "carvePing")
        restoreSettings()
        loadWindow()
        if store.isTemporary { storage.report(.database) } else if !recover() { storage.report(.recovery) }
        ski.onSideCheck = { [weak self] value in
            self?.sideResult = value
            if value == SideCheck.swapped.title { self?.voice.play(.sidesMismatch) }
        }
        ski.onCommit = { [weak self] ok in self?.completeJournal(ok) }
        ski.onReady = { [weak self] in
            guard let self else { return }
            self.lastCue = "Both sensors ready. Recording your ski day."
            // indoors there is no speed and so no speech, then it waits for the first measured standstill
            if self.mode != .track, !self.voice.play(.sensorBothReady), !self.voicePhase(self.live).resting { self.afterRun.append(.sensorBothReady) }
        }
        ski.onLocationProblem = { [weak self] p in self?.locationProblem = p }
        ski.onGPS = { [weak self] ok, measured in
            if !ok, let self, self.recordsWithPhone && self.active && self.gpsOK {
                self.resetPhoneFeedback()
                self.voice.enter(.uncertain)
            }
            self?.gpsOK = ok
            if ok { self?.gpsGoodAt = measured ?? MosClock.now }
        }
        ski.onSkew = { [weak self] value in self?.skew = value }
        loadProfile()
        creditTransfer()
        ski.onBootTurn = { [weak self] turn in self?.evaluate(turn) }
        ski.onTurnsWithdrawn = { [weak self] time in self?.withdraw(from:time) }
        ski.onPing = { [weak self] moment in
            guard let self, self.ping, self.active, self.mode == .pro, self.liveAudio, !self.assistant.listening else { return }
            self.voice.markApex(moment)
        }
        ski.sensors.onRefused = { [weak self] _, command in
            guard command == .sleep else { return }
            Task { @MainActor in self?.lastCue = Self.staysAwake }
        }
        updateCoaching()
        ski.sensors.activate()
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.waitsForDisk { self.ski.retryJournal() }
                    self.repairStorage()
                    if self.crewWaits { self.updateCrew() }
                    if self.awardsWait { self.updateAwards() }
                }
            }
        }
    }

    // MARK: session

    /// Whatever is recorded after "Delete all Alto data" would be deleted at the next start.
    func toggleSession() {
        if active { stop(); return }
        guard startWaits == nil, !DataErasure().isRequested else { return }
        switch source.start(connected: connectedSensors) {
        case .record(let source): start(source)
        case .ask: asksForSource = true
        }
    }
    /// The rider's answer to `asksForSource`. Only this session uses the iPhone, the choice for the next one stays.
    func recordOnceWithPhone() {
        asksForSource = false
        guard !active, startWaits == nil, !DataErasure().isRequested else { return }
        start(.iPhone)
    }

    /// The rider's answer to `asksToSecure`. If the database works again by now, it is a normal recording.
    func recordSecured() {
        guard let chosen = asksToSecure else { return }
        asksToSecure = nil
        guard !active, startWaits == nil, !DataErasure().isRequested else { return }
        start(chosen,secured:true)
    }
    /// The running recording goes into the journal only.
    var isSecuredOnly: Bool { storage.isSecuredOnly }

    private func start(_ chosen: RecordingSource, secured: Bool = false) {
        asksForSource = false
        asksToSecure = nil
        let now = Date()
        guard let begun = beginStorage(phone:chosen == .iPhone,at:now,secured:secured) else {
            feedbackMotor.tap()
            if !secured, storage.maySecure { asksToSecure = chosen }
            return
        }
        guard source.begin(chosen) else { if let s = begun.session { store.finish(s,at:now) }; storage.endSecured(); return }
        recordedLifts = 0
        journalOnly = []; unsaved = []; journalTaken = false; closed = nil
        recordsWithPhone = chosen == .iPhone
        switchPhoneAudio(recordsWithPhone)
        phonePractice = PhonePractice()
        phoneBrief = nil
        phoneLast = nil
        voice.phoneSession = recordsWithPhone
        voice.newSession()
        voice.enter(.uncertain)         // START is no proof of a standstill, the first measurement decides
        stoppedPhase = .uncertain
        rideCoach = RideCoach(); afterRun = []
        turnOrder = TurnOrder(); counted.clear(); lastRun = nil
        streak.newClock(); context = TrainingContext(); counter = RunCounter(); milestones.expire()
        if mode != .track && !recordsWithPhone {
            let hour = Calendar.current.component(.hour,from: Date())
            // the morning lines talk about setting up the boots
            // it waits for the first measured standstill, because until then nobody knows whether the rider moves
            if hour >= 14 { afterRun = [.greetingAfternoon] }
            else if hour >= 11 { afterRun = [.greetingMidday] }
            else if !recordsWithPhone { afterRun = [.greetingMorning] }
        }
        sideResult = ""
        beat = BeatSession(); challenge = Consistency()
        absent = [:]; gpsSince = nil; gpsOK = false; pendingBrief = nil
        lastMedia = -1
        latestTurn = nil
        feedbackMotor.tap()
        active = true
        curtainSince = nil
        if focusOnly { drawCurtain() }
        deviceProblem = nil
        if !store.isRebuilt { notice = nil }        // otherwise some runs are still missing
        report = nil
        ended = nil
        started = now
        paused = false; pausedAt = nil; pausedSeconds = 0
        track = []
        rolls = []
        session = begun.session
        // in the pocket the screen has to switch off, otherwise the leg presses buttons
        UIApplication.shared.isIdleTimerDisabled = false
        if useRemote { voice.enableRemoteCommands() }
        if store.storedMemory == .inaccessible { readMemory() }
        ski.start(memory: memory, phone: recordsWithPhone, journal: begun.journal)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "skiDemo") {
            // a test that taps STOP itself needs longer on a slow Mac
            let seconds = UserDefaults.standard.double(forKey: "skiDemoSeconds")
            playDemo(still: false, seconds: seconds > 0 ? seconds : 50)
        }
        if UserDefaults.standard.bool(forKey: "skiStill") { playDemo(still: true, seconds: 12) }
        #endif
    }

    #if DEBUG
    /// States of a recording with boot sensors, only for the numbered review screens.
    enum StagedRecording {
        case measured, stale, crooked, sensorLost, noSpeed, lift
    }
    @ObservationIgnored private var staged = false

    /// Shows a recording that stands still. Nothing is recorded, saved or spoken. The values come from a stored review run,
    /// without one everything stays unknown. Call it on the main actor instead of `toggleSession()`.
    func stage(_ state: StagedRecording, from run: Run?) {
        guard !active else { return }
        staged = true
        deviceProblem = nil; locationProblem = nil; notice = nil; sensorProblem = nil; report = nil
        for side in Side.allCases {
            var info = SensorInfo()
            info.connected = state != .sensorLost || side == .left
            info.battery = side == .left ? 82 : 76
            sensors[side] = info
        }
        let turns = (run?.turns ?? []).sorted { $0.start < $1.start }.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.metricsData) }
        let last = turns.last { $0.reliable == true }
        let points = run?.track ?? []
        var l = LiveState()
        l.t = max(1, points.last?.t ?? 1)
        l.state = state == .lift ? .lift : .run
        l.stale = state == .stale || state == .sensorLost || last == nil
        l.mountDoubt = state == .crooked
        l.knownSpeed = state == .noSpeed ? nil : state == .lift ? 4 : last?.knownSpeed
        l.speed = l.knownSpeed ?? 0
        if let last {
            let sign = last.isRight ? 1.0 : -1.0
            l.edgeLeft = last.isRight ? last.maxEdge : last.maxEdgeInside
            l.edgeRight = last.isRight ? last.maxEdgeInside : last.maxEdge
            l.signedLeft = sign * l.edgeLeft
            l.signedRight = sign * l.edgeRight
            l.roll = (l.signedLeft + l.signedRight) / 2
            l.g = last.gPeak
            // crooked sensors are not rated until they are calibrated again
            l.quality = state == .crooked ? nil : last.quality
            l.prediction = last.prediction
        }
        if let s = run?.summary {
            l.turns = turns.count; l.turnsTotal = turns.count
            l.msi = state == .crooked ? nil : s.msi
            l.topSpeed = s.topSpeed; l.distance = s.distance; l.descent = s.descent
        }
        rolls = turns.suffix(6).flatMap { turn in
            (0..<20).map { (turn.isRight ? 1 : -1) * turn.maxEdge * sin(Double.pi * Double($0) / 20) }
        }
        track = points.filter { $0.lat.isFinite && $0.lon.isFinite }
        latestTurn = state == .lift ? nil : last
        gpsOK = state != .noSpeed
        recordsWithPhone = false
        guard source.begin(.bootSensors) else { return }
        started = Date().addingTimeInterval(-l.t.truncatingRemainder(dividingBy: 3600))
        live = l
        active = true
    }

    /// Made-up tips of today for a review screen, in the journal of the debug build only.
    func reviewTips() {
        for (text, style) in [("Match the edging of both boots through the turn.", Discipline.short),
                              ("Start the next turn earlier and let the edges build.", .carving),
                              ("Finish the turn across the slope before you change edges.", .carving)] {
            tipLog.begin(Tip(text: text, time: Date(), discipline: style), advice: true)
        }
    }

    /// The card of the last run as after STOP, from a stored review run.
    func reviewRecap(from run: Run?) {
        guard let summary = run?.summary else { return }
        lastRun = (LastRunScore(run: run?.number ?? 1, summary: summary), summary, nil)
    }

    /// Screenshots of the simulator workflow: a calculated run that ends by itself.
    private func playDemo(still: Bool, seconds: Double) {
        ski.playDemo(still: still)
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if active { stop() }
            guard still else { return }
            // long enough for a UI test on a slow Mac to tap "Discard" first
            try? await Task.sleep(for: .seconds(60))
            saveWhole()
        }
    }
    #endif

    /// What was last measured when STOP was tapped, see `VoicePhase.afterStop`.
    @ObservationIgnored private var stoppedPhase = VoicePhase.uncertain
    @ObservationIgnored private var liveAt: Date?

    private func stop() {
        stoppedPhase = .afterStop(liveAt == nil ? nil : live, age: -(liveAt ?? Date()).timeIntervalSinceNow)
        music = 0
        assistant.finish(cancel: true)
        voice.stop()
        voice.enter(stoppedPhase)
        phoneBrief = nil
        voice.phoneSession = false
        active = false
        source.end()
        switchPhoneAudio(prefersPhone)
        started = nil
        paused = false; pausedAt = nil; pausedSeconds = 0
        feedbackMotor.tap()
        if useRemote { voice.disableRemoteCommands() }
        ski.stop()      // may still deliver the last run
        // the last run arrives through the engine queue, so close the session behind it
        ski.queue.async {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.closeRecording() } }
        }
        closing = session
        session = nil
        isClosing = true
    }
    @ObservationIgnored private var closing: Session?
    /// The last recording, once STOP is through and its runs are in the database.
    struct Closed: Equatable {
        private let id = UUID()
        let runs: Set<UUID>
        init(runs: Set<UUID>) { self.runs = runs }
    }
    /// nil from START on, and if the runs are not in the database yet. The iPhone mode has its report instead.
    private(set) var closed: Closed?
    /// For the pause: the best Alto:IQ among the stored runs of this recording, in the style skied last. nil without one.
    var pauseBest: (score: Int, style: TurnStyle?)? {
        let runs = (session?.runs ?? []).sorted { $0.start < $1.start }.map(\.summary).filter(\.countsInTotals)
        guard let best = runs.comparableScores.max() else { return nil }
        return (best, runs.last { $0.altoIQ != nil }?.score?.style)
    }
    private func close(_ runs: Set<UUID>) { if ended == nil { closed = Closed(runs: runs) } }
    /// Between STOP and the last run. Nothing may start or read the journal.
    private var isClosing = false
    /// Runs of the recording that the database did not take. The journal has them, or `unsaved`.
    @ObservationIgnored private var journalOnly = [(id: UUID, summary: RunSummary)]()
    @ObservationIgnored private var recordedLifts = 0
    private func saveLift(_ result: SkiSession.RunResult) {
        let f = result.run, summary = f.summary
        guard summary.phone?.isLift == true, !summary.countsInTotals else { return }
        recordedLifts += 1
        if storage.isSecuredOnly { missed(result); return }
        guard let s = closing ?? session,
              store.add(f, number: 0, start: MosClock.date(summary.start), end: MosClock.date(summary.end),
                        to: s, id: result.id, zone: recordingZone) else {
            storage.report(.recovery)
            missed(result)
            return
        }
    }

    private func missed(_ r: SkiSession.RunResult) {
        journalOnly.append((r.id,r.run.summary))
        if !storage.keepsJournal { unsaved.append(.init(epoch:MosClock.date(0),run:r.run,id:r.id,zone:recordingZone)) }
    }
    private func finishSecured() {
        isClosing = false
        guard storage.isSecuredOnly else { return }
        storage.endSecured()
        milestones.expire()
        // perhaps the database opens by now, or it has taken the runs because the journal could not
        let saved = repairStorage() || isStored(journalOnly.map(\.id))
        let runs = journalOnly.map(\.summary).filter(\.countsInTotals)
        if saved, !journalOnly.isEmpty { lastCue = "Ski day saved. Find your runs under Activity." }
        if saved { close(Set(journalOnly.map(\.id))) }
        if !saved, !journalOnly.isEmpty { lastCue = "Ski day secured. Alto adds it to your runs as soon as the database opens again." }
        showReport(start:journalOnly.map(\.summary).first.map { MosClock.date($0.start) } ?? Date(),
                   totals:(runs.count,runs.map(\.turnCount).reduce(0,+),runs.map(\.descent).reduce(0,+),runs.map(\.topSpeed).max() ?? 0),secured:!saved)
    }
    private func isStored(_ ids: [UUID]) -> Bool {
        guard !ids.isEmpty, !store.isTemporary, let runs = try? store.context.fetch(FetchDescriptor<Run>()) else { return false }
        return Set(ids).isSubset(of: runs.compactMap(\.mark.id))
    }
    private func finish(_ s: Session) {
        let stored = Set(s.runs.compactMap(\.mark.id)), late = journalOnly.filter { !stored.contains($0.id) }.map(\.summary)
        let runs = (s.runs.map(\.summary) + late).filter(\.countsInTotals), start = s.start
        let totals = (runs.count, runs.map(\.turnCount).reduce(0, +), runs.map(\.descent).reduce(0, +), runs.map(\.topSpeed).max() ?? 0)
        // the store deletes a session without runs, it must not be read after that
        let hasRuns = !s.runs.isEmpty
        store.finish(s, at: Date())
        if hasRuns { HealthExport.finish(s) }
        closing = nil
        isClosing = false
        milestones.expire()
        // a run that the database did not take during the day: perhaps it does now
        let saved = late.isEmpty || repairStorage()
        close(stored.union(saved ? journalOnly.map(\.id) : []))
        showReport(start: start, totals: totals, secured: !saved)
    }
    private func showReport(start: Date, totals: (Int, Int, Double, Double), secured: Bool) {
        guard let (check, whole) = ended else { return }
        let lifts = recordedLifts
        Task {
            // the STOP dialog has to be gone before the next sheet can appear
            try? await Task.sleep(for: .milliseconds(700))
            ended = nil
            report = Report(start: start, runs: totals.0, turns: totals.1, descent: totals.2, topSpeed: totals.3, lifts: lifts, check: check, whole: lifts == 0 ? whole : nil, secured: secured)
        }
    }

    /// Keeps the session of the report although no descent was recognised.
    func saveWhole() {
        guard let r = report, r.runs == 0, let f = r.whole else { return }
        let id = UUID()
        guard store.keep(f, id: id, start: MosClock.date(f.summary.start), end: MosClock.date(f.summary.end), sessionStart: r.start, zone: recordingZone)
                || r.secured && secure(f, id: id) else {
            report?.failure = "The recording could not be saved. Free some storage and try again."
            return
        }
        report = nil
    }

    /// Writes a run into the journal, from where it reaches the database later.
    private func secure(_ f: FinishedRun, id: UUID) -> Bool {
        do {
            let journal = try RunJournal(rebuilding: store.isRebuilt)
            try journal.begin(epoch: MosClock.date(0), phone: f.summary.phone != nil, zone: recordingZone)
            try journal.flush(run: f, epoch: MosClock.date(0), id: id)
            storage.report(.recovery)
            return true
        } catch { return false }
    }

    /// The rider says whether a descent without recognised turns was a ski run, nil takes the answer back.
    /// false: not saved, nothing has changed.
    @discardableResult func setConfirmed(_ confirmed: Bool?, for run: Run) -> Bool {
        guard !isTransferring, store.setConfirmed(confirmed, for: run) else { return false }
        updateCrew()
        updateAwards()
        return true
    }

    func revisePhone(_ run: Run, from before: Data, to data: Data) -> Bool {
        guard !active, !isSaving, !isTransferring, !store.timelineNeedsRecovery else { return false }
        guard store.revisePhone(run, from:before, to:data) else {
            if store.timelineNeedsRecovery { notice = "Timeline recovery pending. Reopen Alto before making further changes." }
            return false
        }
        updateCrew()
        updateAwards()
        return true
    }

    func recalibrate() { ski.recalibrate() }
    func blink(_ side: Side) { ski.sensors.send(.blink, to: side) }
    func sleep(_ side: Side) {
        guard !active, !isClosing else { lastCue = Self.staysAwake; return }
        ski.sensors.send(.sleep, to: side)
    }
    /// Pairing, mounting and battery state of this side, for a replacement. Stored runs stay. Not during a recording or its pause.
    /// Right after STOP it waits on the engine queue until the last run is closed.
    func forgetSensor(_ side: Side) {
        guard !active else { return }
        ski.forget(side) { [weak self] done in
            guard let self, done else { return }
            batteryWatch.forget(side)
            lowBattery.remove(side)
            store.forgetSensor(side)
            sideResult = ""
            pairings[side] = SensorPairing().state(side)
        }
    }
    func pairSensor(_ found: SensorPairing.Candidate, as side: Side) { ski.sensors.choose(found.id, for: side) }
    private static let staysAwake = "The sensors stay awake while a recording runs."
    /// While recording, the test also plays at an unknown speed, for example indoors, but not in a run, on a lift or in motion.
    /// A tap on the screen while nothing is recorded. After a STOP without a measured standstill the voice is still silent.
    private func restVoice() { if !active { voice.enter(.stopped) } }
    var canTestVoice: Bool { mode != .track && (!active || RideMoment(live, turn: nil).allowsVoiceTest) }
    func testVoice() {
        restVoice()
        guard canTestVoice else {
            lastCue = mode == .track ? "The voice is off in this mode." : "The voice test does not play during a run, on the lift or while you move."
            return
        }
        voice.test()
    }

    // MARK: callbacks

    private func show(_ l: LiveState, _ p: TrackPoint?) {
        if active, recordsWithPhone {
            if l.state == .run && live.state != .run { phoneBrief = nil; phoneLast = nil }
            if live.state != l.state || l.stale && !live.stale {
                phonePractice.interrupt(at: l.t)
            }
        }
        if live.state == .run && l.state != .run {
            evenChain = 0
            flowCoach.interrupt(); streak.interrupt()
            if mode == .monitor || mode == .active { voice.stop() }
        }
        if l.state == .run && live.state != .run && counter.moving(turns:l.turns) {
            latestTurn = nil        // tips and the dial belong to the current run
            rideCoach.runStarted(); afterRun = []
            lastRun = nil; runHadDoubt = false; practised.newRun(); streak.interrupt(); context = TrainingContext()
            pendingBrief = nil; pendingReviewID = nil; offer.clear(); focusTarget.restart(); flowCoach.restart(); evenChain = 0
            if challenge.isOver { challenge = Consistency() }
            if beat.phase == .summary { beat = BeatSession() }
        }
        if active, !l.stale, l.turnsTotal > live.turnsTotal, l.turnsTotal.isMultiple(of:10) { feedbackMotor.tap() }
        if active && useRemote && l.t-lastMedia >= 1 {
            lastMedia = l.t
            showMedia(l)
        }
        if live.state == .lift && l.state != .lift { latestTurn = nil }
        let boarding = active && l.state == .lift && live.state != .lift
        live = l
        guard active else { return }
        if l.state == .run && l.mountDoubt { runHadDoubt = true }
        liveAt = Date()
        if recordsWithPhone && (paused || l.stale || !hasFreshPhoneGPS(at: MosClock.now)) {
            voice.enter(.uncertain)
        } else {
            voice.follow(RideMoment(l, turn: latestTurn))
        }
        if boarding && !recordsWithPhone && pendingBrief == nil && mode != .track && !assistant.listening {
            if !voice.play(.liftStarted), liveAudio, let turn = latestTurn, Date().timeIntervalSince(lastSpeech) >= 90, let tip = contextualTip(turn) {
                lastSpeech = Date()
                voice.say([tip])
            }
        }
        if assistant.armed && (pendingBrief != nil || voice.speaking) { assistant.finish(cancel:true) }
        feedback(l)
        let phoneReady = !recordsWithPhone || (!paused && !l.stale && hasFreshPhoneGPS(at: MosClock.now))
        let eligible = phoneReady && wakeEnabled && !muted && !voice.waitsForHeadphones && mode != .track && !voice.speaking && pendingBrief == nil &&
            l.knownSpeed != nil && Wake.allowed(speed:l.knownSpeed,lift:l.state == .lift,wind:false)
        assistant.update(eligible) { [weak self] in self?.handlePhrase($0) }
        if !l.stale { rolls.append(l.roll) }
        if rolls.count > 120 { rolls.removeFirst(rolls.count - 120) }
        if let p, l.state != .pause, track.last.map({ $0.lat != p.lat || $0.lon != p.lon }) ?? true { track.append(p) }
    }

    /// The line on the lock screen.
    private func showMedia(_ l: LiveState) {
        guard active && useRemote else { return }
        if recordsWithPhone {
            voice.media(title:"iPhone · \(l.turnsTotal) turns", mode:mode == .track ? "Track" : phoneExercise.title)
            return
        }
        let score = hidesScores ? "Recording" : "\(ScoreName.title) " + (l.score.map { String($0.value) } ?? "–")
        let angle = recordsWithPhone ? "iPhone" : l.stale ? "L –  R –" : "L \(Show.int(l.edgeLeft))°  R \(Show.int(l.edgeRight))°"
        voice.media(title:"\(score)  ·  \(angle)", mode:mode.rawValue)
    }

    private func say(_ cues: [Cue], live moment: LiveMoment? = nil) {
        guard mode != .track, !assistant.listening else { return }
        guard !recordsWithPhone else { return } // phone practice owns the live and lift messages
        for cue in cues {
            // the battery has its own warnings, see `announceBattery`
            guard cue.id != "battery", let event = VoiceEvent(cue, phone: recordsWithPhone) else { continue }
            if (event == .rideRhythm || event == .praiseRhythm) && !liveAudio { continue }
            voice.play(event,live:moment)       // phase, cooldown and choice of the recording are decided there
        }
    }

    /// Played back test data must not count for records and milestones.
    private var isDemo: Bool {
        #if DEBUG
        return staged || UserDefaults.standard.bool(forKey: "skiDemo") || UserDefaults.standard.bool(forKey: "skiStill")
        #else
        return false
        #endif
    }

    /// The run is in the journal only. It gets no score, no best value and no tip before `recover` has brought it into the database.
    private func secured(_ r: SkiSession.RunResult) {
        missed(r)
        counter.closed(as:r.number)
        lastRun = nil
        pendingBrief = nil; pendingReviewID = nil
        voice.stopBeat()
        if mode == .beat { beat.finish() }
        guard r.run.summary.phone == nil else { return }
        review = nil
        lastCue = storage.keepsJournal ? "Run secured. It is rated once the database opens again." : ""
    }

    // MARK: another iPhone

    private(set) var isTransferring = false
    /// Settings from another iPhone are used from the next start on. What is recorded until then would mix with them.
    private(set) var settingsWait: Bool
    /// Why nothing can be handed out or taken over now, nil if it can.
    var transferWaits: String? {
        if active { return "Not possible while recording." }
        if let startWaits { return startWaits }
        return store.isTemporary || store.isRebuilt || restoringRuns ? "Not possible until the database works again." : nil
    }
    /// `missing`: what the file does not have although the rider expects it, empty if it is complete.
    func backup() async throws -> (file: URL, missing: String) {
        let whole = repairStorage()
        isTransferring = true
        defer { isTransferring = false }
        let made = try await store.backup()
        return (made.file,((whole ? [] : [Self.onlyInJournal]) + made.missing).joined(separator:" "))
    }
    /// The list of runs. `missing` as in `backup`.
    func exportRuns() throws -> (file: URL, missing: String) {
        let whole = active || isTransferring ? storage.isSound : repairStorage()
        return (try store.export(),whole ? "" : Self.onlyInJournal)
    }
    private static let onlyInJournal = "A run may still be only in the journal and missing here. Share “Export journal” as well, or try again later."
    /// Returns what has happened, for the rider.
    func take(_ transfer: DataTransfer, progress: (Int) -> Void) async throws -> String {
        isTransferring = true
        defer { isTransferring = false }
        // the runs that are in the database count, also if the rest did not work
        defer {
            learnSavedRuns(); keepProfile()
            readMemory()
            updateCrew(); updateAwards()
        }
        TransferCredit().add(try store.missing(transfer))
        let taken = try await store.take(transfer,progress:progress)
        creditTransfer()
        if taken.completed > 0 { relearn() }
        settingsWait = taken.restart
        var said = [taken.added.isEmpty ? taken.deleted > 0 || !taken.unclear.isEmpty ? "No run added." : "All runs were already here." : "\(taken.added.count) \(taken.added.count == 1 ? "run" : "runs") added."]
        if taken.completed > 0 { said.append("\(taken.completed) \(taken.completed == 1 ? "run was" : "runs were") completed.") }
        if taken.deleted > 0 { said.append("\(taken.deleted) \(taken.deleted == 1 ? "run stays" : "runs stay") deleted.") }
        if let left = UnclearRuns.text(taken.unclear,betterThanHere:taken.betterThanHere,was:true) { said.append(left) }
        return (said + taken.problems).joined(separator:" ")
    }

    /// Best values and marks for a run that has reached the database only now. Silent: it was skied earlier. The chosen style of that
    /// time is not known, so only what the turns show counts.
    /// Only once all answers are here: a rejected run is no best value. After a transfer that has stopped at the next one, or at the next start.
    private func creditTransfer() {
        let waiting = TransferCredit()
        guard waiting.isWaiting, !store.isTemporary, let runs = savedRuns else { return }
        let all = runs.map { ($0,$0.mark) }.sorted { $0.1.start < $1.1.start }, open = waiting.among(all.map(\.1))
        credit(all.filter { open.contains($0.1) }.map { ($0.0.summary,$0.1.id) })
        waiting.done()
    }
    private func credit(_ entry: RunJournal.Entry) { if let id = entry.id { credit([(entry.run.summary,id)]) } }
    /// Written down once for all of them.
    private func credit(_ runs: [(summary: RunSummary, id: UUID?)]) {
        let counted = runs.filter { $0.summary.phone == nil && $0.summary.countsInTotals && $0.summary.altoIQ != nil }
        guard !isDemo, !counted.isEmpty else { return }
        for (s,id) in counted {
            if let iq = s.altoIQ, let context = ScoreContext(s,conditions:nil) { _ = bests.record(iq,context) }
            if let id, let evidence = ScoreEvidence(s,id:id) { milestones.record(evidence,silent:true) }
        }
        UserDefaults.standard.set(try? PropertyListEncoder().encode(bests),forKey:"runBests.v1")
        UserDefaults.standard.set(try? PropertyListEncoder().encode(milestones),forKey:"milestones.v1")
    }

    private func save(_ r: SkiSession.RunResult) {
        if storage.isSecuredOnly { secured(r); return }
        guard let s = closing ?? session else { return }
        counter.closed(as:r.number)
        var run = r.run
        let reference = run.summary.phone == nil && run.summary.hasGap != true ? RunReference(run.turns,restart:mode == .restart) : nil
        var brief: String
        if let reference {
            let key = mode.rawValue + "." + reference.context
            let d = UserDefaults.standard
            // a baseline holds only for scores that were made the same way
            run.summary.baselineIQ = run.summary.altoIQ.map { d.object(forKey:"base."+AltoScore.currentVersion+"."+key) as? Int ?? $0 }
        }
        let mark = RunMark(id:r.id,start:MosClock.date(run.summary.start),end:MosClock.date(run.summary.end))
        guard store.add(run,number:r.number,start:mark.start,end:mark.end,to:s,id:r.id,zone:recordingZone) else {
            storage.report(.recovery); missed(r); return
        }
        // the coach only remembers what is on disk. A run that is recovered later is learned then
        memory = r.memory
        let kept = store.save(memory:r.memory)
        coachProblem = kept ? nil : store.storedMemory.problem ?? "The coach could not save what it learned from the last run. The run itself is saved. Check the free storage."
        lastRun = (LastRunScore(run:counter.number,summary:run.summary),run.summary,practised.text)
        let silent = curtain.silences
        // counts the trophies of this run now, so that none of them is reported after the session
        if silent { updateAwards() }
        agent.learn(run.turns,of:run.summary,mark:mark,afternoon:Calendar.current.component(.hour,from:mark.start) >= 13)
        keepProfile()
        if let reference {
            let key = mode.rawValue + "." + reference.context
            if let base = run.summary.baselineIQ { UserDefaults.standard.set(base,forKey:"base."+AltoScore.currentVersion+"."+key) }
            UserDefaults.standard.set(try? PropertyListEncoder().encode(reference),forKey:key)
        }
        voice.stopBeat()
        if mode == .beat { beat.finish() }
        runHadGap = run.summary.hasGap == true
        if run.summary.phone == nil {
            if let iq = run.summary.altoIQ, let q = run.summary.scoredQuality {
                let valid = run.turns.filter { $0.reliable == true }
                var item = LiftReview(iq:iq, previous:nil,
                    left:valid.map { $0.isRight ? $0.maxEdge : $0.maxEdgeInside }.max(),
                    right:valid.map { $0.isRight ? $0.maxEdgeInside : $0.maxEdge }.max(),scores:q.axes)
                item.context = ScoreContext(run.summary,chosen:chosenStyle,conditions:reference?.context)
                item.analyze(valid,prior:review,chosen:mode == .active && focusMetric == nil ? axis : nil)
                // the Active Coach has a focus of its own, `metric` is the choice of the monitor
                if let shown = mode == .active ? focusMetric : metric, let value = shown.meanValue(valid) {
                    item.focusReading = shown.rawValue + " " + String(format:"%.1f",value) + shown.unit
                }
                let styles = valid.compactMap { Discipline($0,chosen:chosenStyle) }
                if styles.count >= 3, let style = Dictionary(grouping:styles,by:{ $0 }).first(where:{ $0.value.count > styles.count/2 })?.key {
                    item.terrain = style.rawValue
                }
                if !isDemo {
                    item.compare(with:&bests)
                    UserDefaults.standard.set(try? PropertyListEncoder().encode(bests),forKey:"runBests.v1")
                    if let evidence = ScoreEvidence(run.summary,id:r.id,chosen:chosenStyle) {
                        milestones.record(evidence,silent:silent)
                        UserDefaults.standard.set(try? PropertyListEncoder().encode(milestones),forKey:"milestones.v1")
                    }
                }
                item.peakKPH = run.summary.measuredTopSpeed.map { Int(($0*3.6).rounded()) }
                pendingReviewID = String(run.summary.start)
                review = item
                recommend(item,for:run.summary,id:r.id)
                UserDefaults.standard.set(try? PropertyListEncoder().encode(item),forKey:"liftReview")
                brief = item.parts(in:mode,hidingScore:silent).joined(separator:" ")
            } else {
                review = nil
                pendingReviewID = nil
                UserDefaults.standard.removeObject(forKey:"liftReview")
                brief = "Run saved. " + (recap?.text ?? "")
            }
            guard mode != .track else { updateCrew(); return }
            lastCue = brief
            if active {
                pendingBrief = brief
                if live.state != .run { feedback(live) }
            }
            else if stoppedPhase.resting, !liftOnly || stoppedPhase == .lift, Date().timeIntervalSince(lastBrief) >= 90 {
                if let id = pendingReviewID, let review { tell(review,id:id,since:s.start,phase:stoppedPhase) } else { announce(brief) }
                pendingReviewID = nil; lastBrief = Date()
                if !silent, let mark = milestones.announce(in:stoppedPhase) { announce(mark.spoken) }
            }
        }
        else {
            phoneLast = PhoneRunTiming(run.summary, turns: run.turns)
            phoneBrief = nil
            if active, !paused, !muted, mode != .track, let text = phoneLast?.debrief(phoneExercise) {
                phoneBrief = (text, run.summary.end)
            }
        }
        updateCrew()
    }

    private func update(_ side: Side, _ info: SensorInfo) {
        sensors[side] = info
        if asksForSource && connectedSensors == 2 { asksForSource = false }
        pairings[side] = SensorPairing().state(side)
        if let power = info.power { checkBattery(side, power) }
        if info.connected, let f = info.firmware, let b = info.battery { store.update(side: side, firmware: f, battery: b) }
    }

    // MARK: crew

    func updateCrew() {
        guard !store.isTemporary, !store.isRebuilt else { return }        // without all runs the own entry would lose its values
        guard let saved = savedRuns else { crewWaits = true; return }
        crewWaits = false
        let runs = saved.filter { $0.summary.countsInTotals }.sorted { $0.start < $1.start }
        let all = runs.map(\.summary), onRough = runs.filter(\.rough).map(\.summary)
        let best = all.comparableScores.max() ?? 0
        let edge = runs.filter { $0.turnCount >= 8 && $0.summary.rated }.map(\.medianEdge).max() ?? 0
        let moguls = onRough.comparableScores.max() ?? 0
        let me = CrewEntry(id: userID, name: userName, msi: best, edge: Int(edge.rounded()), moguls: moguls, updated: Date(),
                           msiGroup: all.comparableGroup, mogulsGroup: onRough.comparableGroup,
                           msiResults: CrewResult.comparable(runs.map { ($0.summary, $0.start) }),
                           mogulsResults: CrewResult.comparable(runs.filter(\.rough).map { ($0.summary, $0.start) }))
        crew = CrewEntry.merge(crew.filter { !isMe($0) }, [me])       // also after the clock was set back
        saveCrew()
    }

    func isMe(_ e: CrewEntry) -> Bool { e.id == userID }
    var crewRanking: CrewRanking { crewRanking(rough: false, in: .all) }
    func crewRanking(rough: Bool, in period: CrewPeriod, only: [CrewEntry]? = nil) -> CrewRanking {
        let now = Date()
        return CrewRanking(only ?? crew, me: userID, score: { $0.score(rough: rough, in: period, now: now) }, group: rough ? \.mogulsGroup : \.msiGroup)
    }

    /// Every call is a new snapshot, a file that was shared is never written again. nil while there is no own entry.
    func crewFile() throws -> URL? {
        guard let me = crew.first(where: isMe) else { return nil }
        return try ExportFiles.shared.write([("alto-friends", "json", CrewEntry.encode([me]))])[0]
    }

    /// Checks a file from a friend. The list only changes with `addFriends`.
    func readCrew(_ url: URL) throws -> CrewImport {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try CrewImport(CrewImport.read(url), into: crew, me: userID)
    }

    /// The rider has seen what is in the file and wants it.
    func addFriends(_ checked: CrewImport) {
        crew = checked.applied(to: crew)
        saveCrew()
    }

    func removeFromCrew(_ e: CrewEntry) {
        crew.removeAll { $0.id == e.id }
        saveCrew()
    }

    private func saveCrew() { UserDefaults.standard.set(try? CrewEntry.encode(crew), forKey: "crew") }
}

extension AppModel {
    private func answer(_ intent:Ask) {
        if usesPhone {
            guard phoneCanChoose else { return }
            switch intent {
            case .symmetry, .improvement, .edging, .streak, .best, .angle:
                announce("The iPhone coach measures turn timing."); return
            case .trainingOff: choosePhone(nil); return
            default: break
            }
        }
        let saved = savedRuns
        switch intent {
        case .edging, .beat, .musicOff, .streak: break
        default: if saved == nil { announce("I can't read your runs right now."); return }
        }
        let runs = (saved ?? []).filter { $0.summary.countsInTotals && (!usesPhone || $0.summary.phone != nil && $0.summary.phone?.manual != true) }.sorted { $0.start > $1.start }
        let cal = Calendar.current
        let today = runs.filter { cal.isDateInToday($0.shownStart) }
        let vertical = Int(today.reduce(0.0){ $0+$1.descent })
        // a finished run always goes down, so 0 means that no height was measured
        let heightKnown = today.isEmpty || vertical > 0
        let missing = "I need more recorded turns for that."
        let reply:String
        switch intent {
        case .improvement where hidesScores, .best where hidesScores, .streak where hidesScores: reply = ScoreCurtain.answer
        case .symmetry:
            let turns = runs.first?.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }
                .filter { $0.reliable == true }.sorted { $0.start > $1.start }.prefix(5)
            if let turns, turns.count == 5 {
                reply = "Edge similarity over your last five turns was \(Int(turns.reduce(0.0){$0+$1.edgeSimilarity}/5)) percent."
            } else { reply = missing }
        case .improvement:
            if let c = DayComparison(today:today.map(\.summary),before:runs.filter { cal.isDateInYesterday($0.shownStart) }.map(\.summary)) {
                reply = "Your best for \(c.style.lowercased()) today is \(c.now), compared with \(c.before) yesterday."
            } else { reply = "I need a score in the same style for both days." }
        case .remaining: reply = heightKnown ? "\(max(0,10000-vertical)) vertical meters to your ten thousand meter goal." : missing
        case .edging: mode = .active; focusMetric = nil; axis = .edging; reply = "Active Coach. Edging selected."
        case .beat: let next = BeatTrack.after(music); music = next.rawValue; reply = "\(next.title) is playing."
        case .musicOff:
            // the clicks of this mode are a beat too
            if mode == .beat { mode = .flow }
            music = 0; reply = "Music off."
        case .trainingOff:
            guard [.active,.pro,.challenge,.restart,.beat].contains(mode) else { reply = "No training is running."; break }
            mode = .flow
            reply = "Training stopped."
        case .vertical: reply = heightKnown ? "\(vertical) vertical meters in completed runs today." : missing
        case .turns:
            // a run without turns is a descent in which none were recognised
            let turns = today.reduce(0){$0+$1.turnCount}, missed = today.contains { $0.turnCount == 0 }
            reply = turns == 0 ? missing : "\(missed ? "At least " : "")\(turns) turns in completed runs today."
        case .runs: reply = "\(today.count) completed runs today."
        case .streak: reply = "Longest Active Coach streak, \(longest)."
        case .best: reply = runs.reversed().map(\.summary).bestScoreSentence ?? missing
        case .speed:
            let phase = voicePhase(live)
            guard phase.resting else { return }
            reply = TopSpeed.sentence(runs.first?.topSpeed, phase: phase) ?? missing
        case .duration: reply = runs.first.map { "Last run, \(Int($0.summary.activeSeconds)) seconds." } ?? missing
        case .angle: reply = runs.first.flatMap { $0.summary.measured && $0.summary.hasGap != true ? "Peak edge angle, \(Int($0.maxEdge)) degrees." : nil } ?? missing
        case .tempo:
            if let r = runs.first, r.summary.activeSeconds > 0, r.turnCount > 0, r.summary.hasGap != true {
                reply = "\(Int(60*Double(r.turnCount)/r.summary.activeSeconds)) turns per minute."
            } else { reply = missing }
        }
        announce(reply)
    }

    private func updateAwards() {
        guard let runs = savedRuns else { awardsWait = true; return }
        rebuildAwards(runs)
    }
    func rebuildAwards(_ runs:[Run]) {
        awardsWait = false
        let cal = Calendar.current
        var days = [Date:Double]()
        var rated = [RunSummary](), even = 0, chain = 0
        var early = false
        var snow = Set<String>()
        for r in runs.sorted(by:{ $0.start < $1.start }) where r.summary.countsInTotals {
            days[cal.startOfDay(for:r.shownStart),default:0] += r.descent
            if cal.component(.hour,from:r.shownStart) < 9 && r.descent > 0 { early = true }
            let s = r.summary
            guard s.phone == nil, s.hasGap != true else { continue }
            rated.append(s)
            let turns = RunDigests.of(r)
            chain = max(chain,turns.clean)
            even = max(even,turns.even)
            snow.formUnion(turns.snow)
        }
        // a new score version does not take a trophy back
        let earned = Set(UserDefaults.standard.stringArray(forKey:"awards29") ?? [])
        awards = Trophy.wall(runs:rated,earned:earned,even:even,chain:chain,vertical:Int(days.values.max() ?? 0),early:early,conditions:snow.count)
        let unlocked = awards.filter(\.unlocked)
        let d = UserDefaults.standard
        let known = Set(d.stringArray(forKey:"awards29") ?? [])
        let fresh = unlocked.filter { !known.contains($0.name) }
        if !fresh.isEmpty {
            // only a run of this recording is news, not one that was restored, answered later or counted again
            if !curtain.silences, let started, runs.contains(where:{ $0.start >= started }) { feedbackMotor.tap() }
            d.set(Array(known.union(unlocked.map(\.name))),forKey:"awards29")
        }
        if badges.earn(from:runs.map { ($0.shownStart,$0.summary) }) { saveBadges() }
    }
}
