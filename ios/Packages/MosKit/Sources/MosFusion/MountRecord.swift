import Foundation

/// A calibrated mounting and what it belongs to. The clip fits every boot, so neither the side nor the sensor alone says that
/// it still sits the same way. Even if everything here matches, the mounting is only a starting point: `Calibrator.restore`
/// asks for a moment of standing still before turns are rated with it.
public struct MountRecord: Codable, Equatable, Sendable {
    /// Change it when the axes or the meaning of `MountCalibration` change.
    public static let currentContract = 1
    public static let maxAge = 3 * 3600.0

    public var contract = MountRecord.currentContract
    public let side: Side
    /// Identifier of the physical sensor on this iPhone.
    public let sensor: String
    public let firmware: String
    /// Goes up with every new attachment that the rider reports, see `MountMemory.remounted`.
    public let revision: Int
    /// When it was last confirmed while standing.
    public let confirmed: Date
    public let mount: MountCalibration

    public enum Refusal: String, Sendable {
        case otherContract, otherSide, otherSensor, otherFirmware, remounted, fromTheFuture, tooOld, damaged
    }

    public init(side: Side, sensor: String, firmware: String, revision: Int, confirmed: Date, mount: MountCalibration) {
        self.side = side; self.sensor = sensor; self.firmware = firmware
        self.revision = revision; self.confirmed = confirmed; self.mount = mount
    }

    /// Why this record cannot be used, nil if it can.
    public func refusal(side: Side, sensor: String, firmware: String, revision: Int, now: Date) -> Refusal? {
        guard contract == Self.currentContract else { return .otherContract }
        guard side == self.side else { return .otherSide }
        guard sensor == self.sensor else { return .otherSensor }
        guard firmware == self.firmware else { return .otherFirmware }
        guard revision == self.revision else { return .remounted }
        let age = now.timeIntervalSince(confirmed)
        // the clock of the phone was set back: the true age is unknown
        guard age >= 0 else { return .fromTheFuture }
        guard age < Self.maxAge else { return .tooOld }
        // identity is what a sensor holds that was never calibrated
        guard mount.isValid, mount.rBS != .identity else { return .damaged }
        return nil
    }
}

/// The last mounting of each side on this iPhone. Mountings stored by older versions have no sensor and are not read.
public struct MountMemory {
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ side: Side) -> String { "alto.mount.\(side.rawValue)" }
    private static func revisionKey(_ side: Side) -> String { "alto.mount.revision.\(side.rawValue)" }
    private static func oldKey(_ side: Side) -> String { "plus2.mount.\(side.rawValue)" }

    public func revision(_ side: Side) -> Int { defaults.integer(forKey: Self.revisionKey(side)) }

    public func save(_ mount: MountCalibration, side: Side, sensor: String, firmware: String, now: Date = Date()) {
        let r = MountRecord(side: side, sensor: sensor, firmware: firmware, revision: revision(side), confirmed: now, mount: mount)
        guard r.refusal(side: side, sensor: sensor, firmware: firmware, revision: r.revision, now: now) == nil,
              let data = try? JSONEncoder().encode(r) else { return }
        defaults.set(data, forKey: Self.key(side))
    }

    public func record(_ side: Side) -> MountRecord? {
        defaults.data(forKey: Self.key(side)).flatMap { try? JSONDecoder().decode(MountRecord.self, from: $0) }
    }

    /// nil if there is none for exactly this sensor in its last attachment.
    public func mount(side: Side, sensor: String, firmware: String, now: Date = Date()) -> MountCalibration? {
        guard let r = record(side), r.refusal(side: side, sensor: sensor, firmware: firmware, revision: revision(side), now: now) == nil
        else { return nil }
        return r.mount
    }

    /// The sensor was attached again, moved or put on another boot: what is stored does not count any more.
    public func remounted(_ side: Side) {
        defaults.set(revision(side) + 1, forKey: Self.revisionKey(side))
        defaults.removeObject(forKey: Self.key(side))
        defaults.removeObject(forKey: Self.oldKey(side))
    }
}
