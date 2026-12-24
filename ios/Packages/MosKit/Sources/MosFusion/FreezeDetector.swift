/// Notices a boot whose packets and times go on while the measured values stand still. A new packet is then no new measurement.
///
/// All six raw channels have to repeat exactly. A resting sensor still shows its own noise in them, a single channel can be constant,
/// and the orientation and the vibration are calculated in the sensor and may go on by themselves, so they prove nothing.
/// Repeated values alone are not enough: something has to show that the boot was moving.
struct FreezeDetector: Sendable {
    private struct Channel: Sendable {
        var acc = Vec3(), gyro = Vec3()
        /// The first and the latest sample with these values.
        var from = -Double.infinity, to = -Double.infinity
        /// The times of the last second in which this boot showed movement.
        var moves: [Double] = []
        var frozen = false
    }
    private let cfg: FusionConfig
    private var channels: [Side: Channel] = [:]

    init(config: FusionConfig) { cfg = config }

    /// The samples that are measurements, and the time from which this boot has said nothing new.
    mutating func check(_ samples: [SensorSample], side: Side) -> (fresh: [SensorSample], frozenFrom: Double?) {
        var fresh: [SensorSample] = [], frozen: Double?
        var c = channels[side] ?? Channel()
        let other = channels[side == .left ? .right : .left]
        for s in samples {
            // calculated from its neighbours, so it neither repeats nor ends anything
            if s.reconstructed { if !c.frozen { fresh.append(s) }; continue }
            if s.t <= c.to { c.moves = [] }     // the clock was set back
            let hole = s.t <= c.to || s.t - c.to > SessionEngine.maxHole
            if s.lowRate || hole || s.acc != c.acc || s.gyro != c.gyro { c.acc = s.acc; c.gyro = s.gyro; c.from = s.t }
            c.to = s.t
            let moving = moves(s)
            if moving { c.moves.append(s.t) }
            c.frozen = false
            guard s.t - c.from > SessionEngine.maxHole else { fresh.append(s); continue }
            // values of a movement cannot stay the same, values of standing contradict only the other boot
            guard let from = moving ? c.from : other?.moves.first(where: { $0 >= c.from }) else { fresh.append(s); continue }
            c.frozen = true
            frozen = frozen ?? from
            fresh.removeAll { $0.t >= from }
        }
        if let last = c.moves.last { c.moves.removeAll { last - $0 > 1 } }
        channels[side] = c
        return (fresh, frozen)
    }

    /// Faster than any offset of the gyroscope, or a force that is not only gravity.
    private func moves(_ s: SensorSample) -> Bool {
        s.gyro.norm * deg > cfg.maxGyroBias || abs(s.acc.norm / cfg.g - 1) > 5 * cfg.stillAccel
    }
}
