import Foundation

public enum Side: String, Codable, Sendable, CaseIterable { case left, right }

/// One decoded IMU sample. acc in m/s^2, gyro in rad/s (raw, bias not removed), q sensor -> world.
public struct SensorSample: Sendable {
    public var t: Double
    public var q: Quat
    public var acc: Vec3
    public var gyro: Vec3
    public var still: Bool
    public var vibration: UInt16?
    public var reconstructed = false
    public var lowRate = false
    /// The offset between the sensor and the phone clock is not settled yet.
    public var clockUncertain = false
    /// The sensor has not learned the offset of its gyroscope yet. Its angles may be off by 20 deg and more on snow, because it follows
    /// gravity only slowly there: 1 deg/s of offset is as much as 0.35 rad of lean at its gain of 0.05.
    public var offsetUnknown = false
    /// The sensor skipped readings shortly before this sample. Only the first sample of a packet carries a time, the others are
    /// numbered on from it, so the times in the packet before may be wrong by as much as was skipped.
    public var afterTimeGap = false
    /// s that the sensor skipped, on every sample of that packet. How the boot turned meanwhile is missing in its angles from then on.
    public var skipped = 0.0
    /// The acceleration (16 g) or the rate (2000 deg/s) is at the end of the range, so the true value is unknown.
    public var clipped: Bool {
        [acc.x, acc.y, acc.z].contains { abs($0) >= 15.95 * 9.80665 } || [gyro.x, gyro.y, gyro.z].contains { abs($0) * deg >= 1995 }
    }
    public init(t: Double, q: Quat, acc: Vec3, gyro: Vec3, still: Bool = false) {
        self.t = t; self.q = q; self.acc = acc; self.gyro = gyro; self.still = still
    }
}

/// Sample in the ski frame B (x forward, y left, z up). Angles in degrees, rates in deg/s.
public struct BodySample: Sendable {
    public var roll = 0.0
    public var pitch = 0.0      // minus the stand baseline
    public var yawRate = 0.0
    public var linY = 0.0
    public var linX = 0.0       // m/s^2, gravity removed
    public var g = 1.0
    /// Of the long axis in the sensor's own world, positive to the right, see `BootPose.heading`.
    public var heading: Double?
    public var quality = BootPose.Quality.measured
    /// The time of this or of the samples just before it is not certain.
    public var timeDoubt = false
    public var clipped = false
    /// `g` with its direction, in the sensor's own world. nil if only the length is known.
    var load: Vec3?
    /// `linY` with the vibration, which tells something about the snow. Set by `BootSmoother`.
    var shakeY = 0.0
    /// Turn rate as measured. Only for adding it up: `yawRate` comes a tenth of a second later than the angles.
    var yawMeasured: Double?
    public init(roll: Double = 0, pitch: Double = 0, yawRate: Double = 0, linX: Double = 0, g: Double = 1) {
        self.roll = roll; self.pitch = pitch; self.yawRate = yawRate; self.linX = linX; self.g = g
    }
}

/// How far the angles of a sensor may be off because the sensor itself has missed readings. A packet lost on the way does no harm to them:
/// the sensor has gone on counting. While it skips readings nobody follows the boot, and on snow the error stays, because the sensor
/// hardly follows gravity there. Nothing is corrected here, the turning in the gap is unknown. The rate around it says how much it may be.
/// Only gravity while standing shows that the angles are right again, whatever the sensor does to get there.
struct AttitudeDoubt: Sendable {
    /// deg, the parts of several gaps add up like independent errors
    private(set) var error = 0.0
    private var before = Vec3(), after = Vec3(), n = 0.0, open = 0.0
    private var quiet = true, stirred = false
    private var pull = Vec3(), calm = 0.0, count = 0.0, lastT: Double?

    mutating func add(_ s: SensorSample, bias: Vec3, _ cfg: FusionConfig) {
        guard s.q.isUnit, !s.reconstructed else { return }
        // in the sensor's own world. Turning about its vertical does not change how far the boot is tipped
        var rate = s.q.matrix * (s.gyro - bias) * deg
        rate.z = 0
        let still = abs(s.acc.norm / cfg.g - 1) < cfg.accelError && (s.gyro - bias).norm * deg < cfg.standGyro
        defer { quiet = still }
        if s.skipped > 0 {
            if n == 0 { open = error; stirred = !quiet }
            after = after + rate; n += 1
            stirred = stirred || !still
            // the rate on both sides says little about a longer gap: a boot that tips over and back may turn at neither end
            let missed = s.skipped * max(before.norm, (after * (1 / n)).norm) + (stirred ? cfg.tippingChange / 2 * s.skipped * s.skipped : 0)
            error = (open * open + missed * missed).squareRoot()
            clearCalm(); lastT = s.t
            return
        }
        // about the last packet, so that the shaking of the ski counts less
        before = n > 0 ? after * (1 / n) : before + (rate - before) * 0.25
        after = Vec3(); n = 0
        let dt = s.t - (lastT ?? s.t)
        lastT = s.t
        guard error > 0 else { return }
        guard dt >= 0, dt <= (s.lowRate ? 0.16 : cfg.stillHole), still else {
            clearCalm()
            return
        }
        pull = pull + s.q.matrix * s.acc
        calm += dt; count += 1
        guard calm >= 1 else { return }
        if (pull * (1 / count)).unit.angle(to: Vec3(0, 0, 1)) <= cfg.attitudeAgrees { error = 0 }
        clearCalm()
    }
    private mutating func clearCalm() { pull = Vec3(); calm = 0; count = 0 }
}

/// Takes the vibration out of everything that stands for a movement of the skier. A ski on snow shakes the boot with 0.5 to 1 g and
/// 30 to 60 deg/s, more than the turn itself does, and the sensor sends every fourth of its measurements without averaging them.
/// The angles are not filtered: they come from the fusion in the sensor.
struct BootSmoother: Sendable {
    /// Two passes: turn rate, forward, to the side, and the load as a vector. The length of a shaken vector is always too long.
    private var passes: [[Double]] = []

    mutating func apply(_ b: inout BodySample, dt: Double, hertz: Double) {
        b.shakeY = b.linY
        b.yawMeasured = b.yawRate
        let load = b.load ?? Vec3(0, 0, b.g)
        var x = [b.yawRate, b.linX, b.linY, load.x, load.y, load.z]
        if passes.isEmpty { passes = [x, x] }
        let k = 1 - exp(-2 * .pi * hertz * dt)
        for p in passes.indices {
            for i in x.indices { passes[p][i] += k * (x[i] - passes[p][i]) }
            x = passes[p]
        }
        b.yawRate = x[0]; b.linX = x[1]; b.linY = x[2]
        b.g = Vec3(x[3], x[4], x[5]).norm
    }
}

/// Collects rates perpendicular to the vertical axis and returns the main rotation axis.
struct AxisEstimator: Sendable {
    let z: Vec3
    let e1: Vec3
    let e2: Vec3
    private(set) var count = 0
    private var c11 = 0.0, c12 = 0.0, c22 = 0.0

    init(z: Vec3) {
        self.z = z
        let helper = abs(z.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
        e1 = (helper - z * helper.dot(z)).unit
        e2 = z.cross(e1)
    }

    mutating func add(_ w: Vec3) {
        let a = w.dot(e1), b = w.dot(e2)
        c11 += a * a; c12 += a * b; c22 += b * b
        count += 1
    }

    /// Axis (sign undefined) and eigenvalue ratio.
    var result: (axis: Vec3, ratio: Double) {
        let m = (c11 + c22) / 2
        let d = (((c11 - c22) / 2) * ((c11 - c22) / 2) + c12 * c12).squareRoot()
        let phi = 0.5 * atan2(2 * c12, c11 - c22)
        return (e1 * cos(phi) + e2 * sin(phi), (m + d) / max(m - d, 1e-9))
    }
}

/// The long axis of the boot from the way a skier moves: who leans to the right turns to the right. The horizontal direction in which
/// the sensor leans together with the turn rate is the lateral axis, and the way forward follows from it without a second measurement.
/// The gyroscope alone cannot tell it on snow: flexing and vibration turn the boot about the lateral axis as fast as the turns
/// roll it, on real legs with a ratio of 2 to 3 instead of the 4 that a clear axis needs. The lean has gravity behind it.
struct LeanAxis: Sendable {
    /// Means of 0.25 s: the vertical in the sensor and the rate to the right in deg/s.
    private struct Row: Sendable { var up: Vec3; var right: Double }
    struct Result { var x: Vec3; var error: Double; var lean: Double }

    private static let step = 0.25, block = 4, longest = 160
    private var rows: [Row] = []
    private var up = Vec3(), right = 0.0, n = 0.0, seconds = 0.0

    var count: Int { rows.count }

    mutating func add(up u: Vec3, right r: Double, dt: Double) {
        up = up + u; right += r; n += 1; seconds += dt
        guard seconds >= Self.step else { return }
        rows.append(Row(up: up * (1 / n), right: right / n))
        if rows.count > Self.longest { rows.removeFirst(Self.block) }
        clearStep()
    }
    /// What was measured before a hole does not belong to the same quarter second as what comes after it.
    mutating func clearStep() { up = Vec3(); right = 0; n = 0; seconds = 0 }

    mutating func append(_ other: LeanAxis) {
        rows += other.rows
        if rows.count > Self.longest { rows.removeFirst(rows.count - Self.longest) }
    }

    /// Changes of the turning direction, with 5 deg/s on both sides.
    private var changes: Int {
        var side = 0, count = 0
        for r in rows {
            let s = r.right > 5 ? 1 : r.right < -5 ? -1 : 0
            guard s != 0, s != side else { continue }
            if side != 0 { count += 1 }
            side = s
        }
        return count
    }

    /// 0...1, how much of the needed riding has been seen.
    func progress(_ cfg: FusionConfig) -> Double {
        min(clamp(Double(rows.count) * Self.step / cfg.leanSeconds), clamp(Double(changes) / Double(cfg.leanChanges)))
    }

    /// nil until several turns to both sides agree on one axis.
    func result(z: Vec3, _ cfg: FusionConfig) -> Result? {
        guard progress(cfg) >= 1 else { return nil }
        let count = Double(rows.count)
        let tilt = rows.map { $0.up - z * $0.up.dot(z) }
        let middle = tilt.reduce(Vec3(), +) * (1 / count), straight = mean(rows.map(\.right))
        let parts = zip(tilt, rows).map { ($0 - middle) * ($1.right - straight) }
        let sum = parts.reduce(Vec3(), +)
        guard sum.norm > 0 else { return nil }
        let y = sum.unit, across = z.cross(y)
        // blocks of a second, because neighbouring quarters of a second say the same
        var scatter = 0.0
        for i in stride(from: 0, to: parts.count, by: Self.block) {
            let s = parts[i..<min(i + Self.block, parts.count)].reduce(Vec3(), +).dot(across)
            scatter += s * s
        }
        let error = atan(scatter.squareRoot() / sum.norm) * deg
        let lean = (tilt.reduce(0) { $0 + pow(($1 - middle).dot(y), 2) } / count).squareRoot() * deg
        let rate = (rows.reduce(0) { $0 + pow($1.right - straight, 2) } / count).squareRoot()
        guard error < cfg.leanError, lean > cfg.leanLeast, rate > cfg.leanRate,
              sum.norm / count * deg > cfg.leanCorrelation * lean * rate else { return nil }
        return Result(x: y.cross(z), error: error, lean: lean)
    }

    /// The same from a few turns of a boot whose vertical is known: only a direction, to decide between two axes. nil without a clear lean.
    func direction(z: Vec3, _ cfg: FusionConfig) -> Vec3? {
        let sum = rows.reduce(Vec3()) { $0 + ($1.up - z * $1.up.dot(z)) * $1.right }
        guard !rows.isEmpty, sum.norm / Double(rows.count) * deg > cfg.leanLeast * cfg.leanRate else { return nil }
        return sum.unit.cross(z)
    }
}

public struct MountCalibration: Codable, Equatable, Sendable {
    public var rBS: Mat3
    public var theta0: Double
    public init(rBS: Mat3, theta0: Double) { self.rBS = rBS; self.theta0 = theta0 }
    /// A right-handed rotation with a possible lean. Anything else is damaged and gives plausible but wrong angles.
    /// The factory default (identity) is a rotation too: `MosProtocol.decodeCalibration` treats it as not calibrated.
    public var isValid: Bool {
        let (x, y, z) = (rBS.r0, rBS.r1, rBS.r2)
        guard rBS.array.allSatisfy(\.isFinite), theta0.isFinite, abs(theta0) <= 45 else { return false }
        return [x, y, z].allSatisfy { abs($0.norm - 1) < 0.01 }
            && [x.dot(y), y.dot(z), z.dot(x)].allSatisfy { abs($0) < 0.01 } && x.cross(y).dot(z) > 0
    }
    static func matrix(x: Vec3, z: Vec3) -> Mat3 {
        let zn = z.unit
        let xn = (x - zn * x.dot(zn)).unit
        return Mat3(xn, zn.cross(xn), zn)
    }
}

/// Automatic mounting calibration of one sensor.
public struct Calibrator: Sendable {
    public enum Phase: String, Sendable {
        case stand = "Stand still …"
        case ride = "Start skiing …"
        case done = "Calibrated"
    }
    /// `corrected`: the axis found in the first turns was wrong, what was measured with it does not count.
    public enum Event: Equatable, Sendable { case calibrated, corrected, slipped }

    public private(set) var phase = Phase.stand
    public private(set) var mount: MountCalibration?
    public private(set) var gyroBias = Vec3()
    /// 0...1 over the whole procedure, for the UI.
    public var progress: Double {
        switch phase {
        case .stand: return 0.3 * clamp(stillTime / cfg.stillSeconds)
        case .ride: return 0.3 + 0.7 * min(lean.progress(cfg), 0.95)
        case .done: return isConfirmed && !offsetUnknown ? 1 : 0.95
        }
    }
    /// Turn rate of the boot about the vertical, deg/s, positive to the left, mean of about a second. nil until the offset is known.
    private(set) var turning: Double?

    /// Shown in the app.
    public var text: String {
        if phase != .stand, offsetUnknown { return Phase.stand.rawValue }
        return phase == .done && !isConfirmed ? "Stand still on level ground …" : phase.rawValue
    }
    /// What the sensor said last about its own offset.
    private var offsetUnknown = false

    private let cfg: FusionConfig
    private var z = Vec3(0, 0, 1)
    private var energy = 0.0
    private var referenceZ: Vec3?
    private var biasKnown = false
    private var stillTime = 0.0
    private var sumA = Vec3(), sumW = Vec3(), n = 0.0
    private var lastT: Double?
    private var turnAxis: AxisEstimator?
    /// Of the ride before the mounting is known, then of the accepted turns since the last decision, and of the open turn.
    private var lean = LeanAxis(), turnLean = LeanAxis(), oddLean = LeanAxis()
    private var oddAxes: [Vec3] = []
    /// A clear lean that contradicts the mounting. A second one has to agree with it.
    private var otherAxis: Vec3?
    /// How often a clear lean has shown the axis, 0 if it was found in turns with little lean. In a snowplough the boots point
    /// inwards, so the axis found there is not yet the one of the boot.
    private var support = 0
    private var windowStart: Quat?
    /// Something was missing or uncertain since the last turn, so the axis of this one proves nothing.
    private var turnBroken = false
    /// The mounting was measured or checked while standing, and the sensor has not been away since. Without it the angles
    /// are shown as doubtful and no turn is rated.
    public private(set) var isConfirmed = false
    /// The sensor has missed so much turning that its angles may be clearly wrong. They are doubtful until it has stood still.
    public var attitudeDoubtful: Bool { attitude.error > cfg.attitudeError }
    private var attitude = AttitudeDoubt()
    /// The last turns disagree with the mounting, not yet often enough to drop it. Their angles are not trustworthy.
    public var slipSuspected: Bool { !oddAxes.isEmpty || otherAxis != nil }

    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    /// Start with a stored mounting. It counts only after a moment of standing still that agrees with it, reported as `.calibrated`.
    /// `confirmed` skips that for a mounting that is known to be right. A damaged one is not used: the sensor has to be calibrated again.
    public mutating func restore(_ m: MountCalibration, confirmed: Bool = false) {
        guard m.isValid else { restart(); return }
        mount = m
        z = m.rBS.r2
        referenceZ = z
        turnAxis = AxisEstimator(z: z)
        forgetTurns()
        support = 2
        turnBroken = false
        clearWindow()
        phase = .done
        isConfirmed = confirmed
    }

    public mutating func restart() {
        let bias = gyroBias, known = biasKnown, doubt = attitude
        self = Calibrator(config: cfg)
        attitude = doubt                // of the sensor, not of the mounting
        gyroBias = bias
        biasKnown = known
    }

    /// The turn direction comes from the gyro rate about the world vertical, which does not depend on the mounting.
    /// GPS course is about 1 s late and sampled at 1 Hz: with short turns it is in antiphase and flips the axis.
    /// accelerating: true while the speed rises from below 1 to above 3 m/s.
    /// speed: nil if unknown. That is no proof of standing, so the gyro offset is not learned from it.
    /// descending: false if the way is known not to go down. Skating steps, walking and legs on the chair also lean and turn.
    /// sinking: the height alone shows a descent. It stands in for the speed while that is unknown, otherwise nobody without GPS
    /// would ever be calibrated.
    public mutating func process(_ s: SensorSample, speed: Double?, accelerating: Bool = false, descending: Bool = true, sinking: Bool = false) -> Event? {
        attitude.add(s, bias: gyroBias, cfg)
        // an uncertain time is not remembered, so that the next certain one shows the whole gap
        guard s.q.isUnit, !s.clockUncertain else { dropEvidence(); return nil }
        let gap = s.t - (lastT ?? s.t)
        let discontinuity = gap <= 0 || gap > (s.lowRate ? 0.16 : 0.065)
        // One or two lost packets do not end a standstill: nobody lifts a foot and puts it back in that time, and the window is checked for turning.
        if discontinuity, gap <= 0 || gap > cfg.stillHole { clearWindow() }
        if discontinuity { lean.clearStep(); turnLean.clearStep(); turnBroken = turnBroken || lastT != nil }
        if abs(gap) > cfg.bootGap { dropEvidence() }
        if abs(gap) > cfg.remountGap {
            if phase == .ride { restart() }
            isConfirmed = false
        }
        if s.afterTimeGap || s.clipped { clearWindow(); turnBroken = true }
        if attitudeDoubtful { turnBroken = true }
        let dt = discontinuity ? 0 : clamp(gap, 0, s.lowRate ? 0.11 : 0.02)
        lastT = s.t
        offsetUnknown = s.offsetUnknown
        if biasKnown {
            let rate = (s.gyro - gyroBias).dot(s.q.matrix.r2) * deg
            turning = turning.map { $0 + (1 - exp(-dt)) * (rate - $0) } ?? rate
        }
        if s.reconstructed { return nil }        // no measurement, so it neither teaches anything nor ends a standstill
        let agreed = updateStill(s, dt, allowAlignment: speed.map { $0 < 1.5 || ($0 < 12 && !accelerating) } ?? !accelerating,
                    standing: speed.map { $0 < 1.5 } ?? false,
                                 mayRest: speed.map { $0 < 1.5 } ?? !accelerating)
        if agreed { return .calibrated }
        guard phase != .stand else { return nil }
        let w = s.gyro - gyroBias
        if phase == .done { turnAxis?.add(w) }
        guard speed.map({ $0 > cfg.axisMinSpeed }) ?? sinking, descending, !s.lowRate else { return nil }
        let up = s.q.matrix.r2, right = -w.dot(up) * deg
        guard phase == .ride else {
            turnLean.add(up: up, right: right, dt: dt)
            return nil
        }
        let before = lean.count
        lean.add(up: up, right: right, dt: dt)
        guard lean.count != before, lean.count % 4 == 0, let found = lean.result(z: z, cfg) else { return nil }
        // z comes from standing, so the shaft lean is part of the matrix and theta0 is 0 by construction
        mount = MountCalibration(rBS: MountCalibration.matrix(x: found.x, z: z), theta0: 0)
        turnAxis = AxisEstimator(z: z)
        referenceZ = z
        forgetTurns()
        support = found.lean < cfg.leanClear ? 0 : 1
        isConfirmed = true
        turnBroken = false
        phase = .done
        return .calibrated
    }

    /// Call after every turn: slow refinement and slip detection. `trusted` false: the turn was rejected for its data and
    /// must change nothing here.
    public mutating func turnFinished(trusted: Bool = true) -> Event? {
        let seen = turnLean, rates = turnAxis
        defer { turnBroken = false; turnLean = LeanAxis() }
        guard phase == .done, let m = mount, let rates else { return nil }
        turnAxis = AxisEstimator(z: z)
        guard trusted, !turnBroken else { return nil }
        if let event = learn(seen, m) { return event }
        guard phase == .done, let x0 = mount?.rBS.r0 else { return nil }
        let (axis, ratio) = rates.result
        guard ratio > cfg.axisRatio, rates.count > 30 else { return nil }
        let x = axis.dot(x0) < 0 ? axis * -1 : axis
        guard x.angle(to: x0) > cfg.slipAngle else { forgetOddTurns(); return nil }
        // Flexing in time with the roll tilts the axis of a single turn. A boot that slipped stays where it is.
        if let last = oddAxes.last, x.angle(to: last) > cfg.slipAngle { forgetOddTurns() }
        oddAxes.append(x)
        oddLean.append(seen)
        // Whoever flexes in every turn does not wear a slipped sensor: the lean still belongs to the known axis.
        if let shown = oddLean.direction(z: z, cfg), shown.angle(to: x0) < shown.angle(to: x) { forgetOddTurns(); return nil }
        // An axis from turns with little lean may just be wrong. Then the lean of the clear turns puts it right first, without standing still.
        guard oddAxes.count >= (support > 0 ? 1 : 3) * cfg.slipTurns else { return nil }
        restart()
        return .slipped
    }

    /// The lean of the accepted turns, judged as soon as it is clear enough, then from the beginning. So two decisions never share a turn.
    private mutating func learn(_ turn: LeanAxis, _ m: MountCalibration) -> Event? {
        lean.append(turn)
        guard let found = lean.result(z: z, cfg), found.lean >= cfg.leanClear else { return nil }
        lean = LeanAxis()
        let away = found.x.angle(to: m.rBS.r0)
        if away <= (support > 0 ? cfg.leanSlip : cfg.slipAngle) {
            otherAxis = nil
            support += 1
            guard isConfirmed else { return nil }
            let share = max(1 / Double(support), cfg.refineLeast)
            mount?.rBS = MountCalibration.matrix(x: m.rBS.r0 * (1 - share) + found.x * share, z: z)
            return nil
        }
        if support > 0 {
            guard let other = otherAxis, other.angle(to: found.x) <= cfg.leanSlip else { otherAxis = found.x; return nil }
            // seen more than once before: then it was right and the sensor has moved, also its vertical
            guard support == 1 else { restart(); return .slipped }
        }
        mount?.rBS = MountCalibration.matrix(x: found.x, z: z)
        forgetTurns()
        support = 1
        return .corrected
    }

    private mutating func forgetTurns() {
        lean = LeanAxis(); turnLean = LeanAxis(); otherAxis = nil
        forgetOddTurns()
    }
    private mutating func forgetOddTurns() { oddAxes = []; oddLean = LeanAxis() }

    /// Transform into the ski frame. nil until calibrated.
    public func body(_ s: SensorSample) -> BodySample? {
        guard let m = mount, s.q.isUnit else { return nil }
        let rWS = s.q.matrix
        let r = rWS * m.rBS.transposed
        let a = m.rBS * s.acc
        let lin = a - r.transposed * Vec3(0, 0, cfg.g)
        var body = BodySample(
            roll: atan2(r.r2.y, r.r2.z) * deg,
            pitch: -asin(clamp(r.r2.x, -1, 1)) * deg - m.theta0,
            yawRate: (rWS * (s.gyro - gyroBias)).z * deg,
            linX: lin.x,
            g: a.norm / cfg.g)
        body.linY = lin.y
        body.load = rWS * s.acc * (1 / cfg.g)
        let ahead = (x: r.r0.x, y: r.r1.x)
        if abs(r.r2.x) < 0.97 { body.heading = -atan2(ahead.y, ahead.x) * deg }
        body.timeDoubt = s.clockUncertain || s.afterTimeGap
        body.clipped = s.clipped
        if s.clockUncertain || s.offsetUnknown || slipSuspected || attitudeDoubtful || !isConfirmed { body.quality = .doubtful } else if s.reconstructed { body.quality = .filled }
        return body
    }

    /// True when a stored mounting has just been confirmed.
    private mutating func updateStill(_ s: SensorSample, _ dt: Double, allowAlignment: Bool, standing: Bool, mayRest: Bool) -> Bool {
        if phase == .done, let m = mount {
            // A stored mounting comes without an offset, and the offset itself may exceed the limit for "still".
            // Only while standing: gliding through a long slow bend looks the same. 20 deg/s as in the firmware.
            let ref = biasKnown || !standing ? gyroBias : (n > 0 ? sumW * (1 / n) : s.gyro)
            guard abs(s.acc.norm / cfg.g - 1) < (standing ? cfg.accelError : 0.08), (s.gyro - ref).norm * deg < (standing ? cfg.standGyro : 2),
                  s.gyro.norm * deg < (standing ? cfg.maxGyroBias : 3) else {
                clearWindow()
                return false
            }
            if n == 0 { windowStart = s.q }
            sumA = sumA + s.acc
            sumW = sumW + s.gyro
            energy += s.acc.dot(s.acc)
            n += 1
            stillTime += dt
            guard stillTime > 2 else { return false }
            defer { clearWindow() }
            let avg = sumA * (1/n)
            guard steady, !turned(to: s.q) else { return false }
            gyroBias = biasKnown ? gyroBias * 0.8 + sumW * (0.2/n) : sumW * (1/n)
            biasKnown = true
            // Only rotate about the boot's longitudinal axis. Bound total
            // correction relative to the original mount even on a long incline.
            let gravity = m.rBS * avg.unit
            let roll = atan2(gravity.y, gravity.z)
            if !isConfirmed {
                let pitch = -asin(clamp(gravity.x, -1, 1)) * deg - m.theta0
                guard mayRest, (roll * deg * roll * deg + pitch * pitch).squareRoot() <= cfg.mountCheckAngle else { return false }
                isConfirmed = true
                return true
            }
            guard allowAlignment, abs(roll * deg) <= 4, abs(gravity.x) < 0.06,
                  let anchor = referenceZ else { return false }
            let target = m.rBS.r1 * sin(roll) + z * cos(roll)
            let candidate = (z * 0.8 + target * 0.2).unit
            guard candidate.angle(to: anchor) <= 4 else { return false }
            z = candidate
            mount?.rBS = MountCalibration.matrix(x: m.rBS.r0, z: z)
            turnAxis = AxisEstimator(z: z)
            return false
        }
        // Before the first window the offset itself may exceed the limit: compare with the running mean.
        // The flag of the firmware can outlast a gap in its readings: it may only replace an old offset, not the check.
        let ref = biasKnown && !s.still ? gyroBias : (n > 0 ? sumW * (1 / n) : s.gyro)
        // On the chair the boots hang still as well, but not upright.
        let standingUp = phase == .stand && mayRest
        guard standingUp || phase == .ride, (s.gyro - ref).norm * deg < (standingUp ? cfg.standGyro : cfg.stillGyro),
              s.gyro.norm * deg < cfg.maxGyroBias, abs(s.acc.norm / cfg.g - 1) < (standingUp ? cfg.accelError : cfg.stillAccel) else {
            clearWindow()
            return false
        }
        if n == 0 { windowStart = s.q }
        sumA = sumA + s.acc; sumW = sumW + s.gyro; energy += s.acc.dot(s.acc); n += 1; stillTime += dt
        guard stillTime >= cfg.stillSeconds else { return false }
        defer { clearWindow() }
        guard steady, !turned(to: s.q) else { return false }
        gyroBias = sumW * (1 / n)
        biasKnown = true
        if phase == .stand {
            z = sumA.unit
            phase = .ride
        }
        return false
    }

    /// The acceleration of the window scatters by less than 0.04 g, whatever its length.
    private var steady: Bool {
        let avg = sumA * (1 / n)
        return max(0, energy / n - avg.dot(avg)).squareRoot() < 0.04 * cfg.g
    }

    /// Slow steady turning and an offset look the same to the gyroscope alone.
    private func turned(to q: Quat) -> Bool {
        guard let a = windowStart else { return false }
        let u = Vec3(a.x, a.y, a.z), v = Vec3(q.x, q.y, q.z)
        let sine = (v * a.w - u * q.w - u.cross(v)).norm
        return 2 * asin(min(1, sine)) * deg > cfg.stillTurnRate * max(1, stillTime)
    }

    private mutating func clearWindow() {
        sumA = Vec3(); sumW = Vec3(); n = 0; stillTime = 0; energy = 0; windowStart = nil
    }

    /// Nothing learned before a loss of time or of the sensor may take part in a decision after it.
    private mutating func dropEvidence() {
        clearWindow()
        turnBroken = true
        lean = LeanAxis()
    }
}
