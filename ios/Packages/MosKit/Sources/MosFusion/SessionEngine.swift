import Foundation

public struct CalibrationStatus: Equatable, Sendable {
    public var text = Calibrator.Phase.stand.rawValue
    public var progress = 0.0
}

/// What the rider is doing, as far as it is measured.
public enum RidePhase: String, Sendable {
    /// `uncertain`: moving outside a run, or nobody knows whether the rider moves. Treat it like riding: no long speech,
    /// no questions, no microphone.
    case run, lift, stopped, uncertain
}

/// Live values for the UI.
public struct LiveState: Sendable {
    public var prediction: SwingPrediction?
    public var quality: TurnQuality?
    public var motion = MotionAnalyzer()
    public var t = 0.0
    public var signedLeft = 0.0, signedRight = 0.0
    public var edgeLeft = 0.0, edgeRight = 0.0, roll = 0.0, g = 1.0
    /// The last measured speed, 0 before the first one. It may be old: use `knownSpeed` for everything that is shown or decided.
    public var speed = 0.0, topSpeed = 0.0, distance = 0.0, descent = 0.0   // day totals
    public var state = SkiState.pause
    public var turns = 0        // current run
    public var turnsTotal = 0
    public var msi: Int?
    /// Alto:IQ of the current run so far, nil until 8 turns in a row count.
    public internal(set) var score: AltoScore?
    /// Turns of the row that is open now, 0...8. For "3 of 8", never a reason to stop or to go on.
    public internal(set) var scoreTurns = 0
    public var calibration: [Side: CalibrationStatus] = [:]
    /// No pair of boot samples yet, none for more than a second, or only ones that arrive later than that: the angles and g above are old
    /// and must neither be shown as live nor lead to an announcement.
    public var stale = false { didSet { if stale { boots = nil } } }
    /// Orientation of both boots, 10 times a second, nil without current data and with the phone alone. `bootsTime` is when it was measured.
    public internal(set) var boots: BootPoses?
    public internal(set) var bootsTime = 0.0
    /// One boot is tilted against the other in turns to both sides. That is a crooked sensor rather than technique,
    /// so turns are not rated until it is calibrated again.
    public var mountDoubt = false
    /// Speed in m/s. nil: never measured, not measured for more than `FusionConfig.speedAge`, or GPS reported it as invalid.
    /// nil does not mean standing still.
    public var knownSpeed: Double?
    /// Standing needs a current speed below 1 m/s. Everything else outside a run or lift is uncertain.
    public var phase: RidePhase {
        switch state {
        case .run: return .run
        case .lift: return .lift
        case .pause: return knownSpeed.map { $0 < 1 } == true ? .stopped : .uncertain
        }
    }
    public init() {}
}

/// One row of the stored track, 10 Hz. Feeds replay and the video HUD.
public struct TrackPoint: Codable, Equatable, Sendable {
    public var t, lat, lon, speed, alt, edgeLeft, edgeRight, g: Double
    /// When the position was measured, on the same clock as `t`. Points are recorded ten times a second, positions arrive about once
    /// a second, so several points share one position. nil in tracks recorded before it was stored.
    public var fixTime: Double?
    /// Horizontal accuracy of the position in m, nil if unknown.
    public var accuracy: Double?
    /// nil where the boots sent nothing, with the phone alone and in tracks recorded before it was stored.
    public var boots: BootPoses?
    public init(t: Double, lat: Double, lon: Double, speed: Double, alt: Double,
                edgeLeft: Double, edgeRight: Double, g: Double, fixTime: Double? = nil, accuracy: Double? = nil, boots: BootPoses? = nil) {
        self.t = t; self.lat = lat; self.lon = lon; self.speed = speed; self.alt = alt
        self.edgeLeft = edgeLeft; self.edgeRight = edgeRight; self.g = g
        self.fixTime = fixTime; self.accuracy = accuracy; self.boots = boots
    }
}

public struct FinishedRun: Codable, Sendable {
    public var summary: RunSummary
    public var turns: [TurnMetrics]
    public var jumps: [Jump]
    public var track: [TrackPoint]
    /// Without the turns that were rejected for bad sensor data.
    public var measuredTurns: [TurnMetrics] { turns.filter { $0.reliable != false } }
    public init(summary: RunSummary, turns: [TurnMetrics], jumps: [Jump], track: [TrackPoint]) {
        self.summary = summary; self.turns = turns; self.jumps = jumps; self.track = track
    }
}

/// Combines both sensors, GPS and barometer. All times in seconds on the phone's monotonic clock.
/// Not thread-safe: feed it from one queue.
public final class SessionEngine {
    public enum Event {
        case edgeChange(t: Double)
        case apex(Double, at: Double)
        /// Finished, but not final before `runFinished`: see `withdrawn`.
        case turn(TurnMetrics)
        /// Every turn already reported with `end >= from` was none: what followed was a fall, a stop or the way to the lift. Whoever has
        /// counted it takes it back. Only sent if there is such a turn.
        case withdrawn(from: Double)
        case state(SkiState, previous: SkiState)
        case runFinished(FinishedRun)
        case jump(Jump)
        case calibrated(Side, MountCalibration)
        case slipped(Side)
        /// For `MosProtocol.Command.liftMode`: whether the sensors may take a little movement for standing still while they learn the
        /// offset of their gyroscope. Legs in boots sway too much for the strict limit of 3 deg/s, and a sensor whose zero offset
        /// makes gravity more than 0.03 g too long or too short never learns it otherwise.
        case generousOffset(Bool)
    }

    private struct RollRow { var t: Double; var phi: Double }

    public private(set) var live = LiveState()
    private let cfg: FusionConfig
    private let index: PisteIndex?
    /// Only the iPhone in the thigh pocket, no boot sensors.
    public let usesPhone: Bool
    private var motion: PhoneMotion
    private var glide = 0.0
    private var lowest = (t: 0.0, distance: 0.0)        // last time the run still went down
    private var phonePeakAtLow = 0.0
    private var calLeft: Calibrator
    private var calRight: Calibrator
    public var iceSensitivity = 1.0
    public var edgeOffset = 0.0
    private(set) var classifier = AISwingClassifier()
    private var apex = ApexDetector()
    public var health = LinkHealth()
    public var enforceQuality = false
    public var wrongSide = false
    private var pausedAt: Double?
    private var missingData = false
    private var generous: Bool?         // as last reported
    /// Starts of the turns of this run that were rejected for a reason of their own, which says nothing about the sensors: a short fault in
    /// their samples, a mounting that was replaced, or a turn in the same direction just before.
    private var faulty = Set<Double>()
    private var lastAgainst: Double?    // start of the last turn, if the boots turned against it
    private var lastPair: Double?
    private var gaps: [(from: Double, to: Double)] = []     // of the boots, in the current run
    private var bootDifference: [Bool: [(whole: Double, flat: Double, peak: Double, start: Double)]] = [:]     // left minus right roll, by turn direction
    private var pairer = SamplePairer()
    /// From when on the mounting of a side counts, and whether an unconfirmed one was there before. Samples wait here for the other boot
    /// and come four at a time, so without it some from before the calibration would be measured with it.
    private var mounted: [Side: (since: Double, stored: Bool)] = [:]
    private var freeze: FreezeDetector
    private var segmenter: TurnSegmenter
    private var jumper: JumpDetector
    private var lift: LiftDetector
    private var slope: SlopeEstimator
    private var slopeNow = SlopeEstimator.Result()
    private(set) var buffer: [PairedSample] = []
    private var smoothLeft = BootSmoother(), smoothRight = BootSmoother()
    private var edgeTimes: [Double] = []
    private var rolls: [RollRow] = []

    private var fix: LocationFix?           // last position, with or without a speed
    private var counted: LocationFix?       // up to here the way is in the distance, nil after a gap or a jump
    private var speeds: [Double] = []
    private var now = -Double.infinity      // latest time of any input
    private var startedFromStop = false
    private var altitude: Double?
    private var runAltitude: Double?
    private var altitudeTime = -Double.infinity
    private var sink = (from: Double.infinity, t: -Double.infinity)     // last time the way went down by 1 m
    private var lastEdge = -Double.infinity
    private var levelSince: Double?, quietSince: Double?
    private var lastMove = -Double.infinity                             // last position with a speed
    /// Where and since when the rider stands. It outlasts the loss of GPS until the barometer shows that the rider has left.
    private var stopped: (from: Double, seen: Double, altitude: Double?)?
    private var stops: [(from: Double, to: Double)] = []                // earlier ones in the current run
    private var lastTick: Double?
    private var lastTrack = -1.0
    private var linkCheck = (t: -Double.infinity, good: false)

    private var pauseGate = PauseGate()
    private var excludedUntil = -Double.infinity
    private var turns: [TurnMetrics] = [], jumps: [Jump] = [], track: [TrackPoint] = []
    /// Times of the points in `track` that `trackWithoutBoots` has added.
    private var silent: [Double] = []
    private var run = RunSummary()
    private var topBefore = 0.0         // top speed of the day before this run
    // the whole session with the phone, in case no descent is recognised
    private var all = RunSummary(), allTurns: [TurnMetrics] = [], allTrack: [TrackPoint] = []
    private var samples = 0, highest: Double?
    private var finishedLifts = [FinishedRun]()
    private var liftTrack = [TrackPoint]()
    private var liftObservation: PhoneLift?
    private var previousLiftFix: LocationFix?

    /// Drain after processing events and after finish(), including days ending on a lift.
    /// No .runFinished event: a transport segment must never enter the downhill coach.
    public func takePhoneLifts() -> [FinishedRun] {
        let ready = finishedLifts
        finishedLifts = []
        return ready
    }

    private func observeLift(_ p: LocationFix) {
        guard usesPhone, live.state == .lift, isPosition(lat: p.lat, lon: p.lon),
              p.t > (liftObservation?.end ?? -.infinity) else { return }
        if liftObservation == nil { liftObservation = PhoneLift(p) }
        else { liftObservation?.record(p, after: previousLiftFix) }
        previousLiftFix = p
        // Track the GPS clock once per fix. Do not copy motion values or an older filtered speed.
        liftTrack.append(TrackPoint(t: p.t, lat: p.lat, lon: p.lon, speed: p.speed >= 0 ? p.speed : -1,
                                    alt: height(at: p.t), edgeLeft: 0, edgeRight: 0, g: 0,
                                    fixTime: p.t, accuracy: p.accuracy))
    }

    private func closeLiftObservation() {
        defer { liftObservation = nil; previousLiftFix = nil; liftTrack = [] }
        guard let ride = liftObservation, ride.seconds > 0 else { return }
        var s = RunSummary()
        s.phone = PhoneSummary()
        s.phone?.isLift = true
        s.phone?.liftSeconds = ride.seconds
        s.confirmed = false
        s.start = ride.start
        s.end = ride.end
        s.distance = ride.distance
        s.topSpeed = liftTrack.compactMap(\.knownSpeed).max() ?? 0
        finishedLifts.append(FinishedRun(summary: s, turns: [], jumps: [], track: liftTrack))
    }

    /// The rider has paused the recording. Inputs are ignored until `resume()`.
    public private(set) var isPaused = false
    private var skipped = 0.0, skippedFrom: Double?      // paused time of the phone recording

    public init(index: PisteIndex? = nil, config: FusionConfig = FusionConfig(), phone: Bool = false) {
        cfg = config
        usesPhone = phone
        motion = PhoneMotion(config: config)
        self.index = index
        calLeft = Calibrator(config: config)
        calRight = Calibrator(config: config)
        segmenter = TurnSegmenter(config: config)
        freeze = FreezeDetector(config: config)
        jumper = JumpDetector(config: config)
        lift = LiftDetector(config: config)
        slope = SlopeEstimator(index: index, config: config)
        updateCalibrationText()
    }

    /// A stored mounting. Until the sensor has agreed with it while standing still, its angles are doubtful and no turn is rated.
    /// Then `.calibrated` is reported as after a new calibration. `confirmed`: known to be right, for replays.
    public func restoreCalibration(_ m: MountCalibration, side: Side, confirmed: Bool = false) {
        if side == .left { calLeft.restore(m, confirmed: confirmed) } else { calRight.restore(m, confirmed: confirmed) }
        forgetMountDoubt()
        updateCalibrationText()
    }

    public func recalibrate() {
        live.motion = MotionAnalyzer()
        forgetMountDoubt()
        cancelSideCheck()
        mounted = [:]
        calLeft.restart()
        calRight.restart()
        updateCalibrationText()
    }

    // MARK: side check

    private var sides = (ticket: 0, open: false, peaks: [Side: Double]())
    public var checksSides: Bool { sides.open }

    /// Watches which boot moves. Only while standing. The ticket belongs to this check alone; nil: not possible now.
    public func beginSideCheck() -> Int? {
        guard !usesPhone, !isPaused, live.state == .pause, !sides.open else { return nil }
        sides = (sides.ticket + 1, true, [:])
        return sides.ticket
    }
    /// The rider set off, paused, calibrated or lost a sensor: what was seen so far says nothing about the sides.
    public func cancelSideCheck() { sides.open = false }
    /// nil if this check was cancelled. Then nothing changes, neither a doubt nor its absence.
    public func endSideCheck(_ ticket: Int) -> SideCheck? {
        guard sides.open, sides.ticket == ticket else { return nil }
        sides.open = false
        guard let l = sides.peaks[.left], let r = sides.peaks[.right] else { return .unknown }      // a silent sensor did not stand still
        let result = SideCheck.resolve(left: l, right: r)
        if result != .unknown { wrongSide = result == .swapped }
        return result
    }

    private var torso = [(Double,Double)]()
    public func chestRate(time: Double, degreesPerSecond: Double) {
        guard degreesPerSecond.isFinite, time > (torso.last?.0 ?? -.infinity) else { return }
        torso.append((time,degreesPerSecond))
        if torso.count > 600 { torso.removeFirst(100) }
    }
    public var onFoot = false
    // MARK: inputs

    /// s between a measurement and its arrival. Beyond it the values belong into the record and are no longer live, the same limit as in
    /// `TurnMetrics.justEnded(at:)`.
    public static let maxDelay = 1.0
    /// A tone marks the moment itself, so it may be no later than both links may differ.
    public static let maxToneDelay = 0.3
    /// Of the pair that is being processed, nil if the caller does not know when it arrived. Then the caller has to check the age.
    private var delay: Double?

    /// `arrival`: when these samples came, on the clock of the samples. Late ones count for the run like any other.
    public func sensor(_ received: [SensorSample], side: Side, arrival: Double? = nil) -> [Event] {
        guard !isPaused else { return [] }
        let (samples, frozenFrom) = freeze.check(received, side: side)
        if let frozenFrom { forget(from: frozenFrom, side: side) }
        if sides.open, let peak = samples.map(\.gyro.norm).max() { sides.peaks[side] = max(sides.peaks[side] ?? 0, peak) }
        // the clock was set back: these samples are later than the calibration all the same
        if let first = samples.first, let m = mounted[side], first.t < m.since { mounted[side]?.since = first.t }
        var events: [Event] = []
        if let t = received.last?.t { advance(t) }
        let speed = live.knownSpeed, accelerating = startedFromStop && speed != nil
        let descending = abs(now - altitudeTime) > 5 || lift.climbRate < cfg.runSink
        let sinking = abs(now - altitudeTime) <= 5 && lift.climbRate < cfg.blindSink
        for s in samples {
            let e: Calibrator.Event?, m: MountCalibration?
            let stored = (side == .left ? calLeft.mount : calRight.mount) != nil
            if side == .left {
                e = calLeft.process(s, speed: speed, accelerating: accelerating, descending: descending, sinking: sinking)
                m = calLeft.mount
            } else {
                e = calRight.process(s, speed: speed, accelerating: accelerating, descending: descending, sinking: sinking)
                m = calRight.mount
            }
            if e == .calibrated, let m {
                mounted[side] = (s.t, stored)
                forgetMountDoubt()
                events.append(.calibrated(side, m))
                // The first turns of the day teach the mounting. Nothing was lost in them, the measurement begins here.
                if lastPair == nil, calLeft.mount != nil, calRight.mount != nil { lastPair = s.t }
            }
        }
        updateCalibrationText()
        // Never while the rider moves by himself: a long slow bend looks like an offset. Without a speed only before the first run.
        // Nor while he turns on the spot: two sensors do not have the same offset, so what both boots show is a real turn.
        let still = !turnsOnTheSpot && (live.state == .lift || speed.map { $0 < 1.5 } ?? (live.state != .run && [calLeft, calRight].contains { $0.phase == .stand || !$0.isConfirmed }))
        if !usesPhone, still != generous { generous = still; events.append(.generousOffset(still)) }
        // the clock also runs here, because without GPS and barometer nothing else calls `tick`
        if !usesPhone, let t = received.last?.t, t - (lastPair ?? -.infinity) > 1 { live.stale = true }
        for (l, r) in pairer.add(samples, side: side) {
            guard var bl = calLeft.body(l), var br = calRight.body(r) else { continue }
            let early = [(Side.left, l.t), (.right, r.t)].compactMap { side, t in mounted[side].flatMap { t < $0.since ? $0.stored : nil } }
            if early.contains(false) { continue }
            if !early.isEmpty { bl.quality = .doubtful }
            bl.roll += edgeOffset
            br.roll += edgeOffset
            let t = (l.t + r.t) / 2
            if live.state == .run && !l.reconstructed && !r.reconstructed && !l.clockUncertain && !r.clockUncertain {
                // at the end of its range the sensor does not tell how strong the vibration was
                live.motion.sample(t, (bl.roll + br.roll) / 2, l.clipped ? nil : l.vibration,
                                   r.clipped ? nil : r.vibration, sensitivity: iceSensitivity)
            }
            delay = arrival.map { $0 - t }      // each pair by itself: a packet can be long, and one boot can be later than the other
            events += process(t: t, bl, br, measured: !l.reconstructed && !r.reconstructed)
        }
        return events
    }

    /// Both boots turn the same way, faster than what the sensor takes for its offset without the permission.
    private var turnsOnTheSpot: Bool {
        guard let l = calLeft.turning, let r = calRight.turning else { return false }
        return l * r > 0 && min(abs(l), abs(r)) > cfg.stillGyro
    }

    /// What a frozen sensor repeated is treated like packets that never came: a hole, with everything that follows from one.
    private func forget(from t: Double, side: Side) {
        health.discard(side, from: t)
        buffer.removeAll { $0.t >= t }
        if let last = lastPair, last >= t { lastPair = buffer.last?.t ?? t }
    }

    /// Motion of the iPhone, only with `phone: true`.
    public func phone(_ s: PhoneSample, arrival: Double? = nil) -> [Event] {
        // A duplicate or corrupt sample must not update filter state, elapsed time or the diagnostic counter.
        guard usesPhone, !isPaused, s.t.isFinite, samples == 0 || s.t > all.end,
              (0.5...1.5).contains(s.gravity.norm), s.rotation.norm.isFinite, s.acceleration.norm.isFinite else { return [] }
        if skippedFrom != nil || s.t - all.end > Self.maxHole { motion.breakContinuity() }
        delay = arrival.map { $0 - s.t }
        if let from = skippedFrom { skipped += max(0, s.t - from); skippedFrom = nil }
        let b = motion.push(s, speed: phoneSpeed(at: s.t) ?? 0)
        if samples == 0 { all.start = s.t }
        samples += 1
        all.end = s.t
        return process(t: s.t, b, b)
    }

    /// The last speeds with their times, the oldest first.
    private var speedLog: [(t: Double, v: Double)] = []

    /// The speed measured last at that time, never one from later. The estimate of the inclination bridges a longer gap than `knownSpeed` does.
    private func phoneSpeed(at t: Double) -> Double? {
        speedLog.last { $0.t <= t }.flatMap { t - $0.t < cfg.phoneSpeedAge ? $0.v : nil }
    }

    /// What the phone has measured since the start. Location and barometer are known only to the app.
    public var phoneCheck: PhoneCheck {
        var c = PhoneCheck()
        c.seconds = all.end - all.start - skipped; c.samples = samples; c.swings = motion.swings
        return c
    }

    /// The whole session as one run, also without a descent. nil without motion data.
    public func wholeSession() -> FinishedRun? {
        guard usesPhone, samples > 0 else { return nil }
        var s = RunSummary.phone(turns: allTurns, config: cfg)
        s.start = all.start; s.end = all.end
        if skipped > 0 { s.paused = skipped }
        s.topSpeed = all.topSpeed; s.distance = all.distance; s.descent = all.descent
        s.phone?.manual = true
        return FinishedRun(summary: s, turns: allTurns, jumps: [], track: allTrack)
    }

    /// An explicit Core Location interruption invalidates the last fix immediately,
    /// even when the next valid point will arrive inside the normal freshness window.
    public func phoneLocationLost() {
        guard usesPhone else { return }
        // An explicit interruption must split a trace even inside GPSLink.maxGap.
        closeLiftObservation()
        fix = nil
        counted = nil
        speeds.removeAll(keepingCapacity: true)
        speedLog.removeAll(keepingCapacity: true)
        live.knownSpeed = nil
        slopeNow = SlopeEstimator.Result()
        slope = SlopeEstimator(index: index, config: cfg)
        motion.breakContinuity()
        segmenter.reset()
        edgeTimes.removeAll(keepingCapacity: true)
        glide = 0
    }

    public func location(_ p: LocationFix) -> [Event] {
        guard !isPaused else { return [] }
        if usesPhone {
            // A phone recording uses one monotonic clock. Rewinding it would revive
            // an old speed and make a stale callback appear to be a new descent.
            guard p.t.isFinite, p.t > (fix?.t ?? -.infinity), (-90...90).contains(p.lat),
                  (-180...180).contains(p.lon) else { return [] }
        }
        if let old = fix {
            // Repeated or overtaken by a later one. Further back than any delay it is another clock, and everything after it still counts.
            guard p.t > old.t || old.t - p.t >= GPSLink.maxGap else { return [] }
            // Judged by the last position and not by `counted`: without a speed that one stays behind until the way is longer than its error.
            if !GPSLink.connected(old, p) { counted = nil }
        }
        guard p.speed >= 0, p.speed <= cfg.maxPlausibleSpeed else {
            speeds = []
            if usesPhone { speedLog.removeAll(keepingCapacity: true) }
            live.knownSpeed = nil
            // an impossible speed makes the position doubtful too, a missing one does not
            if p.speed < 0 { place(p) }
            let events = tick(p.t)
            if p.speed < 0 { observeLift(p); trackWithoutBoots(p) }
            return events
        }
        if let old = fix, p.t - old.t > cfg.speedAge { speeds = [] }     // no median with speeds from before the gap
        if let old = counted {
            count(GPSLink.metres(old, p), moving: p.speed > 1)      // standing still the position wanders
        }
        counted = p
        noteStop(p)
        if p.speed < 1 { startedFromStop = true } else if p.speed > 3 { startedFromStop = false }
        fix = p
        speeds.append(p.speed)
        if speeds.count > 3 { speeds.removeFirst() }
        let v = median(speeds)
        live.speed = v
        live.knownSpeed = v
        speedLog.removeAll { $0.t >= p.t }
        speedLog.append((p.t, v))
        if speedLog.count > 20 { speedLog.removeFirst() }
        advance(p.t)
        all.topSpeed = max(all.topSpeed, v)
        if live.state == .run {
            run.topSpeed = max(run.topSpeed, v)
            live.topSpeed = max(live.topSpeed, v)
        }
        slopeNow = slope.update(p, altitude: abs(p.t - altitudeTime) <= cfg.speedAge ? altitude : nil)
        let events = tick(p.t)
        observeLift(p)
        trackWithoutBoots(p)
        return events
    }

    /// A position without a speed. The way goes on, but only as far as it is longer than the error of both positions,
    /// because nobody knows whether the rider moves.
    private func place(_ p: LocationFix) {
        fix = p
        guard let old = counted else { counted = p; return }
        guard let a = old.accuracy, let b = p.accuracy, case let d = GPSLink.metres(old, p), d > a + b else { return }
        count(d, moving: true)
        counted = p
    }

    private func count(_ d: Double, moving: Bool) {
        if live.state == .run, !usesPhone || moving {
            run.distance += d
            live.distance += d
        }
        if moving { all.distance += d }
    }

    /// The boots add the points as long as they send. Without them the way is still known.
    private func trackWithoutBoots(_ p: LocationFix) {
        guard live.stale, live.state == .run, p.t > track.last?.t ?? -.infinity else { return }
        track.append(TrackPoint(t: p.t, fix: p, speed: live.knownSpeed ?? -1, alt: height(at: p.t), live: live))
        silent.append(p.t)
    }

    /// For the track, where 0 means unknown. The height from before a silence of the barometer belongs to another place.
    private func height(at t: Double) -> Double { abs(t - altitudeTime) <= HeightSource.maxAge ? altitude ?? 0 : 0 }

    public func barometer(altitude a: Double, t: Double) -> [Event] {
        guard !isPaused else { return [] }
        if usesPhone {
            guard a.isFinite, t.isFinite, t > altitudeTime else { return [] }
            if t - altitudeTime > HeightSource.maxAge { lift.forgetHeight(); glide = 0 }
        }
        altitude = a
        altitudeTime = t
        if live.knownSpeed == nil, let s = stopped {
            if let from = s.altitude { if a < from - cfg.leftStop { endStop(at: s.seen) } } else { stopped?.altitude = a }
        }
        if a <= sink.from - 1 { sink = (a, t) } else if a > sink.from + 1 { sink.from = a }
        highest = max(highest ?? a, a)
        all.descent = max(all.descent, (highest ?? a) - a)
        if live.state == .run {
            let old = runAltitude ?? a
            if a < old {
                run.descent += old - a
                live.descent += old - a
                lowest = (t, run.distance)
                if usesPhone { phonePeakAtLow = run.topSpeed }
            }
            runAltitude = min(old, a)
        }
        return tick(t)
    }

    /// Ends the session: closes the open turn and run.
    public func finish() -> [Event] {
        if usesPhone { closeLiftObservation() }
        var events: [Event] = []
        if let span = segmenter.finish() { events += closeTurn(span) }
        finishRun(at: max(run.start, turns.last?.end ?? 0, min(lastMotion, max(live.t, now))), &events)
        return events
    }

    // MARK: manual pause

    /// Closes the open run like STOP does, at its last movement. What happens until `resume()` is neither recorded nor a gap.
    /// The totals of the day and the calibration stay.
    public func pause() -> [Event] {
        guard !isPaused else { return [] }
        var events = finish()
        isPaused = true
        if samples > 0, skippedFrom == nil { skippedFrom = all.end }
        cancelSideCheck()
        let old = live.state
        live.state = .pause
        live.knownSpeed = nil; live.speed = 0
        live.prediction = nil; live.quality = nil
        live.stale = true
        if old != .pause { events.append(.state(.pause, previous: old)) }
        return events
    }

    /// Starts again as if the session had just begun: nothing from before the pause is compared with what comes now.
    public func resume() {
        guard isPaused else { return }
        isPaused = false
        live.motion = MotionAnalyzer()
        health = LinkHealth()
        apex = ApexDetector()
        pairer = SamplePairer(); mounted = [:]
        freeze = FreezeDetector(config: cfg)
        segmenter = TurnSegmenter(config: cfg)
        jumper = JumpDetector(config: cfg)
        lift = LiftDetector(config: cfg)
        slope = SlopeEstimator(index: index, config: cfg)
        slopeNow = SlopeEstimator.Result()
        buffer = []; edgeTimes = []; rolls = []; torso = []; speeds = []; speedLog = []; stops = []; gaps = []
        smoothLeft = BootSmoother(); smoothRight = BootSmoother(); fix = nil; counted = nil; stopped = nil; pausedAt = nil
        altitude = nil; runAltitude = nil; highest = nil; levelSince = nil; quietSince = nil
        lastPair = nil; lastTick = nil; linkCheck = (-.infinity, false)
        now = -.infinity; altitudeTime = -.infinity; lastEdge = -.infinity; lastMove = -.infinity
        sink = (.infinity, -.infinity)
        lowest = (0, 0)
        glide = 0
        startedFromStop = false; missingData = false; generous = nil
    }

    // MARK: processing

    /// s between two samples, beyond which nothing is said about the time between them.
    static let maxHole = 0.075

    /// Entry point for calibrated samples, also used by the tests.
    public func process(t: Double, _ left: BodySample, _ right: BodySample, measured: Bool = true) -> [Event] {
        guard !isPaused else { return [] }
        if let last = buffer.last?.t, t <= last {
            guard last - t > 0.25 else { return [] }        // jitter
            // the clock was set back: nothing measured before belongs to this time
            buffer = []
            segmenter.reset()
            apex = ApexDetector()
            jumper.reset()
            lastTrack = min(lastTrack, t - 0.1)
            if live.state == .run && !usesPhone { missingData = true }
        }
        advance(t)
        var l = left, r = right
        var events: [Event] = []
        // Both boots have to show the whole flight themselves. The phone alone cannot, and what was interpolated never happened.
        if !usesPhone, measured, live.state == .run, [l, r].allSatisfy({ $0.quality == .measured && !$0.timeDoubt }) {
            if let j = jumper.push(t: t, gLeft: l.g, gRight: r.g), linkTrusted(t) {
                jumps.append(j)
                events.append(.jump(j))
            }
        } else { jumper.reset() }
        // One step per sample, but after a hole the time that has really passed: what was measured before it soon says nothing.
        let elapsed = buffer.last.map { t - $0.t } ?? 0
        let step = elapsed > Self.maxHole ? elapsed : 1 / cfg.sampleRate
        if usesPhone, elapsed > Self.maxHole { segmenter.reset() }      // the next turn begins with a change of direction that was seen
        smoothLeft.apply(&l, dt: step, hertz: cfg.motionLowPass)
        smoothRight.apply(&r, dt: step, hertz: cfg.motionLowPass)
        if usesPhone { l.yawRate = left.yawRate; r.yawRate = right.yawRate }       // already smooth, see `PhoneMotion`

        var s = PairedSample(t: t, left: l, right: r, slopePitch: slopeNow.pitch)
        s.grade = slopeNow.beta == 0 && slopeNow.pitch == 0 ? nil : hypot(slopeNow.pitch, slopeNow.beta)
        if measured { s.rms = live.motion.energyMG; s.zcr = live.motion.crossings }
        // The mean of two angles on both sides of +-180 is near 0, so each boot has to be upright by itself.
        let upright = [l, r].allSatisfy { abs($0.roll) <= cfg.maxRoll && abs($0.pitch) <= cfg.maxPitch }
        let sure = [l, r].allSatisfy { $0.quality != .doubtful && !$0.timeDoubt && !$0.clipped }
        if measured, upright, sure, !usesPhone, live.state == .run, let peak = apex.push(s), delay ?? 0 <= Self.maxToneDelay { events.append(.apex(peak, at: t)) }
        let edges = usesPhone ? (0, 0) : (s.edgeLeft, s.edgeRight)     // the phone knows nothing about the edges
        buffer.append(s)
        let before = segmenter.lastEdgeChange
        // The display filter can fade over a longer interval, but a GPS speed held
        // through a hole cannot turn pocket movement into measured ski turns.
        let moving = !usesPhone || (speedLog.last { $0.t <= t }.map { t - $0.t <= cfg.speedAge && $0.v > cfg.runSpeed } ?? false)
        let span = segmenter.push(t: t, phi: upright && moving ? s.meanRoll : .nan)
        if segmenter.lastEdgeChange != before {
            edgeTimes.append(t)
            lastEdge = t
            events.append(.edgeChange(t: t))
        }
        if let span { events += closeTurn(span) }
        if let first = buffer.first, t - first.t > cfg.maxTurn + 2 { buffer.removeAll { t - $0.t > cfg.maxTurn + 1 } }

        live.t = t
        // here and not only at the end of a turn, because a long gap leaves no turn behind
        if !usesPhone, run.start > 0, t - (lastPair ?? run.start) > cfg.bootGap { gaps.append((lastPair ?? run.start, t)) }
        lastPair = t
        live.stale = delay ?? 0 > Self.maxDelay
        live.signedLeft = usesPhone ? 0 : s.left.roll - s.beta
        live.signedRight = usesPhone ? 0 : s.right.roll - s.beta
        live.edgeLeft = edges.0
        live.edgeRight = edges.1
        live.roll = s.meanRoll
        live.g = s.g
        if !usesPhone && live.state == .run {
            let cutoff = pauseGate.sample(t:t,g:s.g,speed:speedLog.last.flatMap { t-$0.t < 2 ? $0.v : nil } ?? (stopped == nil ? nil : 0))
            excludedUntil = pauseGate.until
            if let cutoff {
                    let before = turns.count
                    withdraw(from: cutoff, &events)
                    if turns.count != before {
                        live.turnsTotal = max(0,live.turnsTotal-(before-turns.count))
                        live.turns = turns.count
                        live.quality = turns.last?.quality
                        let s = RunSummary(turns:turns,config:cfg)
                        live.msi = s.msi
                        live.score = s.score
                        live.scoreTurns = AltoScore.warmUp(turns)
                    }

            }
        }
        if t - lastTrack >= 0.1 {
            lastTrack = t
            rolls.append(RollRow(t: t, phi: s.meanRoll))
            rolls.removeAll { t - $0.t > 10 }
            let boots = usesPhone ? nil : poses(s)
            if !live.stale, let boots { live.boots = boots; live.bootsTime = t }
            if let f = fix, !usesPhone || (0...cfg.speedAge).contains(t - f.t) {
                let p = TrackPoint(t: t, lat: f.lat, lon: f.lon, speed: live.knownSpeed ?? -1, alt: height(at: t),
                                   edgeLeft: edges.0, edgeRight: edges.1, g: s.g, fixTime: f.t, accuracy: f.accuracy, boots: boots)
                if live.state == .run {
                    // the boots were late, not silent: their points take the place of those that only knew the position
                    while let last = track.last, last.t >= t, last.t - t < 60, silent.last == last.t { track.removeLast(); silent.removeLast() }
                    track.append(p)
                }
                // The fallback recording must still reach STOP on a long day.
                // Keep the detailed first hour, then at most one new measured fix per second.
                // Full run tracks and raw journal samples are independent of this overview.
                if usesPhone, allTrack.count < 36000 || f.t - (allTrack.last?.fixTime ?? -.infinity) >= 1 {
                    allTrack.append(p)
                }
            }
        }
        return events
    }

    /// Only for the record and the display: no turn and no score depends on it.
    private func poses(_ s: PairedSample) -> BootPoses {
        // The same reasons for which a turn is not rated. The check looks at 10 s of both links, so once a second is enough.
        if enforceQuality, abs(s.t - linkCheck.t) >= 1 { linkCheck = (s.t, health.permits(s.t)) }
        let doubt = live.mountDoubt || (enforceQuality && (wrongSide || !linkCheck.good))
        func pose(_ b: BodySample) -> BootPose {
            BootPose(roll: b.roll, pitch: b.pitch, heading: b.heading, quality: doubt ? .doubtful : b.quality)
        }
        return BootPoses(left: pose(s.left), right: pose(s.right), crossSlope: s.beta)
    }

    private func closeTurn(_ span: TurnSpan) -> [Event] {
        if span.start < excludedUntil { return [] }
        // Avoid scoring across an unrecovered radio outage or a lift-rate segment. Several turns may be hidden in the hole,
        // so the phone has not measured one either.
        for i in buffer.indices.dropFirst() where buffer[i].t >= span.start && buffer[i-1].t <= span.end {
            if buffer[i].t - buffer[i-1].t > Self.maxHole {
                if usesPhone { return [] }
                if unexplained(buffer[i-1].t, buffer[i].t) > Self.maxHole { missingData = true }
                _ = calLeft.turnFinished(trusted: false); _ = calRight.turnFinished(trusted: false)
                return []
            }
        }
        guard var m = TurnAnalyzer.analyze(buffer, span: span, config: cfg), turnsAway(span) else {
            _ = calLeft.turnFinished(trusted: false); _ = calRight.turnFinished(trusted: false)
            return []
        }
        let inTurn = buffer
        buffer.removeAll { $0.t < span.end - 1.5 }
        if usesPhone {
            // the lift is recognised after half a minute, leg movements on the chair are no turns
            if lift.climbRate > 0 || live.state == .lift { return [] }
            var p = TurnMetrics()
            p.start = m.start; p.duration = m.duration; p.isRight = m.isRight
            p.gPeak = m.gPeak; p.gIntegral = m.gIntegral
            p.inclination = phoneSpeed(at: span.end).map { PhoneMotion.inclination(turn: m, samples: inTurn, speed: $0, config: cfg) }
            m = p
        }
        m.speed = live.knownSpeed ?? -1
        // First whether the data is good, then what is learned from it. A rejected turn must not move the mounting.
        let sound = usesPhone || (linkTrusted(live.t) && isSound(inTurn, span))
        let left = calLeft.turnFinished(trusted: sound), right = calRight.turnFinished(trusted: sound)
        let slippedLeft = left == .slipped, slippedRight = right == .slipped
        let corrected = (left == .corrected ? [Side.left] : []) + (right == .corrected ? [Side.right] : [])
        if !corrected.isEmpty { distrustTurns() }
        if !usesPhone, sound { checkMounting(inTurn.filter { $0.t >= span.start && $0.t <= span.end }, right: m.isRight, start: m.start) }
        let mounted = corrected.isEmpty && !slippedLeft && !slippedRight && !calLeft.slipSuspected && !calRight.slipSuspected && !live.mountDoubt
        if !usesPhone, var quality = m.quality {
            let rows = inTurn.filter { $0.t >= span.start && $0.t <= span.end }
            let rms = rows.compactMap(\.rms), zcr = rows.compactMap(\.zcr)
            // the radius cannot be told from the duration alone
            let features = m.knownSpeed == nil || live.state != .run ? nil : AISwingClassifier.features(m, rows: rows,
                rms: rms.isEmpty ? nil : median(rms), zcr: zcr.isEmpty ? nil : median(zcr))
            m.prediction = features.map(classifier.classify)
            let row = AltoScore.row(before: m, in: turns)
            if !row.isEmpty { m.consistency = 100 * clamp(1 - abs(m.duration/median(row.map(\.duration)) - 1)/0.5) }
            let upper = torso.filter { $0.0 >= m.start && $0.0 <= m.end }
            if let a = upper.first, let b = upper.last, b.0-a.0 >= m.duration*0.9,
               zip(upper,upper.dropFirst()).allSatisfy({ $0.1.0-$0.0.0 < 0.1 }) {
                let lower = inTurn.filter { $0.t >= a.0 && $0.t <= b.0 }
                let chest = zip(upper,upper.dropFirst()).reduce(0.0) { sum,pair in
                    sum + (pair.1.0-pair.0.0)*(pair.1.1+pair.0.1)/2
                }
                var boots = 0.0
                for (p,q) in zip(lower, lower.dropFirst()) {
                    boots += (q.t-p.t)*(p.left.yawRate+p.right.yawRate+q.left.yawRate+q.right.yawRate)/4
                }
                m.separationChange = abs(boots-chest)
            }
            quality.time(m, previous: row)
            quality.allow(for: m.prediction)
            // Two turns in the same direction: what was between them was no turn, or this is the second half of one. Nobody knows.
            let follows = turns.last?.isRight != m.isRight
            // One such turn is a leg that did something else, two in a row are not.
            let against = turnsAgainst(m, rows), skied = !(against && lastAgainst != nil)
            if !skied, let first = lastAgainst { distrust([first]).forEach { faulty.insert($0) } }
            lastAgainst = against ? m.start : nil
            m.reliable = mounted && sound && skied && (0.4...cfg.maxTurn).contains(m.duration) && follows
                && !rows.contains { $0.left.quality == .doubtful || $0.right.quality == .doubtful }
            m.quality = m.reliable == true ? quality : nil
            if m.reliable != true { m.withdrawEstimates(); m.prediction = nil }
            if !sound || !corrected.isEmpty || (mounted && !(follows && skied)), linkTrusted(live.t), live.state == .run { faulty.insert(m.start) }
            // only now, so that a rejected turn neither changes the model nor is shown
            if m.reliable == true, let features, rows.allSatisfy({ [$0.left, $0.right].allSatisfy { $0.quality == .measured && !$0.clipped } }) {
                classifier.learn(features)
            }
            if live.state == .run { live.quality = m.quality; live.prediction = m.prediction }
        }
        if usesPhone { allTurns.append(m) }
        var events: [Event] = [.turn(m)]
        if slippedLeft { events.append(.slipped(.left)) }
        if slippedRight { events.append(.slipped(.right)) }
        for side in corrected { if let m = side == .left ? calLeft.mount : calRight.mount { events.append(.calibrated(side, m)) } }
        if live.state == .run {
            if !usesPhone { live.motion.turn(m) }
            turns.append(m)
            live.turns = turns.count
            live.turnsTotal += 1
            if !usesPhone {
                let s = RunSummary(turns: turns, config: cfg)
                live.msi = s.msi ?? live.msi
                live.score = s.score
                live.scoreTurns = AltoScore.warmUp(turns)
            }
        }
        return events
    }

    /// Right sides and a radio link that has been good for seconds.
    private func linkTrusted(_ t: Double) -> Bool { !enforceQuality || (!wrongSide && health.permits(t)) }

    /// Whether the samples of this one turn can carry a rating. The link check looks at 10 s and does not notice what is missing in 1 s.
    private func isSound(_ samples: [PairedSample], _ span: TurnSpan) -> Bool {
        // a gap shows up one packet later, after samples whose times it makes wrong
        guard !samples.contains(where: { $0.t >= span.start && $0.t <= span.end + 0.05 && ($0.left.timeDoubt || $0.right.timeDoubt) }) else { return false }
        let rows = samples.filter { $0.t >= span.start && $0.t <= span.end }
        var missing = 0.0
        for (a, b) in zip(rows, rows.dropFirst()) {
            // one sample at the limit is a hit, a row of them hides what happened
            if [\PairedSample.left, \.right].contains(where: { a[keyPath: $0].clipped && b[keyPath: $0].clipped }) { return false }
            if b.t - a.t > 0.025 || b.left.quality == .filled || b.right.quality == .filled { missing += b.t - a.t }
        }
        return !enforceQuality || missing <= cfg.maxMissing * (span.end - span.start)
    }

    /// Whether the way changed its direction, or the edges alone moved. `leastArc` and `longTurnRate` say how much is needed.
    private func turnsAway(_ span: TurnSpan) -> Bool {
        let length = span.end - span.start
        guard !usesPhone || length > cfg.plainTurn else { return true }
        var arc = 0.0, edge = 0.0
        for (a, b) in zip(buffer, buffer.dropFirst()) where a.t >= span.start && b.t <= span.end {
            arc += (a.left.yawRate + a.right.yawRate) / 2 * (b.t - a.t)
            edge = max(edge, abs(a.meanRoll))
        }
        return length > cfg.plainTurn ? abs(arc) >= cfg.longTurnRate * length : abs(arc) >= cfg.leastArc || edge >= cfg.clearEdge
    }

    /// The boots lean to one side and turn to the other. Who skis forwards leans into the turn. Skiing backwards or a mounting the wrong
    /// way round looks like this, and then left and right would be mixed up.
    private func turnsAgainst(_ m: TurnMetrics, _ rows: [PairedSample]) -> Bool {
        var arc = 0.0
        for (a, b) in zip(rows, rows.dropFirst()) { arc += ((b.left.yawMeasured ?? 0) + (b.right.yawMeasured ?? 0)) / 2 * (b.t - a.t) }
        return (m.isRight ? arc : -arc) > cfg.leastArc
    }

    /// A crooked sensor shows the same difference between the boots all the time. An A-frame does as well while the edges hold, because
    /// the outside ski always tips more, but it is gone when the skis pass through flat. Only the snowplough keeps it there too: then
    /// both boots stand on their inside edges, and nobody tips them much in it.
    /// Two sensors that are crooked in the same way cannot be told from a skier who prefers one side.
    private func checkMounting(_ rows: [PairedSample], right: Bool, start: Double) {
        let peak = rows.map { abs($0.meanRoll) }.max() ?? 0
        let flat = rows.filter { abs($0.meanRoll) < 0.25 * peak }
        guard !flat.isEmpty else { return }
        func difference(_ rows: [PairedSample]) -> Double { mean(rows.map { $0.left.roll - $0.right.roll }) }
        bootDifference[right, default: []].append((difference(rows), difference(flat), peak, start))
        if bootDifference[right]!.count > 5 { bootDifference[right]!.removeFirst() }
        guard let a = bootDifference[true], let b = bootDifference[false],
              min(a.count, b.count) >= cfg.mountDoubtTurns else { return }
        let whole = (median(a.map(\.whole)) + median(b.map(\.whole))) / 2, flatly = (median(a.map(\.flat)) + median(b.map(\.flat))) / 2
        let wedge = flatly > 0 && median((a + b).map(\.peak)) < cfg.wedgeEdge
        let before = live.mountDoubt
        live.mountDoubt = min(abs(whole), abs(flatly)) > cfg.mountDoubtAngle && whole * flatly > 0 && !wedge
        guard live.mountDoubt, !before else { return }
        // the turns that showed it were measured with the same crooked sensor
        let shown = (a + b).filter { min(abs($0.whole), abs($0.flat)) > cfg.mountDoubtAngle && $0.whole * whole > 0 && $0.flat * whole > 0 }
        distrust(Set(shown.map(\.start)))
    }

    /// The mounting from the first turns was wrong and has just been replaced. What was measured with it stays in the record without
    /// a rating, and it says nothing against the turns to come. The open turn began with the old angles.
    private func distrustTurns() {
        forgetMountDoubt()
        distrust(Set(turns.map(\.start))).forEach { faulty.insert($0) }
        for i in buffer.indices { buffer[i].left.quality = .doubtful }
    }

    /// Takes the rating from turns that are part of the run already. Returns the ones that had one.
    @discardableResult
    private func distrust(_ starts: Set<Double>) -> [Double] {
        turns.indices.compactMap { i in
            guard starts.contains(turns[i].start), turns[i].reliable == true else { return nil }
            turns[i].reliable = false; turns[i].quality = nil; turns[i].prediction = nil; turns[i].withdrawEstimates()
            return turns[i].start
        }
    }

    private func forgetMountDoubt() {
        bootDifference = [:]
        live.mountDoubt = false
    }

    /// Forgets the speed when it is too old. Every input calls this, because any of them can be the only one left.
    private func advance(_ t: Double) {
        // inputs arrive a little out of order, but one wrong time in the future must not stop this clock
        if t > now || now - t > 1 { now = t }
        if let last = speedLog.last, abs(now - last.t) > cfg.speedAge { live.knownSpeed = nil; slopeNow = SlopeEstimator.Result() }
    }

    private func tick(_ t: Double) -> [Event] {
        advance(t)
        if usesPhone, lastPair == nil { lastPair = t }       // the motion data have a second to begin
        if t - (lastPair ?? -.infinity) > 1 { live.stale = true }
        guard let last = lastTick else { lastTick = t; return [] }
        guard t - last >= 1 else { return [] }
        lastTick = t
        edgeTimes.removeAll { t - $0 > 10 }
        rolls.removeAll { t - $0.t > 10 }
        let sd = standardDeviation(rolls.map(\.phi))
        var onLift = false
        if live.knownSpeed != nil, let f = fix, let index { onLift = index.isOnLift(f, distance: cfg.liftLineDistance, course: cfg.liftCourse) }
        let old = lift.state
        var changes = edgeTimes.count, variance = sd * sd
        if usesPhone {
            // a leg moves on the chair as well, but nobody skis uphill for half a minute
            if t - altitudeTime > HeightSource.maxAge { lift.forgetHeight(); glide = 0 }
            // An already identified cabin may go downhill. A swinging phone there
            // cannot restart a run while the mapped lift line and course still match.
            if lift.climbRate > cfg.liftClimb || (old == .lift && onLift) { changes = 0; variance = 0 }
        }
        if usesPhone || live.stale {
            // Straight gliding is a run too, riding a lift down is not. Without boot data nobody knows about the turns.
            let sinking = lift.climbRate < cfg.runSink && (live.knownSpeed ?? 0) > cfg.runSpeed && !onLift
            glide = sinking ? glide + min(t - last, 5) : 0
            if glide >= cfg.glideSeconds { changes = max(changes, 2) }
        } else { glide = 0 }
        // Reject low-speed approaches on foot without suppressing a moving chair.
        let walking = onFoot && (live.knownSpeed ?? 0) < 3 && live.state == .pause
        // Whoever stood when the speed got lost still stands. That ends the run, but `phase` stays uncertain.
        let speed = walking ? 0 : live.knownSpeed ?? (stopped == nil ? nil : 0)
        let quietEnd = quietEnd(t, still: variance < 4 && changes == 0)
        let currentHeight = usesPhone && t - altitudeTime > HeightSource.maxAge ? nil : altitude
        let new = lift.step(altitude: walking ? nil : currentHeight, speed: speed, rollVariance: variance,
                            edgeChanges: walking ? 0 : changes, onLiftLine: !walking && onLift, dt: min(t - last, 5), quickLift: !usesPhone,
                            quiet: quietEnd != nil)
        let over = new == .pause && old == .run && quietEnd != nil
        if over { pausedAt = nil } else if new == .pause, run.start > 0 {
            if pausedAt == nil { pausedAt = t }
            if let pausedAt, t-pausedAt >= 30 {
                var events: [Event] = []
                let end = usesPhone ? min(pausedAt, stopped?.from ?? pausedAt) : pausedAt
                finishRun(at: max(run.start, end), &events)
                return events
            }
        } else { pausedAt = nil }
        guard new != old else { return [] }
        cancelSideCheck()
        if new == .lift || (new == .run && run.start == 0) { live.motion = MotionAnalyzer() }
        apex = ApexDetector()
        jumper.reset()
        live.prediction = nil
        live.quality = nil
        if usesPhone && old == .lift { closeLiftObservation() }
        live.state = new
        live.t = max(live.t, t)
        var events: [Event] = []
        if new == .lift { finishRun(at: t, &events) }
        if over, let quietEnd { finishRun(at: max(run.start, quietEnd), &events) }
        if new == .run, run.start == 0 {
            run.start = t
            topBefore = live.topSpeed
            runAltitude = currentHeight
            lowest = (t, 0)
            if usesPhone { phonePeakAtLow = 0 }
        }
        events.append(.state(new, previous: old))
        return events
    }

    // MARK: standing and the end of a run

    private func noteStop(_ p: LocationFix) {
        if p.speed < 1 {
            if stopped == nil { stopped = (p.t, p.t, altitude) } else { stopped?.seen = p.t }
        } else {
            lastMove = p.t
            if let s = stopped { endStop(at: p.t - s.seen > cfg.speedAge ? s.seen : p.t) }
        }
    }

    private func endStop(at t: Double) {
        if let s = stopped, run.start > 0 { stops.append((s.from, t)) }
        stopped = nil
    }

    /// The seconds of a time span in which the rider was not known to stand. Nothing is missing from a boot that is
    /// silent while standing.
    private func unexplained(_ from: Double, _ to: Double) -> Double {
        let all = stops + (stopped.map { [(from: $0.from, to: Double.infinity)] } ?? [])
        return max(0, to - from) - all.reduce(0) { $0 + max(0, min(to, $1.to) - max(from, $1.from)) }
    }

    /// The last movement that any sensor has shown.
    private var lastMotion: Double { stopped?.from ?? max(lastEdge, sink.t, lastMove) }

    /// Without a speed the barometer tells that a run is over, faster if the boots are still or silent.
    /// Returns the time of the last movement, nil while the run goes on or nobody can tell.
    private func quietEnd(_ t: Double, still: Bool) -> Double? {
        guard live.state == .run, live.knownSpeed == nil, t - altitudeTime < 3,
              abs(lift.climbRate) < cfg.quietClimb else { levelSince = nil; quietSince = nil; return nil }
        let level = levelSince ?? t
        levelSince = level
        quietSince = still || live.stale ? quietSince ?? t : nil
        if let quietSince, t - quietSince >= cfg.quietSeconds { return min(lastMotion, quietSince) }
        // the boots move, but these are steps and no turns
        return t - level >= cfg.levelSeconds ? min(max(sink.t, lastMove), level) : nil
    }

    /// Takes the turns with `end >= from` out of the run. One of `events`, which nobody has seen yet, just disappears.
    private func withdraw(from: Double, _ events: inout [Event]) {
        let count = turns.count
        turns.removeAll { $0.end >= from }
        guard turns.count != count else { return }
        if usesPhone { allTurns.removeAll { $0.end >= from } }
        let sent = events.count
        events.removeAll { if case .turn(let m) = $0 { return m.end >= from } else { return false } }
        if count - turns.count > sent - events.count { events.append(.withdrawn(from: from)) }
    }

    private func finishRun(at t: Double, _ events: inout [Event]) {
        defer {
            missingData = false; gaps = []; stops = []; pausedAt = nil; pauseGate = PauseGate(); excludedUntil = -.infinity
            turns = []; jumps = []; track = []; silent = []; faulty = []; lastAgainst = nil
            run = RunSummary()
            live.turns = 0
            live.score = nil; live.scoreTurns = 0
        }
        var end = t
        if !usesPhone, live.state == .lift, run.start > 0, lowest.t > run.start {
            // Exclude the ascent used to confirm the lift, including its GPS samples.
            end = min(t,lowest.t + 1)
            track.removeAll { $0.t > end }
            live.distance -= max(0,run.distance-lowest.distance)
            run.distance = lowest.distance
            if let peak = track.compactMap(\.knownSpeed).max() { run.topSpeed = peak }
        }
        if usesPhone, run.start > 0 {
            // STOP on a traverse or after a height outage must keep the GPS and turns
            // beyond the last low point. Trim only when there is evidence of ascent.
            let ascending = lift.climbRate > cfg.liftClimb && (altitude ?? 0) > (runAltitude ?? .infinity) + cfg.leftStop
            if (live.state == .lift || ascending), lowest.t > run.start, lowest.t <= t {
                end = min(t, lowest.t + 2)
                live.distance -= run.distance - lowest.distance
                run.distance = lowest.distance
                run.topSpeed = phonePeakAtLow
                live.topSpeed = max(topBefore, run.topSpeed)
            }
            let before = turns.count
            withdraw(from: end.nextUp, &events)
            track.removeAll { $0.t > end }
            live.turnsTotal -= before - turns.count
        }
        if !usesPhone {
            let count = turns.count
            withdraw(from: end.nextUp, &events)
            live.turnsTotal -= count - turns.count
            jumps.removeAll { $0.t > end }
            track.removeAll { $0.t > end }
        }
        guard run.start > 0, !turns.isEmpty || run.descent >= cfg.minDescent else { return }
        var s = usesPhone ? RunSummary.phone(turns: turns, config: cfg) : RunSummary(turns: turns, config: cfg)
        if !usesPhone, gaps.contains(where: { unexplained($0.from, min($0.to, end)) > cfg.bootGap })
            || unexplained(max(lastPair ?? 0, run.start), end) > cfg.bootGap { missingData = true }
        if !usesPhone, turns.isEmpty {
            // the way down is known, the technique is not, and nobody knows if it was on skis: see `countsInTotals`
            s.hasGap = true
            live.distance -= run.distance
            live.descent -= run.descent
            live.topSpeed = topBefore
        }
        if enforceQuality && !usesPhone && (wrongSide || missingData || !enoughRated) {
            s.quality = nil; s.msi = nil; s.score = nil; s.hasGap = true
        }
        s.start = run.start
        s.end = end
        s.topSpeed = run.topSpeed
        s.distance = run.distance
        s.descent = run.descent
        events.append(.runFinished(FinishedRun(summary: s, turns: turns, jumps: jumps, track: track)))
    }

    /// Whether the rated turns can stand for the run. A turn with a short fault in its own samples is left out by itself and says
    /// nothing about the others, so it does not count against them. Every other rejection speaks against the sensors as a whole.
    private var enoughRated: Bool {
        let rated = turns.filter { $0.reliable == true }.count
        let judged = turns.filter { $0.reliable == true || !faulty.contains($0.start) }.count
        return rated >= 6 && rated * 100 >= judged * 95 && rated * 2 >= turns.count
    }

    private func updateCalibrationText() {
        live.calibration[.left] = CalibrationStatus(text: calLeft.text, progress: calLeft.progress)
        live.calibration[.right] = CalibrationStatus(text: calRight.text, progress: calRight.progress)
    }
}
