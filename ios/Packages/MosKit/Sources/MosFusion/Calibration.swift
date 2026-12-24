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
    /// The sensor skipped readings shortly before this sample. Only the first sample of a packet carries a time, the others are
    /// numbered on from it, so the times in the packet before may be wrong by as much as was skipped.
    public var afterTimeGap = false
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
    public init(roll: Double = 0, pitch: Double = 0, yawRate: Double = 0, linX: Double = 0, g: Double = 1) {
        self.roll = roll; self.pitch = pitch; self.yawRate = yawRate; self.linX = linX; self.g = g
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
    public enum Event: Equatable, Sendable { case calibrated, slipped }

    public private(set) var phase = Phase.stand
    public private(set) var mount: MountCalibration?
    public private(set) var gyroBias = Vec3()
    /// 0...1 over the whole procedure, for the UI.
    public var progress: Double {
        switch phase {
        case .stand: return 0.3 * clamp(stillTime / cfg.stillSeconds)
        case .ride: return 0.3 + 0.7 * clamp(Double(axis?.count ?? 0) / Double(cfg.axisSamples))
        case .done: return isConfirmed ? 1 : 0.95
        }
    }
    /// Shown in the app.
    public var text: String { phase == .done && !isConfirmed ? "Stand still on level ground …" : phase.rawValue }

    private struct LeanRow: Sendable { var q: Quat; var right: Double }

    private let cfg: FusionConfig
    private var z = Vec3(0, 0, 1)
    private var energy = 0.0
    private var referenceZ: Vec3?
    private var biasKnown = false
    private var stillTime = 0.0
    private var sumA = Vec3(), sumW = Vec3(), n = 0.0
    private var lastT: Double?
    private var axis: AxisEstimator?
    private var turnAxis: AxisEstimator?
    private var leanRows: [LeanRow] = []
    private var startImpulse = Vec3()
    private var oddAxes: [Vec3] = []
    private var windowStart: Quat?
    /// Something was missing or uncertain since the last turn, so the axis of this one proves nothing.
    private var turnBroken = false
    /// The mounting was measured or checked while standing, and the sensor has not been away since. Without it the angles
    /// are shown as doubtful and no turn is rated.
    public private(set) var isConfirmed = false
    /// The last turns disagree with the mounting, not yet often enough to drop it. Their angles are not trustworthy.
    public var slipSuspected: Bool { !oddAxes.isEmpty }

    public init(config: FusionConfig = FusionConfig()) { cfg = config }

    /// Start with a stored mounting. It counts only after a moment of standing still that agrees with it, reported as `.calibrated`.
    /// `confirmed` skips that for a mounting that is known to be right. A damaged one is not used: the sensor has to be calibrated again.
    public mutating func restore(_ m: MountCalibration, confirmed: Bool = false) {
        guard m.isValid else { restart(); return }
        mount = m
        z = m.rBS.r2
        referenceZ = z
        turnAxis = AxisEstimator(z: z)
        oddAxes = []
        turnBroken = false
        clearWindow()
        phase = .done
        isConfirmed = confirmed
    }

    public mutating func restart() {
        let bias = gyroBias, known = biasKnown
        self = Calibrator(config: cfg)
        gyroBias = bias
        biasKnown = known
    }

    /// The turn direction comes from the gyro rate about the world vertical, which does not depend on the mounting.
    /// GPS course is about 1 s late and sampled at 1 Hz: with short turns it is in antiphase and flips the axis.
    /// accelerating: true while the speed rises from below 1 to above 3 m/s.
    /// speed: nil if unknown. That is no proof of standing, so the gyro offset is not learned from it.
    public mutating func process(_ s: SensorSample, speed: Double?, accelerating: Bool = false) -> Event? {
        // an uncertain time is not remembered, so that the next certain one shows the whole gap
        guard s.q.isUnit, !s.clockUncertain else { dropEvidence(); return nil }
        let gap = s.t - (lastT ?? s.t)
        let discontinuity = gap <= 0 || gap > (s.lowRate ? 0.16 : 0.065)
        if discontinuity { clearWindow(); turnBroken = turnBroken || lastT != nil }
        if abs(gap) > cfg.bootGap { dropEvidence() }
        if abs(gap) > cfg.remountGap {
            if phase == .ride { restart() }
            isConfirmed = false
        }
        if s.afterTimeGap || s.clipped { clearWindow(); turnBroken = true }
        let dt = discontinuity ? 0 : clamp(gap, 0, s.lowRate ? 0.11 : 0.02)
        lastT = s.t
        if s.reconstructed { clearWindow(); return nil }
        let agreed = updateStill(s, dt, allowAlignment: speed.map { $0 < 1.5 || ($0 < 12 && !accelerating) } ?? !accelerating,
                    standing: speed.map { $0 < 1.5 } ?? false,
                                 mayRest: speed.map { $0 < 1.5 } ?? !accelerating)
        if agreed { return .calibrated }
        let w = s.gyro - gyroBias
        switch phase {
        case .stand:
            return nil
        case .ride:
            if accelerating {
                let gravity = s.q.matrix.transposed * Vec3(0, 0, cfg.g)
                startImpulse = startImpulse + (s.acc - gravity) * dt
            }
            guard let speed, speed > cfg.axisMinSpeed else { return nil }
            axis?.add(w)
            let yaw = (s.q.matrix * w).z * deg
            leanRows.append(LeanRow(q: s.q, right: -yaw))
            if leanRows.count > 4000 { leanRows.removeFirst(1000) }
            guard let a = axis, a.count >= cfg.axisSamples, a.count % 52 == 0 else { return nil }
            let (x, ratio) = a.result
            guard ratio > cfg.axisRatio else { return nil }
            guard let direction = sign(for: x) else {
                // Legs swinging on the chair also have one clear axis, but it is not the long axis of the boot.
                axis = AxisEstimator(z: z)
                leanRows = []
                return nil
            }
            finish(axis: x * direction)
            return .calibrated
        case .done:
            turnAxis?.add(w)
            return nil
        }
    }

    /// Call after every turn: slow refinement and slip detection. `trusted` false: the turn was rejected for its data and
    /// must change nothing here.
    public mutating func turnFinished(trusted: Bool = true) -> Event? {
        defer { turnBroken = false }
        guard phase == .done, let m = mount, let est = turnAxis else { return nil }
        turnAxis = AxisEstimator(z: z)
        guard trusted, !turnBroken else { return nil }
        let (axis, ratio) = est.result
        guard ratio > cfg.axisRatio, est.count > 30 else { return nil }
        let x = axis.dot(m.rBS.r0) < 0 ? axis * -1 : axis
        if x.angle(to: m.rBS.r0) > cfg.slipAngle {
            // Flexing in time with the roll tilts the axis of a single turn. A boot that slipped stays where it is.
            if let last = oddAxes.last, x.angle(to: last) > cfg.slipAngle { oddAxes = [] }
            oddAxes.append(x)
            guard oddAxes.count >= cfg.slipTurns else { return nil }
            restart()
            return .slipped
        }
        oddAxes = []
        guard isConfirmed else { return nil }
        mount?.rBS = MountCalibration.matrix(x: m.rBS.r0 * (1 - cfg.refineAlpha) + x * cfg.refineAlpha, z: z)
        return nil
    }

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
        let ahead = (x: r.r0.x, y: r.r1.x)
        if abs(r.r2.x) < 0.97 { body.heading = -atan2(ahead.y, ahead.x) * deg }
        body.timeDoubt = s.clockUncertain || s.afterTimeGap
        body.clipped = s.clipped
        if s.clockUncertain || slipSuspected || !isConfirmed { body.quality = .doubtful } else if s.reconstructed { body.quality = .filled }
        return body
    }

    /// True when a stored mounting has just been confirmed.
    private mutating func updateStill(_ s: SensorSample, _ dt: Double, allowAlignment: Bool, standing: Bool, mayRest: Bool) -> Bool {
        if phase == .done, let m = mount {
            // A stored mounting comes without an offset, and the offset itself may exceed the limit for "still".
            // Only while standing: gliding through a long slow bend looks the same. 20 deg/s as in the firmware.
            let ref = biasKnown || !standing ? gyroBias : (n > 0 ? sumW * (1 / n) : s.gyro)
            guard abs(s.acc.norm / cfg.g - 1) < 0.08, (s.gyro - ref).norm * deg < 2,
                  s.gyro.norm * deg < (standing ? 20 : 3) else {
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
            let variance = max(0, energy/n - avg.dot(avg))
            guard sqrt(variance) < 0.04 * cfg.g, !turned(to: s.q) else { return false }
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
        guard (s.gyro - ref).norm * deg < cfg.stillGyro, s.gyro.norm * deg < cfg.maxGyroBias,
              abs(s.acc.norm / cfg.g - 1) < cfg.stillAccel else {
            clearWindow()
            return false
        }
        if n == 0 { windowStart = s.q }
        sumA = sumA + s.acc; sumW = sumW + s.gyro; n += 1; stillTime += dt
        guard stillTime >= cfg.stillSeconds else { return false }
        defer { clearWindow() }
        guard !turned(to: s.q) else { return false }
        gyroBias = sumW * (1 / n)
        biasKnown = true
        if phase == .stand {
            z = sumA.unit
            axis = AxisEstimator(z: z)
            phase = .ride
        }
        return false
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
        if axis != nil { axis = AxisEstimator(z: z) }
        leanRows = []
        startImpulse = Vec3()
    }

    /// Leaning right must go together with turning right. The start-up acceleration is the tie breaker.
    /// nil if neither says that this is the long axis of the boot.
    private func sign(for x: Vec3) -> Double? {
        let m = MountCalibration.matrix(x: x, z: z).transposed
        let lean = leanRows.map { row -> Double in
            let r = row.q.matrix * m
            return atan2(r.r2.y, r.r2.z)
        }
        let right = leanRows.map(\.right)
        let ml = mean(lean), mr = mean(right)
        var cov = 0.0, vl = 0.0, vr = 0.0
        for (a, b) in zip(lean, right) {
            cov += (a - ml) * (b - mr); vl += (a - ml) * (a - ml); vr += (b - mr) * (b - mr)
        }
        let corr = vl > 0 && vr > 0 ? cov / (vl * vr).squareRoot() : 0
        if abs(corr) > 0.2, (vr / Double(max(right.count, 1))).squareRoot() > 3 { return corr > 0 ? 1 : -1 }
        let forward = startImpulse.dot(x)
        guard startImpulse.norm > 1, abs(forward) >= 0.7 * startImpulse.norm else { return nil }
        return forward > 0 ? 1 : -1
    }

    private mutating func finish(axis x: Vec3) {
        // z comes from standing, so the shaft lean is part of the matrix and theta0 is 0 by construction
        mount = MountCalibration(rBS: MountCalibration.matrix(x: x, z: z), theta0: 0)
        turnAxis = AxisEstimator(z: z)
        referenceZ = z
        oddAxes = []
        isConfirmed = true
        turnBroken = false
        axis = nil
        leanRows = []
        phase = .done
    }
}
