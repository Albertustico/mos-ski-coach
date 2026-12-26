import Foundation
import MosFusion

/// What one status packet of a sensor says about its battery. Immutable: the next packet makes a new one.
///
/// Only the voltage is measured. The percentage is a straight line that the firmware lays through it, without load, cold or age,
/// so it is an estimate, and no remaining time can be told from it.
public struct BatterySnapshot: Equatable, Sendable {
    public enum Level: Int, Comparable, Sendable {
        case normal, low, critical
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public enum Quality: Sendable {
        /// The voltage was measured, `percent` is estimated from it.
        case estimated
        /// The voltage was measured, but the firmware sent no usable percentage.
        case voltageOnly
        /// The voltage cannot be right. Nothing is known, also not that the battery is empty.
        case unusable
    }

    /// The firmware sends a status every 5 s. After three missing ones the value is only the last known one.
    public static let interval = 5.0
    public static let maxAge = 3 * interval + 1
    /// Range of one lithium cell, the same as in the firmware. A failed measurement gives 0 mV and 0 %.
    public static let plausibleMillivolts = 3000...4300
    public static let lowPercent = 20, criticalPercent = 10

    public let side: Side
    /// Number of the connection, `SensorInfo.epoch`. A value from an earlier one is never current.
    public let epoch: Int
    /// On `MosClock`.
    public let receivedAt: Double
    /// Measured, nil if implausible.
    public let millivolts: Int?
    /// Estimated, 0...100. nil if unknown: show "--", never 0 or 100.
    public let percent: Int?
    /// The sensor itself reports a low battery (20 % or less).
    public let flaggedLow: Bool

    public init(side: Side, epoch: Int, receivedAt: Double, millivolts: Int, percent: Int?, flaggedLow: Bool) {
        let plausible = Self.plausibleMillivolts.contains(millivolts)
        self.side = side; self.epoch = epoch; self.receivedAt = receivedAt
        self.millivolts = plausible ? millivolts : nil
        self.percent = plausible ? percent.flatMap { (0...100).contains($0) ? $0 : nil } : nil
        self.flaggedLow = plausible && flaggedLow
    }

    public init(_ s: MosProtocol.Status, epoch: Int, receivedAt: Double) {
        self.init(side: s.side, epoch: epoch, receivedAt: receivedAt, millivolts: s.millivolts, percent: s.battery, flaggedLow: s.batteryLow)
    }

    public var quality: Quality { millivolts == nil ? .unusable : percent == nil ? .voltageOnly : .estimated }

    /// nil if nothing is known.
    public var level: Level? {
        guard millivolts != nil else { return nil }
        if let percent, percent <= Self.criticalPercent { return .critical }
        if flaggedLow || (percent ?? 100) <= Self.lowPercent { return .low }
        return percent == nil ? nil : .normal
    }
}

/// What may be shown about a battery at one moment.
public enum BatteryReading: Equatable, Sendable {
    case unknown
    case current(BatterySnapshot)
    /// Not connected, from an earlier connection or too old: show it as "last known", never as live.
    case lastKnown(BatterySnapshot)

    public var snapshot: BatterySnapshot? {
        switch self {
        case .unknown: return nil
        case .current(let s), .lastKnown(let s): return s
        }
    }
    public var isCurrent: Bool { if case .current = self { return true } else { return false } }
}

public struct SensorInfo: Equatable, Sendable {
    public var connected = false
    /// Counts the connections of this sensor since the app was started. Values from different ones do not belong together.
    public var epoch = 0
    /// Of the physical sensor on this iPhone, nil before the first connection. A mounting belongs to it, see `MountRecord`.
    public var identifier: UUID?
    /// The estimated percentage of `power`, however old it is. Use `batteryReading(at:)` for everything that is shown or decided.
    public var battery: Int?
    public var power: BatterySnapshot?
    public var firmware: String?
    /// See `MosProtocol.ImuPacket.rate`, of the last packet that had one.
    public var rate: Int?
    public var temperature: Int?
    public var imuError = false
    /// The sensor could not store its calibration or offset.
    public var flashError = false
    /// How often the sensor skipped readings in this connection, as far as `PacketClock` notices it. For tests on the bench.
    public var timeGaps = 0
    /// Packets with readings in this connection. They only come during a recording.
    public var packets = 0
    /// Steps between "connected" and "measures", all of this connection. See `stage`.
    public internal(set) var link = SensorLink()
    public init() {}

    /// A status of this connection. A sensor of the other side or with an unknown firmware counts as faulty, so its readings are not used.
    mutating func take(_ s: MosProtocol.Status, as side: Side, at now: Double) {
        firmware = s.firmware
        temperature = s.temperature == -128 ? nil : s.temperature
        power = side == s.side ? BatterySnapshot(s, epoch: epoch, receivedAt: now) : nil
        battery = power?.percent
        flashError = s.flashError
        imuError = s.imuError || side != s.side || !s.firmware.hasPrefix("2.")
        link.status(at: now)
    }

    /// The sensor left out readings itself, so this is not about the radio. Two packets are needed to compare their times.
    public var timeGapText: String {
        guard packets >= 2 else { return "Skipped readings: not checked yet" }
        return "Skipped readings: " + (timeGaps == 0 ? "none noticed" : timeGaps == 1 ? "1 time" : "\(timeGaps) times")
    }

    /// `now` on `MosClock`.
    public func batteryReading(at now: Double) -> BatteryReading {
        guard let power, power.quality != .unusable else { return .unknown }
        let age = now - power.receivedAt
        return connected && power.epoch == epoch && age >= 0 && age <= BatterySnapshot.maxAge ? .current(power) : .lastKnown(power)
    }
}

/// The battery check before a run. It informs and never blocks the start: the rider decides.
public struct BatteryPreflight: Equatable, Sendable {
    /// In the order in which they matter.
    public enum State: Int, Comparable, Sendable {
        case ready, low
        /// Not connected or no current value. That is neither empty nor charged.
        case unknown
        case critical
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public let left, right: State
    /// Both sensors are needed, so the worse one decides.
    public var overall: State { max(left, right) }
    public subscript(side: Side) -> State { side == .left ? left : right }

    public init(_ sensors: [Side: SensorInfo], at now: Double) {
        func state(_ side: Side) -> State {
            guard case .current(let s)? = sensors[side]?.batteryReading(at: now), let level = s.level else { return .unknown }
            switch level {
            case .normal: return .ready
            case .low: return .low
            case .critical: return .critical
            }
        }
        left = state(.left); right = state(.right)
    }
}

/// Decides when to warn: once per side at 20 % and once at 10 %, not again before the sensor was charged.
/// When it is safe to say so is up to the app: a warning stays in `due` until `acknowledge`.
public struct BatteryWatch: Sendable {
    public struct Warning: Equatable, Sendable {
        public let side: Side
        public let level: BatterySnapshot.Level
        /// 20 or 10.
        public var threshold: Int { level == .critical ? BatterySnapshot.criticalPercent : BatterySnapshot.lowPercent }
        /// Estimated. nil if only the sensor's own flag is known.
        public let percent: Int?
        /// For the screen and the voice.
        public var sentence: String { BatteryWatch.sentence(side, percent: percent) }
    }
    /// `connected` false: the last known value, which is not passed off as the present one.
    public static func sentence(_ side: Side, percent: Int?, connected: Bool = true) -> String {
        let name = side == .left ? "left" : "right"
        guard let percent else { return "The \(name) sensor \(connected ? "reports" : "reported") a low battery." }
        return "The \(name) sensor \(connected ? "has" : "had") about \(percent) percent battery left."
    }

    /// The voltage drops for a moment under load, so one status proves nothing.
    static let confirmations = 3
    /// Above this the sensor was charged, and not only relieved.
    static let chargedPercent = 40

    private struct Row: Sendable {
        var last: BatterySnapshot?
        var low = 0, critical = 0, charged = 0
        var confirmed: BatterySnapshot.Level?, told: BatterySnapshot.Level?
    }
    private var rows: [Side: Row] = [:]
    public init() {}

    /// Every new snapshot. The same one may be passed again.
    public mutating func add(_ s: BatterySnapshot) {
        var r = rows[s.side] ?? Row()
        defer { rows[s.side] = r }
        if let last = r.last {
            guard s != last else { return }
            let gap = s.receivedAt - last.receivedAt
            if s.epoch != last.epoch || gap <= 0 || gap > BatterySnapshot.maxAge { r.low = 0; r.critical = 0; r.charged = 0 }
        }
        r.last = s
        guard let level = s.level else { r.low = 0; r.critical = 0; r.charged = 0; return }
        r.low = level >= .low ? r.low + 1 : 0
        r.critical = level == .critical ? r.critical + 1 : 0
        r.charged = level == .normal && (s.percent ?? 0) >= Self.chargedPercent ? r.charged + 1 : 0
        if r.critical >= Self.confirmations { r.confirmed = .critical }
        else if r.low >= Self.confirmations { r.confirmed = max(r.confirmed ?? .low, .low) }
        if r.charged >= Self.confirmations { r.confirmed = nil; r.told = nil }
    }

    /// Open warnings, left first. Only with a current value, because an old one may be wrong by now.
    public func due(at now: Double) -> [Warning] {
        Side.allCases.compactMap { side in
            guard let r = rows[side], let last = r.last, let level = r.confirmed, level > r.told ?? .normal,
                  (0...BatterySnapshot.maxAge).contains(now - last.receivedAt) else { return nil }
            return Warning(side: side, level: level, percent: last.percent)
        }
    }

    /// Another sensor takes over this side.
    public mutating func forget(_ side: Side) { rows[side] = nil }

    /// No warning is open or was given, for example after charging.
    public func isClear(_ side: Side) -> Bool { rows[side]?.confirmed == nil }

    /// Call when the warning was shown or spoken. A warning at 10 % includes the one at 20 %.
    public mutating func acknowledge(_ w: Warning) {
        let told = rows[w.side]?.told ?? .normal
        rows[w.side]?.told = max(told, w.level)
    }
}
