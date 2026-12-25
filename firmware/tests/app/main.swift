// Reads a dump of the simulator with the unchanged decoder, clock and gap filler of the app.
import Foundation
import MosFusion
@testable import MosBLE

for path in CommandLine.arguments.dropFirst() {
    let d = [UInt8](try! Data(contentsOf: URL(fileURLWithPath: path)))
    var i = 0, clock = PacketClock(), recovery = PacketRecovery(), info = SensorInfo()
    var packets = 0, unreadable = 0, samples = 0, uncertain = 0, gaps = 0, filled = 0, back = 0, clipped = 0, low = 0, badQ = 0, over = 0, longest = 0.0, good = -1.0, statuses = 0, faults = 0
    var last = -Double.infinity
    info.connected = true
    clock.syncSent(at: 1.5)
    while i < d.count {
        let t = Double((0..<8).reduce(Int64(0)) { $0 | Int64(d[i + $1]) << (8 * Int64($1)) }) / 1e6
        let n = Int(d[i + 8] & 127), isStatus = d[i + 8] & 128 != 0
        let bytes = Data(d[(i + 9)..<(i + 9 + n)])
        i += 9 + n
        if isStatus {
            guard let s = MosProtocol.decodeStatus(bytes) else { unreadable += 1; continue }
            info.take(s, as: s.side, at: t); statuses += 1; if info.imuError { faults += 1 }
            continue
        }
        guard let p = MosProtocol.decodeImu(bytes) else { unreadable += 1; continue }
        packets += 1
        let out = recovery.accept(clock.align(p, arrival: t + 5000))
        if out.first(where: { !$0.reconstructed })?.afterTimeGap == true { gaps += 1 }
        for s in out {
            samples += 1
            if s.t <= last { back += 1 }
            last = s.t
            if s.clockUncertain { uncertain += 1 }
            if s.reconstructed { filled += 1 }
            if s.clipped { clipped += 1 }
            if s.lowRate { low += 1 }
            if !s.q.isUnit { badQ += 1 } else {
                if good >= 0, !s.lowRate { longest = max(longest, s.t - good); if s.t - good > 0.075 { over += 1 } }
                good = s.t
            }
        }
    }
    print((path as NSString).lastPathComponent, "firmware=\(info.firmware ?? "?") packets=\(packets) unreadable=\(unreadable) samples=\(samples) slow=\(low) uncertain=\(uncertain) timeGaps=\(gaps) reconstructed=\(filled) backwards=\(back) clipped=\(clipped) badAttitude=\(badQ) hole=\(Int(longest * 1000))ms over75=\(over) statuses=\(statuses) faults=\(faults) battery=\(info.power?.millivolts ?? -1)mV")
}
