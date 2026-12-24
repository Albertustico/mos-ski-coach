import Foundation
import MosFusion

/// Whether the status of a sensor has to be written to the database: with another firmware or battery value, and once a minute to know
/// when the sensor was seen last.
public struct StatusNews: Sendable {
    static let interval = 60.0
    private var last: [Side: (firmware: String, battery: Int, at: Date)] = [:]
    public init() {}

    public mutating func take(_ side: Side, firmware: String, battery: Int, at now: Date) -> Bool {
        // the clock of the phone can be set back
        if let l = last[side], l.firmware == firmware, l.battery == battery, abs(now.timeIntervalSince(l.at)) < Self.interval { return false }
        last[side] = (firmware, battery, now)
        return true
    }
    public mutating func forget(_ side: Side) { last[side] = nil }
}
