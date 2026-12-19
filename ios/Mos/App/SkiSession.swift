import CoreLocation
import CoreMotion
import Foundation
import MosBLE
import MosCoachCore
import MosFusion

/// Brings sensors, GPS and barometer into the engine and asks the coach. Runs on `queue`, reports on the main queue.
final class SkiSession: NSObject, @unchecked Sendable {
    struct RunResult: Sendable { var run: FinishedRun; var number: Int; var memory: CoachMemory }

    let queue: DispatchQueue
    let sensors: SensorManager
    // callbacks, always on the main queue
    var onLive: (@MainActor (LiveState, TrackPoint?) -> Void)?
    var onSay: (@MainActor ([Cue]) -> Void)?
    var onRun: (@MainActor (RunResult) -> Void)?
    var onFocus: (@MainActor (Focus) -> Void)?
    var onInfo: (@MainActor (Side, SensorInfo) -> Void)?
    var onProblem: (@MainActor (String?) -> Void)?

    private let location = CLLocationManager()
    private let altimeter = CMAltimeter()
    private var index: PisteIndex?
    private var engine: SessionEngine?
    private var coach = Coach()
    private var info: [Side: SensorInfo] = [:]
    private var calibrated: Set<Side> = []
    private var runOpen = false
    private var altitudeBase: Double?
    private var relativeAltitude: Double?
    private var fix: LocationFix?
    private var lastLive = 0.0
    private var saidReady = false
    private var wantsLocation = false     // main thread only

    override init() {
        queue = DispatchQueue(label: "mos.engine", qos: .userInitiated)
        sensors = SensorManager(queue: queue)
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .otherNavigation
        location.pausesLocationUpdatesAutomatically = false
        sensors.onSamples = { [weak self] samples, side in self?.samples(samples, side) }
        sensors.onInfo = { [weak self] side, info in self?.update(side, info) }
        sensors.onProblem = { [weak self] text in self?.main { $0.onProblem?(text) } }
        queue.async { [self] in
            // about 14000 pistes, takes a moment
            if let u = Bundle.main.resourceURL?.appendingPathComponent("Maps/ski_lines_at.json"), let d = try? Data(contentsOf: u) {
                index = try? PisteIndex(json: d)
            }
        }
    }

    private func main(_ f: @escaping @MainActor (SkiSession) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { f(self) } }
    }

    // MARK: control, called from the main thread

    func start(memory: CoachMemory) {
        wantsLocation = true
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.startUpdatingLocation()
        queue.async { [self] in
            let e = SessionEngine(index: index)
            coach = Coach(memory: memory)
            calibrated = []
            runOpen = false
            altitudeBase = nil
            relativeAltitude = nil
            fix = nil
            saidReady = false
            // the mounting of the last hours is probably still right, an older one is not
            for side in Side.allCases {
                if let m = Self.recentMount(side) {
                    e.restoreCalibration(m, side: side)
                    calibrated.insert(side)
                }
            }
            engine = e
            let focus = coach.focus
            main { $0.onFocus?(focus) }
            if calibrated.count < 2 { say([Cue("calib_start")]) }
            announceReady()
        }
        sensors.setStreaming(true)
        for side in Side.allCases { sensors.send(.liftMode(false), to: side) }
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let h = data?.relativeAltitude.doubleValue else { return }
                let t = MosClock.now
                self.queue.async { self.altitude(h, t) }
            }
        }
    }

    func stop() {
        wantsLocation = false
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        altimeter.stopRelativeAltitudeUpdates()
        sensors.setStreaming(false)
        queue.async { [self] in
            guard let e = engine else { return }
            handle(e.finish())
            engine = nil
            let live = LiveState()
            main { $0.onLive?(live, nil) }
        }
    }

    func recalibrate() {
        queue.async { [self] in
            calibrated = []
            for side in Side.allCases { UserDefaults.standard.removeObject(forKey: Self.mountKey(side)) }
            guard let engine else { return }
            engine.recalibrate()
            say([Cue("calib_start")])
        }
    }

    // MARK: inputs, on `queue`

    private func samples(_ s: [SensorSample], _ side: Side) {
        guard let engine else { return }
        handle(engine.sensor(s, side: side))
        let live = engine.live
        if live.state == .run, let cue = coach.roll(live.roll, t: live.t) { say([cue]) }
        publish()
    }

    private func altitude(_ relative: Double, _ t: Double) {
        relativeAltitude = relative
        guard let engine, let base = altitudeBase else { return }
        handle(engine.barometer(altitude: base + relative, t: t))
        publish()
    }

    private func update(_ side: Side, _ new: SensorInfo) {
        let wasConnected = info[side]?.connected == true
        info[side] = new
        main { $0.onInfo?(side, new) }
        guard engine != nil else { return }
        if wasConnected && !new.connected { say([Cue(side == .left ? "lost_left" : "lost_right")]) }
        announceReady()
    }

    private func announceReady() {
        guard !saidReady, Side.allCases.allSatisfy({ info[$0]?.connected == true }) else { return }
        saidReady = true
        say([Cue("ready")])
    }

    private func publish() {
        guard let engine else { return }
        let now = MosClock.now
        guard now - lastLive >= 0.1 else { return }
        lastLive = now
        let l = engine.live
        let point = fix.map {
            TrackPoint(t: now, lat: $0.lat, lon: $0.lon, speed: l.speed, alt: (altitudeBase ?? 0) + (relativeAltitude ?? 0),
                       edgeLeft: l.edgeLeft, edgeRight: l.edgeRight, g: l.g)
        }
        main { $0.onLive?(l, point) }
    }

    // MARK: events

    private func handle(_ events: [SessionEngine.Event]) {
        for e in events {
            let t = engine?.live.t ?? 0
            switch e {
            case .edgeChange:
                break
            case .turn(let m):
                if engine?.live.state == .run, let cue = coach.turn(m, t: t) { say([cue]) }
            case .jump(let j):
                if engine?.live.state == .run, let cue = coach.jump(j, t: t) { say([cue]) }
            case .state(let new, _):
                for side in Side.allCases { sensors.send(.liftMode(new == .lift), to: side) }
                if new == .run && !runOpen {
                    runOpen = true
                    if let cue = coach.runStarted(t: t) { say([cue]) }
                }
            case .runFinished(let run):
                runOpen = false
                var battery: [Side: Int] = [:]
                for (side, i) in info { battery[side] = i.battery }
                let cues = coach.runFinished(run, battery: battery)
                let result = RunResult(run: run, number: coach.runNumber, memory: coach.memory)
                let focus = coach.focus
                main {
                    $0.onRun?(result)
                    $0.onFocus?(focus)
                }
                say(cues)
            case .calibrated(let side, let m):
                calibrated.insert(side)
                sensors.store(m, side: side)
                Self.remember(m, side)
                if calibrated.count == 2 { say([Cue("calib_done")]) }
            case .slipped(let side):
                calibrated.remove(side)
                UserDefaults.standard.removeObject(forKey: Self.mountKey(side))
                say([coach.slipped(side, t: t)])
            }
        }
    }

    private func say(_ cues: [Cue]) { main { $0.onSay?(cues) } }

    // MARK: remembered mounting

    private struct StoredMount: Codable { var date: Date; var mount: MountCalibration }
    private static func mountKey(_ side: Side) -> String { "mount.\(side.rawValue)" }
    private static func remember(_ m: MountCalibration, _ side: Side) {
        UserDefaults.standard.set(try? JSONEncoder().encode(StoredMount(date: Date(), mount: m)), forKey: mountKey(side))
    }
    private static func recentMount(_ side: Side) -> MountCalibration? {
        guard let d = UserDefaults.standard.data(forKey: mountKey(side)),
              let s = try? JSONDecoder().decode(StoredMount.self, from: d), -s.date.timeIntervalSinceNow < 3 * 3600 else { return nil }
        return s.mount
    }
}

extension SkiSession: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let now = MosClock.now
        queue.async { [self] in
            guard let engine else { return }
            for l in locations where l.horizontalAccuracy >= 0 && l.horizontalAccuracy < 50 {
                let t = now + l.timestamp.timeIntervalSinceNow
                let f = LocationFix(t: t, lat: l.coordinate.latitude, lon: l.coordinate.longitude, speed: l.speed, course: l.course)
                if altitudeBase == nil, let r = relativeAltitude, l.verticalAccuracy > 0, l.verticalAccuracy < 20 {
                    altitudeBase = l.altitude - r
                }
                fix = f
                handle(engine.location(f))
            }
            publish()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // the answer to the permission question can come after the start
        if wantsLocation, manager.authorizationStatus != .notDetermined { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code == .denied else { return }
        main { $0.onProblem?("Der Standort ist für Mo's nicht erlaubt. Einstellungen → Datenschutz → Ortungsdienste.") }
    }
}
