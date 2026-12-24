import Foundation

/// Decides whether something that arrives late still belongs to the sensor of this side. After a sensor was replaced, Bluetooth may
/// still report the end of the old connection, and a planned attempt to connect may still be waiting. Neither may touch the new one.
/// The identifier of the peripheral decides, never its name, because all sensors of a side have the same one.
struct LinkGate: Equatable {
    enum Phase: Equatable {
        /// Nothing may be received.
        case waiting
        /// Connected, the services are being looked up.
        case linked
        case ready
    }
    /// For work that is done later. It is void as soon as the sensor or its connection has changed.
    struct Ticket: Equatable {
        fileprivate let owner: UUID
        fileprivate let generation: Int
    }

    private(set) var owner: UUID?
    private(set) var phase = Phase.waiting
    /// Given up while connected, its last disconnect is still to come. Until then the same sensor cannot be told from its old connection.
    private(set) var leaving = Set<UUID>()
    private var generation = 0

    /// False if the side is taken or this sensor is still being disconnected.
    mutating func claim(_ sensor: UUID) -> Bool {
        guard owner == nil, !leaving.contains(sensor) else { return false }
        owner = sensor
        generation += 1
        phase = .waiting
        return true
    }

    /// `connected`: Bluetooth will still report the disconnect.
    mutating func release(connected: Bool) {
        if connected, let owner { leaving.insert(owner) }
        owner = nil
        generation += 1
        phase = .waiting
    }

    func owns(_ sensor: UUID) -> Bool { owner == sensor }

    mutating func link(_ sensor: UUID) -> Bool {
        guard owns(sensor) else { return false }
        if phase == .waiting { phase = .linked }
        return true
    }

    /// The characteristics of our service were found. nil if this is not our connection, otherwise whether it is a new one.
    mutating func open(_ sensor: UUID) -> Bool? {
        guard owns(sensor), phase != .waiting else { return nil }
        defer { phase = .ready }
        return phase != .ready
    }

    /// Values and characteristics count only from the present connection.
    func accepts(_ sensor: UUID) -> Bool { owns(sensor) && phase != .waiting }

    enum Ending: Equatable { case ours, left, foreign }
    /// A disconnect or a failed attempt. Only `.ours` concerns the present sensor.
    mutating func end(_ sensor: UUID) -> Ending {
        if leaving.remove(sensor) != nil { return .left }
        guard owns(sensor) else { return .foreign }
        generation += 1
        phase = .waiting
        return .ours
    }

    /// Bluetooth is off: no connection is left and no further disconnect is reported.
    mutating func bluetoothLost() {
        leaving = []
        generation += 1
        phase = .waiting
    }

    var ticket: Ticket? { owner.map { Ticket(owner: $0, generation: generation) } }
    func isValid(_ t: Ticket) -> Bool { t == ticket }
}
