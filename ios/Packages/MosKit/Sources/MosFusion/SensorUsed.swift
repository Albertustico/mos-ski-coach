import Foundation

/// A boot sensor that measured in a run, with what it told the app at that time. Nothing here is guessed or added later: values from
/// different sensors or firmware may not mean the same, and only this tells them apart. It changes no score.
public struct SensorUsed: Codable, Equatable, Sendable {
    public var side: Side
    /// Of the physical sensor on the iPhone that recorded the run. Another iPhone gives the same sensor another one.
    public var id: UUID?
    public var firmware: String?
    /// Readings per second that the packets of this sensor are made for. nil: not known, not what has arrived.
    public var rate: Int?
    public init(side: Side, id: UUID? = nil, firmware: String? = nil, rate: Int? = nil) {
        self.side = side; self.id = id; self.firmware = firmware; self.rate = rate
    }

    private func isSame(_ o: SensorUsed) -> Bool {
        func fits<T: Equatable>(_ a: T?, _ b: T?) -> Bool { a == nil || b == nil || a == b }
        return side == o.side && fits(id, o.id) && fits(firmware, o.firmware) && fits(rate, o.rate)
    }

    /// Notes that `sensor` measures. Before a run the last one of a side counts, in a run every one that took part. true: something is new.
    public static func note(_ sensor: SensorUsed, in list: inout [SensorUsed], running: Bool) -> Bool {
        let old = list
        if let i = list.lastIndex(where: { $0.isSame(sensor) }) {
            list[i].id = list[i].id ?? sensor.id
            list[i].firmware = list[i].firmware ?? sensor.firmware
            list[i].rate = list[i].rate ?? sensor.rate
        } else {
            if !running { list.removeAll { $0.side == sensor.side } }
            list.append(sensor)
        }
        return list != old
    }
}

extension RunSummary {
    /// What the run was recorded with, for the rider.
    public var recordedWith: String {
        if phone != nil { return "Recorded with the iPhone" }
        guard let sensors, !sensors.isEmpty else { return "Recorded with boot sensors, firmware and rate unknown" }
        func all(_ values: [String]) -> String { values.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " and ") }
        let firmware = all(sensors.map { $0.firmware ?? "unknown" }), rates = all(sensors.map { $0.rate.map { "\($0) Hz" } ?? "unknown rate" })
        return "Recorded with boot sensors, firmware \(firmware), \(rates)"
    }
}
