import Foundation
import MosFusion

/// Puts the packets of one sensor on the phone clock. One instance per connection.
///
/// The time sync tells the sensor the time at which the phone sent it, not at which it arrived, so after every sync
/// the sensor clock is late by another, unknown radio delay, on each side a different one. The fastest packets show
/// the offset much better: a packet cannot arrive before it was sent, and over many packets the delay gets close to
/// its minimum. What remains is the difference between the minimum delays of the two links. It cannot be measured
/// from here, only bounded by the time there and back (`roundTrip`).
struct PacketClock {
    /// Largest clock drift that is followed, far above the crystals of both devices.
    static let drift = 100e-6
    /// The sensor stamps in steps of 1 ms on a 2.5 ms grid. Everything beyond is a change of its clock.
    static let jitter = 0.005
    static let settleSeconds = 1.0
    static let maxRoundTrip = 0.060
    /// The sensor may be ahead of the phone by a few ms of drift between two syncs, less than the delay that is trusted.
    static let ahead = 0.015

    private var last: (seq: UInt16, raw: Double, lowRate: Bool)?
    private var lastArrival = 0.0
    private var began = 0.0
    private var shift = 0.0             // undoes the steps of later syncs, sensor time
    private var offset = 0.0            // smallest arrival minus sensor time so far
    private var applied = 0.0           // follows `offset` slowly, so that time never runs backwards
    private var syncedAt: Double?
    /// Smallest delay to the sensor and back, nil as long as the sensor has not taken over the phone time.
    private(set) var roundTrip: Double?
    /// The sensor does not run on the phone time: the sync was lost.
    private(set) var needsSync = false

    mutating func syncSent(at t: Double) { syncedAt = t }

    /// Shifts the samples to the phone clock and marks them as long as the offset is not reliable.
    mutating func align(_ packet: MosProtocol.ImuPacket, arrival: Double) -> MosProtocol.ImuPacket {
        let packet = unwrapped(packet, arrival)
        guard let first = packet.samples.first, let end = packet.samples.last else { return packet }
        // repeated and late packets are for PacketRecovery, they say nothing about the clock
        if let last, packet.seq == last.seq || (packet.seq &- last.seq >= 32768 && first.t < last.raw) {
            return shifted(packet, uncertain: true)
        }
        let old = last
        last = (packet.seq, first.t, first.lowRate)
        let elapsed = arrival - lastArrival
        lastArrival = arrival

        let raw = arrival - end.t
        needsSync = raw < -Self.ahead || raw > 1
        var known = false, skipped = 0.0
        if let old, old.lowRate != first.lowRate {
            // The rate changes at an unknown moment, but the clock goes on. Only a sync at the same time would hide.
            let syncing = syncedAt.map { arrival - $0 < 2 } ?? false
            known = !syncing && first.t > old.raw && abs(first.t - old.raw - elapsed) < 0.5
        } else if let old {
            let period = first.lowRate ? 0.1 : 1.0 / 104
            let step = first.t - old.raw - Double(packet.seq &- old.seq) * 4 * period
            if abs(step) <= Self.jitter {
                known = true
            } else if let syncedAt, arrival - syncedAt < 2, abs(step) < 0.5 {
                shift -= step
                self.syncedAt = nil
                known = true
            } else if step > 0, abs(first.t - old.raw - elapsed) < 0.1 || abs(arrival - end.t - shift - offset) < 0.1 {
                // The sensor paused, its clock went on. If it paused inside a packet, that one came late already and nothing was between
                // it and this one, but the delay is the usual one.
                known = step < 0.5              // after a longer pause the clock has to settle again
                skipped = step
            }
        }
        let delay = arrival - end.t - shift
        if known {
            offset = min(offset + Self.drift * elapsed, delay)
            let error = offset - applied
            applied += abs(error) > 0.1 ? error : clamp(error, -0.001, 0.001)
        } else {
            shift = 0
            offset = raw
            applied = raw
            began = arrival
            roundTrip = nil             // the delay of the old clock says nothing about the new one
        }
        if needsSync {
            roundTrip = nil
            began = arrival             // after the sync the clock has to prove itself again
        } else {
            roundTrip = min(roundTrip ?? .infinity, max(raw, 0))
        }
        let settled = !needsSync && arrival - began >= Self.settleSeconds && abs(offset - applied) < 0.002
        var p = shifted(packet, uncertain: !settled || (roundTrip ?? .infinity) > Self.maxRoundTrip)
        // Readings are missing between two packets that follow each other or inside the first one. Which of them, and so the
        // true times of the samples before, the packets do not say.
        if skipped > 0 { for i in p.samples.indices { p.samples[i].afterTimeGap = true; p.samples[i].skipped = skipped } }
        return p
    }

    /// The sensor counts milliseconds in 32 bits and starts again after 49.7 days, `MosClock` goes on. The whole packet moves together.
    private func unwrapped(_ packet: MosProtocol.ImuPacket, _ arrival: Double) -> MosProtocol.ImuPacket {
        let wrap = 4_294_967.296
        guard arrival > wrap - 1, let first = packet.samples.first else { return packet }
        let turns = ((arrival - first.t) / wrap).rounded()
        guard turns > 0 else { return packet }
        var p = packet
        for i in p.samples.indices { p.samples[i].t += turns * wrap }
        return p
    }

    private func shifted(_ packet: MosProtocol.ImuPacket, uncertain: Bool) -> MosProtocol.ImuPacket {
        var p = packet
        for i in p.samples.indices {
            p.samples[i].t += shift + applied
            p.samples[i].clockUncertain = uncertain
        }
        return p
    }
}
