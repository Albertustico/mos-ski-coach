import Foundation
import MosFusion

/// Which physical sensor belongs to which boot on this iPhone. All left sensors carry the same name, so the name only helps to find
/// one. Once a sensor was forgotten, no other one is taken for this side unless the rider chooses it.
public struct SensorPairing {
    public enum State: Equatable, Sendable {
        case unpaired, paired
        /// The old sensor was forgotten and no other one was chosen yet.
        case awaitingReplacement
    }
    public enum Decision: Equatable, Sendable {
        case ignore
        case pair(Side)
        /// Only shown to the rider.
        case offer(Side)
    }
    /// A sensor that was found for a side without one.
    public struct Candidate: Equatable, Identifiable, Sendable {
        public let id: UUID
        /// The one that was forgotten last.
        public let isOld: Bool
        /// Tells several sensors apart. It is given by this iPhone and not printed on the sensor.
        public var code: String { String(id.uuidString.suffix(4)) }
        public init(id: UUID, isOld: Bool) { self.id = id; self.isOld = isOld }
    }

    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ side: Side) -> String { "sensor.\(side.rawValue)" }
    private static func forgottenKey(_ side: Side) -> String { "sensor.forgotten.\(side.rawValue)" }
    private func id(_ key: String) -> UUID? { defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) }

    public func paired(_ side: Side) -> UUID? { id(Self.key(side)) }
    /// The last one of this side.
    public func forgotten(_ side: Side) -> UUID? { id(Self.forgottenKey(side)) }

    public func state(_ side: Side) -> State {
        paired(side) != nil ? .paired : forgotten(side) != nil ? .awaitingReplacement : .unpaired
    }

    public func pair(_ sensor: UUID, as side: Side) {
        defaults.set(sensor.uuidString, forKey: Self.key(side))
        if forgotten(side) == sensor { defaults.removeObject(forKey: Self.forgottenKey(side)) }
    }

    public func forget(_ side: Side) {
        guard let old = paired(side) else { return }
        defaults.set(old.uuidString, forKey: Self.forgottenKey(side))
        defaults.removeObject(forKey: Self.key(side))
    }

    /// The boot this very sensor is paired with. For everything that iOS brings back by itself.
    public func side(of sensor: UUID) -> Side? { Side.allCases.first { paired($0) == sensor } }

    /// What to do with a sensor that the search has found.
    public func decision(for sensor: UUID, name: String?) -> Decision {
        if let side = side(of: sensor) { return .pair(side) }       // also if its name says something else
        let side: Side
        switch name {
        case "MOS_LEFT": side = .left
        case "MOS_RIGHT": side = .right
        default: return .ignore
        }
        switch state(side) {
        case .awaitingReplacement: return .offer(side)
        case .unpaired: return .pair(side)
        // iOS no longer knows the paired one, for example after the phone was reset. Not if there is an old sensor that could answer.
        case .paired: return forgotten(side) == nil ? .pair(side) : .ignore
        }
    }
}
