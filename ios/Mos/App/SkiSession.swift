import CoreLocation
import CoreMotion
import Foundation
import MosBLE
import MosCoachCore
import MosFusion
import MosMap
import MosMapCore

/// Brings sensors, GPS and barometer into the engine and asks the coach. Runs on `queue`, reports on the main queue.
final class SkiSession: NSObject, @unchecked Sendable {
    struct RunResult: Sendable { var run: FinishedRun; var id: UUID; var number: Int; var memory: CoachMemory }

    private var journal: RunJournal?
    private var writeFailed = false
    /// Everything is on disk again: called every `RunJournal.flushSeconds` while recording and at the end.
    private func flushJournal() {
        persist {
            try $0.flush()
            if writeFailed { writeFailed = false; main { $0.onJournal?(true) } }
        }
    }
    private var flusher: DispatchSourceTimer?
    /// After STOP and after each `retryJournal`: whether every run, turn and point of the recording is in the journal.
    var onCommit: (@MainActor (Bool) -> Void)?
    /// Whether the journal takes what is recorded. Told only when that changes.
    var onJournal: (@MainActor (Bool) -> Void)?
    var onReady: (@MainActor () -> Void)?
    var onGPS: (@MainActor (Bool) -> Void)?
    var onSkew: (@MainActor (Double?) -> Void)?
    private func persist(_ block: (RunJournal) throws -> Void) {
        do {
            if let journal { try block(journal) }
        } catch {
            // The journal keeps what it could not write and tries again.
            if !writeFailed { main { $0.onJournal?(false) } }
            writeFailed = true
        }
    }
    let queue: DispatchQueue
    let sensors: SensorManager
    // callbacks, always on the main queue
    var onLive: (@MainActor (LiveState, TrackPoint?) -> Void)?
    /// Something about the state of the recording: a sensor, the mounting, the end of a run.
    var onSay: (@MainActor ([Cue]) -> Void)?
    /// A hint about what was just measured.
    var onCoach: (@MainActor (Cue, LiveMoment) -> Void)?
    var onRun: (@MainActor (RunResult) -> Void)?
    var onFocus: (@MainActor (Focus) -> Void)?
    var onInfo: (@MainActor (Side, SensorInfo) -> Void)?
    var onFound: (@MainActor (Side, [SensorPairing.Candidate]) -> Void)?
    var onProblem: (@MainActor (String?) -> Void)?
    /// Why there is no usable position, nil as soon as the rider has allowed it again.
    var onLocationProblem: (@MainActor (String?) -> Void)?
    /// After STOP with the phone: what arrived, and the whole session in case no descent was recognised.
    var onEnd: (@MainActor (PhoneCheck, FinishedRun?) -> Void)?
    var onSensorProblem: (@MainActor (String?) -> Void)?

    private let location = CLLocationManager()
    private let activity = CMMotionActivityManager()
    private let altimeter = CMAltimeter()
    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    private var accuracy: Double?         // best of the session in m, on `queue`
    private var phone = false             // main thread only
    private var index: PisteIndex?
    func useAlps(_ value:PisteIndex) { queue.async { self.index = value } }
    private var engine: SessionEngine?
    private var coach = Coach()
    private var selected = CoachingFocus.automatic
    private var sensitivity = 1.0, offset = 0.0
    var onBootTurn: (@MainActor (TurnMetrics) -> Void)?
    /// The turns told before with `end >= value`, on the clock of the turns, were none. Comes before `onRun` of their run.
    var onTurnsWithdrawn: (@MainActor (Double) -> Void)?
    var onPing: (@MainActor (LiveMoment) -> Void)?

    func configure(_ choice: CoachingFocus, sensitivity: Double, offset: Double) {
        queue.async { [self] in
            selected = choice
            self.sensitivity = sensitivity
            self.offset = offset
            coach.selection = choice
            engine?.iceSensitivity = sensitivity
            // the offset is part of the measurement: a recording keeps the one it began with
        }
    }
    var onSideCheck: (@MainActor (String) -> Void)?
    func verifyLeft() {
        queue.async { [self] in
            guard let e = engine, !e.checksSides else { return }
            guard let ticket = e.beginSideCheck() else {
                main { $0.onSideCheck?("Not possible now. Stand still while the recording is on, then check again.") }
                return
            }
            main { $0.onSideCheck?("Now move only the left boot for five seconds.") }
            queue.asyncAfter(deadline:.now()+5) { [self] in
                // a later recording has nothing to do with this check
                guard engine === e else {
                    if engine == nil { main { $0.onSideCheck?("") } }
                    return
                }
                if let result = e.endSideCheck(ticket) {
                    main { $0.onSideCheck?(result.title) }
                } else if !e.checksSides {
                    main { $0.onSideCheck?("The side check was interrupted. Stand still and check again.") }
                }
            }
        }
    }
    private var info: [Side: SensorInfo] = [:]
    private var calibrated: Set<Side> = []
    private var runOpen = false
    /// The boot sensors that measure for the open or next run. Written to the journal at once, for a run that is cut off.
    private var used = [SensorUsed]()
    /// Packets of each boot in the journal of this recording.
    private var noted = [Side: Int]()
    private var heights = HeightSource(hasBarometer: false, start: 0)
    private var fix: LocationFix?
    private var gate = FixGate(from: 0)
    private var lastLive = 0.0
    private var saidReady = false
    private var wantsLocation = false     // main thread only

    override init() {
        queue = DispatchQueue(label: "mos.engine", qos: .userInitiated)
        sensors = SensorManager(queue: queue)
        super.init()
        motionQueue.underlyingQueue = queue
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .otherNavigation
        location.pausesLocationUpdatesAutomatically = false
        sensors.onPacket = { [weak self] side,data in
            guard let self, let e = self.engine, !e.usesPhone, !e.isPaused else { return }
            self.persist { try $0.append(.init(side:side,packet:data,arrival:self.sensors.packetArrival)) }
            self.noted[side,default:0] += 1
        }
        sensors.onClock = { [weak self] side, t, began in self?.note(began ? .linkStarted : .syncSent, side, at: t) }
        sensors.onSamples = { [weak self] samples, side in self?.samples(samples, side) }
        sensors.onInfo = { [weak self] side, info in self?.update(side, info) }
        sensors.onFound = { [weak self] side, found in self?.main { $0.onFound?(side, found) } }
        sensors.onProblem = { [weak self] text in self?.main { $0.onSensorProblem?(text) } }
        queue.async { [self] in
            // about 14000 pistes, takes a moment
            let imported = MapPack.file("ski_lines_at.json", in: MapStyleLoader.downloads)
                ?? MapStyleLoader.downloads.appendingPathComponent("ski_lines_alps.json")
            if let data = try? Data(contentsOf:imported), let alps = try? PisteIndex(json:data) {
                index = alps
            } else if let u = Bundle.main.resourceURL?.appendingPathComponent("Maps/ski_lines_at.json"), let d = try? Data(contentsOf: u) {
                index = try? PisteIndex(json: d)
            }
        }
    }

    private func main(_ f: @escaping @MainActor (SkiSession) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { f(self) } }
    }

    // MARK: control, called from the main thread

    /// `phone`: the iPhone is in the thigh pocket and replaces the boot sensors.
    /// `journal`: has already written the start of this recording, see `StorageGate`.
    func start(memory: CoachMemory, phone: Bool, journal: RunJournal) {
        self.phone = phone
        wantsLocation = true
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.startUpdatingLocation()
        checkLocation()
        queue.async { [self] in
            var config = FusionConfig()
            if !phone { config.stillSeconds = 5; config.minTurn = 0.4 }
            let e = SessionEngine(index:index,config:config,phone:phone)
            writeFailed = false
            e.enforceQuality = !phone
            self.journal = journal
            let timer = DispatchSource.makeTimerSource(queue:queue)
            timer.schedule(deadline:.now()+RunJournal.flushSeconds,repeating:RunJournal.flushSeconds)
            timer.setEventHandler { [weak self] in self?.flushJournal() }
            timer.resume()
            flusher = timer
            coach = Coach(memory: memory, phone: phone)
            coach.selection = selected
            e.iceSensitivity = sensitivity
            e.edgeOffset = offset
            calibrated = []
            runOpen = false
            used = []
            noted = [:]
            accuracy = nil
            heights = HeightSource(hasBarometer: CMAltimeter.isRelativeAltitudeAvailable(), start: MosClock.now)
            fix = nil
            gate = FixGate(from: MosClock.now)
            saidReady = false
            engine = e
            restored = []
            if !phone { for side in Side.allCases { restoreMount(side) } }
            let focus = coach.focus
            main { $0.onFocus?(focus) }
            if phone {
                say([Cue("phone_start")])
            } else {
                if calibrated.count < 2 { say([Cue("calib_start")]) }
                announceReady()
            }
        }
        if phone {
            startMotion()
        } else {
            if UserDefaults.standard.bool(forKey:"chestMotion"), motion.isDeviceMotionAvailable {
                motion.deviceMotionUpdateInterval = 0.02
                motion.startDeviceMotionUpdates(using:.xArbitraryZVertical,to:motionQueue) { [weak self] d,_ in
                    guard let d else { return }
                    let w = d.rotationRate, g = d.gravity
                    let yaw = -(w.x*g.x + w.y*g.y + w.z*g.z)*180/Double.pi
                    let t = MosClock.now - max(ProcessInfo.processInfo.systemUptime-d.timestamp,0)
                    self?.engine?.chestRate(time:t,degreesPerSecond:yaw)
                }
            }
            sensors.setStreaming(true)
            for side in Side.allCases { sensors.send(.liftMode(false), to: side) }
        }
        if CMMotionActivityManager.isActivityAvailable() {
            activity.startActivityUpdates(to:motionQueue) { [weak self] sample in
                self?.engine?.onFoot = sample?.confidence == .high && (sample?.walking == true || sample?.running == true)
            }
        }
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let h = data?.relativeAltitude.doubleValue else { return }
                let t = MosClock.now
                self.queue.async { self.altitude(h, t) }
            }
        }
    }

    /// Keeps running while the screen is locked, because the location keeps the app awake.
    private func startMotion() {
        guard motion.isDeviceMotionAvailable else {
            onMotionMissing()
            return
        }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] d, _ in
            guard let self, let d, let engine = self.engine, !engine.isPaused else { return }
            // the sensor clock stops while the phone sleeps, the session clock does not
            let t = MosClock.now - max(ProcessInfo.processInfo.systemUptime - d.timestamp, 0)
            let g = d.gravity, a = d.userAcceleration, w = d.rotationRate
            self.persist { try $0.append(.init(phone:[t,g.x,g.y,g.z,a.x,a.y,a.z,w.x,w.y,w.z])) }
            self.handle(engine.phone(PhoneSample(t: t, gravity: Vec3(g.x, g.y, g.z), rotation: Vec3(w.x, w.y, w.z),
                                                 acceleration: Vec3(g.x + a.x, g.y + a.y, g.z + a.z)), arrival: MosClock.now))
            self.publish()
        }
    }

    private func onMotionMissing() {
        main { $0.onProblem?("This device provides no motion data. Turns are not detected.") }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        wantsLocation = false
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        activity.stopActivityUpdates()
        altimeter.stopRelativeAltitudeUpdates()
        if !phone { sensors.setStreaming(false) }
        queue.async { [self] in
            guard let e = engine else { return }
            handle(e.finish())
            // Whoever goes on without a recording must not teach the sensors a long bend as their offset. Here, because packets that
            // were still waiting may have asked for the opposite.
            if !e.usesPhone { for side in Side.allCases { sensors.send(.liftMode(false), to: side) } }
            if e.usesPhone {
                var c = e.phoneCheck
                c.accuracy = accuracy
                c.barometer = heights.barometerWorks
                let all = e.wholeSession()
                main { $0.onEnd?(c, all) }
            }
            flusher?.cancel()
            flusher = nil
            closeJournal()
            engine = nil
            let live = LiveState()
            main { $0.onLive?(live, nil) }
        }
    }

    /// Lets go of the journal only when the disk has taken all of it: what it still holds is nowhere else.
    private func closeJournal() {
        flushJournal()
        let ok = journal?.holdsRecords != true
        if ok { journal = nil }
        main { $0.onCommit?(ok) }
    }
    /// After STOP, as long as `onCommit` tells false.
    func retryJournal() { queue.async { [self] in if engine == nil, journal != nil { closeJournal() } } }
    /// The database has the runs now.
    func dropJournal() { queue.async { [self] in if engine == nil { journal = nil } } }

    /// Pause by hand. The open run is closed and saved like at the end of a descent. GPS and sensors stay connected,
    /// but nothing of what they send is recorded.
    func pause() {
        queue.async { [self] in
            guard let engine, !engine.isPaused else { return }
            handle(engine.pause())
            runOpen = false
            used = []
            persist { try $0.cut() }
            flushJournal()
            lastLive = 0
            publish()
        }
    }

    func resume() {
        queue.async { [self] in
            guard let engine, engine.isPaused else { return }
            // the position from before the pause must not become the first one after it
            fix = nil
            gate = FixGate(from: MosClock.now)
            engine.resume()
        }
    }

    func recalibrate() {
        queue.async { [self] in
            // only while standing with the boots, and decided before anything stored is given up
            guard let engine, !engine.usesPhone, engine.live.state == .pause else { return }
            calibrated = []
            saidReady = false
            for side in Side.allCases { mounts.remounted(side) }
            engine.recalibrate()
            say([Cue("calib_start")])
        }
    }

    /// Pairing and mounting of this side. `done` tells whether it was possible: not while anything is recorded or paused.
    func forget(_ side: Side, done: @escaping @MainActor (Bool) -> Void) {
        queue.async { [self] in
            guard engine == nil, sensors.forget(side) else { main { _ in done(false) }; return }
            mounts.remounted(side)
            calibrated.remove(side)
            restored.remove(side)
            main { _ in done(true) }
        }
    }

    // MARK: inputs, on `queue`

    private func samples(_ s: [SensorSample], _ side: Side) {
        guard let engine, !engine.usesPhone else { return }
        let now = MosClock.now
        engine.health.add(s,side:side,arrival:now)
        // in a pause nothing is measured, a sensor may be changed or charged
        if !engine.isPaused, let i = info[side], SensorUsed.note(.init(side: side, id: i.identifier, firmware: i.firmware, rate: i.rate), in: &used, running: runOpen) {
            persist { try $0.append(.init(sensors: used)) }
        }
        handle(engine.sensor(s, side: side, arrival: now))
        let live = engine.live
        if live.state == .run, live.stale { coach.interrupt() }
        else if live.state == .run, let cue = coach.roll(live.roll, apart: live.signedLeft - live.signedRight, t: live.t) {
            say(cue, about: LiveMoment(measured: live.t, limit: SessionEngine.maxDelay))
        }
        publish()
    }

    private func altitude(_ relative: Double, _ t: Double) {
        guard let engine, let height = heights.barometer(relative, t: t) else { return }
        handle(engine.barometer(altitude: height, t: t))
        publish()
    }

    private func update(_ side: Side, _ new: SensorInfo) {
        let wasConnected = info[side]?.connected == true
        info[side] = new
        main { $0.onInfo?(side, new) }
        guard let engine, !engine.usesPhone else { return }
        if wasConnected && !new.connected { engine.cancelSideCheck() }
        if wasConnected && !new.connected { say([Cue(side == .left ? "lost_left" : "lost_right")]) }
        restoreMount(side)
        announceReady()
    }

    private func announceReady() {
        guard calibrated.count == 2, !saidReady, Side.allCases.allSatisfy({ info[$0]?.connected == true && info[$0]?.imuError == false }) else { return }
        saidReady = true
        main { $0.onReady?() }
    }

    private func publish() {
        guard let engine else { return }
        let now = MosClock.now
        guard now - lastLive >= 0.1 else { return }
        lastLive = now
        let l = engine.live
        if let fix, now-fix.t > 3 { main { $0.onGPS?(false) } }
        let point = fix.map {
            TrackPoint(t: now, fix: $0, speed: l.knownSpeed ?? -1, alt: heights.height(at: now), live: l)
        }
        let skew = engine.health.skew
        main { $0.onSkew?(skew); $0.onLive?(l, point) }
    }

    // MARK: events

    private func handle(_ events: [SessionEngine.Event]) {
        for e in events {
            let t = engine?.live.t ?? 0
            switch e {
            case .apex(_, let time): main { $0.onPing?(.tone(at: time)) }
            case .edgeChange:
                break
            case .turn(let m):
                if engine?.live.state == .run { persist { try $0.append(.init(turn:m)) } }
                if engine?.usesPhone == false, engine?.live.state == .run {
                    main { $0.onBootTurn?(m) }
                }
                if engine?.live.state == .run, let cue = coach.turn(m, t: t, now: MosClock.now, motion: engine?.live.motion) { say(cue, about: .turn(m)) }
            case .withdrawn(let from):
                persist { try $0.append(.init(withdrawn: from)) }
                coach.withdraw(from: from)
                if engine?.usesPhone == false { main { $0.onTurnsWithdrawn?(from) } }
            case .jump:
                break       // an estimate that was never checked with real jumps: it is stored, but nobody is praised for it
            case .generousOffset(let on):
                for side in Side.allCases { sensors.send(.liftMode(on), to: side) }
            case .state(let new, _):
                // after a short stop the same run goes on, see `RunCounter`
                if new == .run, !runOpen || engine?.live.turns == 0 {
                    runOpen = true
                    if let cue = coach.runStarted(t: t) { say(cue, about: LiveMoment(measured: MosClock.now, limit: 3)) }
                }
            case .runFinished(var run):
                if engine?.usesPhone == false, !used.isEmpty { run.summary.sensors = used }
                used = []
                let id = UUID()         // the same in the journal and in the database
                persist { try $0.flush(run:run,epoch:MosClock.date(0),id:id) }
                runOpen = false
                var battery: [Side: Int] = [:]
                for (side, i) in info { battery[side] = i.battery }
                let cues = coach.runFinished(run, battery: battery)
                let result = RunResult(run: run, id: id, number: coach.runNumber, memory: coach.memory)
                let focus = coach.focus
                main {
                    $0.onRun?(result)
                    $0.onFocus?(focus)
                }
                if engine?.usesPhone == false, engine?.live.state == .lift, let brief = Coach.liftCue(run) {
                    say([brief] + cues.filter { $0.id == "battery" })
                } else { say(cues) }
            case .calibrated(let side, let m):
                // also when a stored mounting was confirmed, and again after the sensor was away for a while
                let new = calibrated.insert(side).inserted
                announceReady()
                note(.calibrated, side, at: MosClock.now, mount: m)      // the time of the engine stands still until then
                sensors.store(m, side: side)
                if let i = info[side], let id = i.identifier, let firmware = i.firmware {
                    mounts.save(m, side: side, sensor: id.uuidString, firmware: firmware)
                }
                if new, calibrated.count == 2 { say([Cue("calib_done")]) }
            case .slipped(let side):
                calibrated.remove(side)
                note(.slipped, side, at: MosClock.now)
                mounts.remounted(side)
                say([coach.slipped(side, t: t)])
            }
        }
    }

    private func say(_ cues: [Cue]) { main { $0.onSay?(cues) } }
    private func say(_ cue: Cue, about moment: LiveMoment) { main { $0.onCoach?(cue, moment) } }

    // MARK: remembered mounting

    private let mounts = MountMemory()
    private var restored: Set<Side> = []

    /// Once per session and side, as soon as it is known which sensor is connected. A mounting of the last hours is only a starting
    /// point: the engine reports `.calibrated` when the sensor has agreed with it while standing still.
    private func restoreMount(_ side: Side) {
        guard let engine, !engine.usesPhone, let i = info[side], i.connected, !i.imuError,
              let id = i.identifier, let firmware = i.firmware, restored.insert(side).inserted, !calibrated.contains(side) else { return }
        if let m = mounts.mount(side: side, sensor: id.uuidString, firmware: firmware) {
            engine.restoreCalibration(m, side: side)
            note(.restored, side, at: MosClock.now, mount: m)
        }
    }

    /// For whoever calculates the recording again, see `JournalNote`.
    private func note(_ kind: JournalNote.Kind, _ side: Side, at t: Double, mount: MountCalibration? = nil) {
        guard let engine, !engine.usesPhone else { return }
        persist { try $0.append(.init(note: JournalNote(kind, side: side, t: t, after: noted[side] ?? 0, mount: mount))) }
    }
}

#if DEBUG
extension SkiSession {
    /// Only for the simulator views in .github/workflows/ios.yml: the simulator has no motion sensors. Feeds a calculated run in real time.
    /// `still`: at home, only the leg turns left and right.
    func playDemo(still: Bool) {
        location.stopUpdatingLocation()
        motion.stopDeviceMotionUpdates()
        main { $0.onProblem?(nil); $0.onLocationProblem?(nil) }         // the simulator has no motion sensor, the calculated run replaces it
        let begin = MosClock.now
        queue.async { self.heights = HeightSource(hasBarometer: true, start: begin, base: 0) }
        var step = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.05)
        timer.setEventHandler { [self] in
            guard let engine else { timer.cancel(); return }
            while begin + Double(step) / 100 < MosClock.now {
                let s = Double(step) / 100, t = begin + s
                let right = 45 * sin(Double.pi * s / 1.2) * .pi / 180, pull = 11 * right / 9.81
                handle(engine.phone(PhoneSample(t: t, gravity: Vec3(0, -1, 0), rotation: Vec3(0, -right, 0), acceleration: Vec3(still ? 0 : pull, -1, 0))))
                if step % 100 == 0 {
                    let height = still ? 600 : 1500 - 3 * s
                    accuracy = still ? 14 : 5
                    altitude(height, t)
                    let f = still ? LocationFix(t: t, lat: 47.4905, lon: 12.1905, speed: 0, course: -1)
                        : LocationFix(t: t, lat: 47.4905 - s * 9e-5, lon: 12.1905 + sin(Double.pi * s / 1.2) * 1e-4, speed: 11, course: 180)
                    fix = f
                    handle(engine.location(f))
                }
                step += 1
            }
            publish()
        }
        timer.resume()
    }
}
#endif

extension SkiSession: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // the time of each position now, because the queue may be busy: a wait would move it into the past
        let now = MosClock.now, wall = Date(), times = locations.map { now - wall.timeIntervalSince($0.timestamp) }
        queue.async { [self] in
            guard let engine else { return }
            for l in locations where l.horizontalAccuracy >= 0 { accuracy = min(accuracy ?? .infinity, l.horizontalAccuracy) }
            let gps = locations.last.map { (0...20).contains($0.horizontalAccuracy) && (0...2).contains($0.speedAccuracy) && abs($0.timestamp.timeIntervalSinceNow) <= 3 } ?? false
            main { $0.onGPS?(gps) }
            for (l, stamp) in zip(locations, times) where l.horizontalAccuracy >= 0 && l.horizontalAccuracy < 50 && abs(l.timestamp.timeIntervalSinceNow) <= 3 {
                guard let t = gate.accept(stamp, now: now) else { continue }
                let f = LocationFix(t: t, lat: l.coordinate.latitude, lon: l.coordinate.longitude, speed: l.speed, speedAccuracy: l.speedAccuracy,
                                    course: l.course, courseAccuracy: l.courseAccuracy, accuracy: l.horizontalAccuracy)
                fix = f
                let gpsHeight = heights.location(altitude: l.altitude, accuracy: l.verticalAccuracy, t: t)
                let lve = engine.live
                if let gpsHeight { handle(engine.barometer(altitude: gpsHeight, t: t)) }
                if lve.state == .run {
                    // a negative speed means unknown, also in the journal
                    let point = TrackPoint(t:t,fix:f,speed:f.speed,alt:heights.height(at: t),live:lve)
                    persist { try $0.append(.init(point:point)) }
                }
                handle(engine.location(f))
            }
            publish()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // the answer to the permission question can come after the start
        if wantsLocation, manager.authorizationStatus != .notDetermined { manager.startUpdatingLocation() }
        checkLocation()
    }

    private static let locationDenied = "Alto may not use your location. Allow it under Settings → Privacy & Security → Location Services."
    /// An approximate location is off by kilometres and gives neither speed nor turns.
    private func checkLocation() {
        let problem: String?
        switch location.authorizationStatus {
        case .denied, .restricted: problem = Self.locationDenied
        case .authorizedWhenInUse, .authorizedAlways:
            problem = location.accuracyAuthorization == .fullAccuracy ? nil
                : "Precise Location is off. Turn it on under Settings → Privacy & Security → Location Services → Alto."
        default: problem = nil
        }
        guard wantsLocation || problem == nil else { return }
        report(location: problem)
    }
    /// The last position says nothing about the next one: without the permission GPS is not "OK" any more, and with it only a new one is.
    private func report(location problem: String?) {
        // behind the positions that are still waiting on the engine queue
        queue.async { [self] in
            main {
                $0.onLocationProblem?(problem)
                if problem != nil { $0.onGPS?(false) }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code == .denied else { return }
        report(location: Self.locationDenied)
    }
}
