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

    var coaching = CoachingFocus.automatic { didSet { updateCoaching() } }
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
    let maps = MapDownloader(baseURL: Bundle.main.object(forInfoDictionaryKey: "MosMapDownloadBase") as? String)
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
        voice.onMuteToggle = { [weak self] in self?.muted.toggle() }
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
        ski.onPing = { [weak self] angle in
            guard let self, self.ping, self.active else { return }
            self.voice.ping(angle: angle)
        }
        updateCoaching()
        ski.sensors.activate()
    }

    // MARK: session

    func toggleSession() { active ? stop() : start() }

    private func start() {
        recordsWithPhone = usesPhone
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
        UIApplication.shared.isIdleTimerDisabled = !recordsWithPhone
        voice.enableRemoteCommands()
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
        active = false
        started = nil
        UIApplication.shared.isIdleTimerDisabled = false
        voice.disableRemoteCommands()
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
    func testVoice() { voice.say([Cue("focus_\(focus.rawValue)")]) }

    // MARK: callbacks

    private func show(_ l: LiveState, _ p: TrackPoint?) {
        live = l
        guard active else { return }
        rolls.append(l.roll)
        if rolls.count > 120 { rolls.removeFirst(rolls.count - 120) }
        if let p, l.state != .pause, track.last.map({ $0.lat != p.lat || $0.lon != p.lon }) ?? true { track.append(p) }
    }

    private func say(_ cues: [Cue]) {
        lastCue = cues.map { voice.text(for: $0) }.joined(separator: " ")
        voice.say(cues)
    }

    private func save(_ r: SkiSession.RunResult) {
        memory = r.memory
        store.save(memory: r.memory)
        guard let s = closing ?? session else { return }
        store.add(r.run, number: r.number, start: MosClock.date(r.run.summary.start), end: MosClock.date(r.run.summary.end), to: s)
        updateCrew()
    }

    private func update(_ side: Side, _ info: SensorInfo) {
        sensors[side] = info
        if info.connected, let f = info.firmware, let b = info.battery { store.update(side: side, firmware: f, battery: b) }
    }

    // MARK: crew

    func updateCrew() {
        let runs = (try? store.context.fetch(FetchDescriptor<Run>())) ?? []
        let best = runs.compactMap(\.msi).max() ?? 0
        let edge = runs.filter { $0.turnCount >= 8 }.map(\.medianEdge).max() ?? 0
        let moguls = runs.filter(\.rough).compactMap(\.msi).max() ?? 0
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
