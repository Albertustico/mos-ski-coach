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

    var muted: Bool {
        didSet {
            voice.muted = muted
            UserDefaults.standard.set(muted, forKey: "muted")
        }
    }
    var userName: String {
        didSet { UserDefaults.standard.set(userName, forKey: "name") }
    }

    let store = MosStore(extra: AppSchema.models)
    let maps = MapDownloader(baseURL: Bundle.main.object(forInfoDictionaryKey: "MosMapDownloadBase") as? String)
    @ObservationIgnored private let voice: MosVoice
    @ObservationIgnored private let ski = SkiSession()
    @ObservationIgnored private var session: Session?
    // the other parts of the app listen here
    @ObservationIgnored var onRunSaved: ((RunSummary, Int) -> Void)?
    @ObservationIgnored var onLive: ((LiveState) -> Void)?
    @ObservationIgnored var onSession: ((Bool) -> Void)?
    @ObservationIgnored var onSensorLost: (() -> Void)?
    var coachSpeaking: Bool { voice.isSpeaking }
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
        voice.acquireSession = { try AudioHub.shared.acquire(.announce) }
        voice.releaseSession = { AudioHub.shared.release(.announce) }
        voice.onMuteToggle = { [weak self] in self?.muted.toggle() }
        ski.onLive = { [weak self] l, p in self?.show(l, p) }
        ski.onSay = { [weak self] cues in self?.say(cues) }
        ski.onRun = { [weak self] r in self?.save(r) }
        ski.onFocus = { [weak self] f in self?.focus = f }
        ski.onProblem = { [weak self] p in self?.problem = p }
        ski.onSensorProblem = { [weak self] p in self?.sensorProblem = p }
        ski.onInfo = { [weak self] side, info in self?.update(side, info) }
        ski.sensors.activate()
    }

    // MARK: session

    func toggleSession() { active ? stop() : start() }

    private func start() {
        recordsWithPhone = usesPhone
        active = true
        problem = nil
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
        if UserDefaults.standard.bool(forKey: "skiDemo") { playDemo() }
        #endif
        onSession?(true)
    }

    #if DEBUG
    /// Screenshots of the simulator workflow: a calculated run that ends by itself.
    private func playDemo() {
        ski.playDemo()
        Task {
            try? await Task.sleep(for: .seconds(50))
            if active { stop() }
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
        onSession?(false)
    }
    @ObservationIgnored private var closing: Session?
    private func finish(_ s: Session) {
        store.finish(s, at: Date())
        closing = nil
    }

    func recalibrate() { ski.recalibrate() }
    func blink(_ side: Side) { ski.sensors.send(.blink, to: side) }
    func sleep(_ side: Side) { ski.sensors.send(.sleep, to: side) }
    func testVoice() { voice.say([Cue("focus_\(focus.rawValue)")]) }

    // MARK: callbacks

    private func show(_ l: LiveState, _ p: TrackPoint?) {
        live = l
        onLive?(l)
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
        onRunSaved?(r.run.summary, r.number)
    }

    private func update(_ side: Side, _ info: SensorInfo) {
        if active, !recordsWithPhone, sensors[side]?.connected == true, !info.connected { onSensorLost?() }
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
