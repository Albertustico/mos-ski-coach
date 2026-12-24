import Foundation
import MosFusion

/// Which physical sensor belongs to which boot on this iPhone. All left sensors carry the same name, so a sensor that was
/// forgotten has to be recognised by its identifier. Otherwise it would be paired again before its replacement is switched on.
public struct SensorPairing {
    public enum State: Equatable, Sendable {
        case unpaired, paired
        /// The old sensor was forgotten and no other one was found yet.
        case awaitingReplacement
    }
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

    private static func key(_ side: Side) -> String { "sensor.\(side.rawValue)" }
    private static func forgottenKey(_ side: Side) -> String { "sensor.forgotten.\(side.rawValue)" }
    private func id(_ key: String) -> UUID? { defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) }

    public func paired(_ side: Side) -> UUID? { id(Self.key(side)) }
    /// Only the last one of each side.
    public func forgotten(_ side: Side) -> UUID? { id(Self.forgottenKey(side)) }

    public func state(_ side: Side) -> State {
        paired(side) != nil ? .paired : forgotten(side) != nil ? .awaitingReplacement : .unpaired
    }

    public func pair(_ sensor: UUID, as side: Side) { defaults.set(sensor.uuidString, forKey: Self.key(side)) }

    public func forget(_ side: Side) {
        guard let old = paired(side) else { return }
        defaults.set(old.uuidString, forKey: Self.forgottenKey(side))
        defaults.removeObject(forKey: Self.key(side))
    }

    /// The forgotten sensor may be paired again.
    public func readmit(_ side: Side) { defaults.removeObject(forKey: Self.forgottenKey(side)) }

    /// The boot of a sensor that was found, nil if it is none of ours or was forgotten.
    public func side(of sensor: UUID, name: String?) -> Side? {
        let side: Side?
        switch name {
        case "MOS_LEFT": side = .left
        case "MOS_RIGHT": side = .right
        default: side = Side.allCases.first { paired($0) == sensor }
        }
        return side.flatMap { forgotten($0) == sensor ? nil : $0 }
    }
}
