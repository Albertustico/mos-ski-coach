import Foundation
import MosFusion

/// What is known about one connection, step by step. The small status fits into every radio link, a packet with motion data is ten times
/// as large. So a connection, a status or an accepted command proves nothing about motion data: only packets that arrived whole do.
public struct SensorLink: Equatable, Sendable {
    /// Whether the sensor has the mounting that was written to it.
    public enum Mount: Sendable {
        case unknown
        case sent
        /// The sensor has taken the message. What it holds now is not known yet.
        case accepted
        /// It was read back and is the same. `SensorInfo.flashError` tells whether the sensor could also keep it.
        case confirmed
        case failed
    }

    /// A status of this connection has shown that it is the right sensor.
    public internal(set) var checked = false
    /// iOS has confirmed that motion data of this sensor will be reported.
    public internal(set) var subscribed = false
    /// The app has asked for motion data.
    public internal(set) var streaming = false
    /// Messages with motion data that were not whole or not readable, and the length of the last one. Why is not known.
    public internal(set) var unreadable = 0
    public internal(set) var unreadableLength: Int?
    /// Subscriptions and commands that failed.
    public internal(set) var failures = 0
    public internal(set) var mount = Mount.unknown
    /// How much of the time between the last two status messages the received motion data covers, 0...1. nil: not known yet.
    public internal(set) var coverage: Double?

    /// From this share on the data count as complete, the same as in `LinkHealth`.
    static let complete = 0.95
    private var since: Double?
    private var covered = 0.0

    /// Motion data were asked for or stopped.
    mutating func stream(_ on: Bool) { streaming = on; since = nil; covered = 0; coverage = nil }

    mutating func received(_ p: MosProtocol.ImuPacket) {
        covered += Double(p.samples.count) * (p.samples.first?.lowRate == true ? 0.1 : 1 / 104.0)
    }

    mutating func unreadable(_ length: Int) { unreadable += 1; unreadableLength = length }

    mutating func status(at t: Double) {
        checked = true
        guard streaming else { return }
        if let since {
            guard t - since >= 2 else { return }        // too short to say anything
            coverage = min(1, covered / (t - since))
        }
        since = t; covered = 0
    }
}

/// How far a sensor has come. None of these means that turns are rated: that also needs both sides, their mounting and a quiet link, see
/// `LinkHealth` and `Calibrator`.
public enum SensorStage: Sendable {
    case searching
    /// There is a radio link, but nothing proves yet that commands and motion data work.
    case connected
    case faulty
    /// Checked and ready for commands. Nothing is known about motion data.
    case ready
    /// Motion data were asked for, and none or not all arrive.
    case silent, incomplete
    case measuring

    public var title: String {
        switch self {
        case .searching: return "Searching"
        case .connected: return "Connected, checking"
        case .faulty: return "Sensor error"
        case .ready: return "Ready"
        case .silent: return "No motion data"
        case .incomplete: return "Motion data incomplete"
        case .measuring: return "Measuring"
        }
    }
    public var warns: Bool { self != .ready && self != .measuring && self != .connected }
}

public extension SensorInfo {
    var stage: SensorStage {
        guard connected else { return .searching }
        guard link.checked else { return .connected }
        if imuError { return .faulty }
        guard link.subscribed else { return .connected }
        guard link.streaming, let coverage = link.coverage else { return .ready }
        return coverage >= SensorLink.complete ? .measuring : coverage > 0 ? .incomplete : .silent
    }

    /// Only what was observed, for the sensor screen. nil if there is nothing to report.
    var linkText: String? {
        guard connected else { return nil }
        var parts: [String] = []
        if link.streaming, let c = link.coverage, c < SensorLink.complete { parts.append("\(Int(c * 100)) % of the motion data arrived.") }
        if link.unreadable > 0 {
            parts.append("\(link.unreadable) unreadable \(link.unreadable == 1 ? "message" : "messages")" + (link.unreadableLength.map { ", the last one with \($0) bytes." } ?? "."))
        }
        if link.failures > 0 { parts.append("\(link.failures) \(link.failures == 1 ? "command" : "commands") failed.") }
        if link.mount == .failed { parts.append("The sensor did not keep the calibration.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// What is wrong with Bluetooth and with the sides of the sensors, each until it is put right itself.
struct SensorProblems: Equatable {
    var bluetooth: String?
    private var swapped = Set<Side>()

    /// Only a status of this sensor shows that its side is right again.
    mutating func status(_ reported: Side, of side: Side) { if reported == side { swapped.remove(side) } else { swapped.insert(side) } }
    mutating func forget(_ side: Side) { swapped.remove(side) }

    var text: String? { bluetooth ?? (swapped.isEmpty ? nil : "The sensor reports a different side than the one it is paired as.") }
}
