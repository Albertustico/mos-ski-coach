import Foundation
import MosFusion

/// BLE contract, must match firmware/mos_fw/gatt.h.
public enum MosProtocol {
    public static let service = "6D6F7300-5A1E-4C0A-9B7E-2F3C4D5E6F70"
    public static let imu = "6D6F7301-5A1E-4C0A-9B7E-2F3C4D5E6F70"
    public static let control = "6D6F7302-5A1E-4C0A-9B7E-2F3C4D5E6F70"
    public static let status = "6D6F7303-5A1E-4C0A-9B7E-2F3C4D5E6F70"
    public static let calibration = "6D6F7304-5A1E-4C0A-9B7E-2F3C4D5E6F70"

    public enum Command: Equatable, Sendable {
        case start, stop, timeSync(UInt32), biasCalibration, blink, sleep, liftMode(Bool), outputRate(UInt8)
        public var data: Data {
            switch self {
            case .start: return Data([0x01])
            case .stop: return Data([0x02])
            case .timeSync(let ms):
                return Data([0x03, UInt8(ms & 0xFF), UInt8(ms >> 8 & 0xFF), UInt8(ms >> 16 & 0xFF), UInt8(ms >> 24)])
            case .biasCalibration: return Data([0x04])
            case .blink: return Data([0x05])
            case .sleep: return Data([0x06])
            case .liftMode(let on): return Data([0x08, on ? 1 : 0])
            case .outputRate(let hz): return Data([0x10, hz])
            }
        }
    }

    /// Sleeping ends the connection, and a forced offset calibration takes slow turning for an error of the gyroscope.
    /// Neither may happen while something is recorded, also not in a pause: the recording can go on at any time.
    public static func allows(_ command: Command, recording: Bool) -> Bool {
        switch command {
        case .sleep, .biasCalibration: return !recording
        default: return true
        }
    }

    public struct Status: Equatable, Sendable {
        public var side: Side
        public var firmware: String
        public var temperature: Int
        public var battery: Int? = nil
        public var millivolts: Int
        public var state: Int
        public var imuError, batteryLow, flashError: Bool
    }

    public struct ImuPacket: Sendable {
        public var seq: UInt16
        public var still, biasKnown, freefall: Bool
        /// Readings per second this kind of packet is made for, nil at the low rate of the standby.
        public var rate: Int?
        public var samples: [SensorSample]
    }

    /// Only the time of the first sample was taken by the sensor. The others are numbered on at the nominal rate, so readings that
    /// were skipped inside a packet do not show in it. `PacketClock` notices them at the next packet, from about 5 ms on.
    static let streamPeriod = 2 * 4808e-6

    public static func decodeImu(_ data: Data) -> ImuPacket? {
        let b = [UInt8](data)
        guard b.count == 88, b[7] == 4 else { return nil }
        func i16(_ o: Int) -> Double { Double(Int16(bitPattern: u16(b, o))) }
        let t = Double(u32(b, 2)) / 1000
        let flags = b[6]
        let period = flags & 8 != 0 ? 0.1 : (flags & 128 != 0 ? 1.0 / 104 : streamPeriod)
        var vibration: UInt16 = 0
        if flags & 128 != 0 {
            for j in 0..<16 {
                let offset = 8 + (j / 4) * 20 + (j % 4) * 2
                vibration |= UInt16(b[offset] & 1) << j
            }
        }
        let ka = 0.488e-3 * 9.80665, kg = 0.070 * Double.pi / 180
        var samples: [SensorSample] = []
        for i in 0..<4 {
            let o = 8 + i * 20
            let q = Quat(i16(o) / 16384, i16(o + 2) / 16384, i16(o + 4) / 16384, i16(o + 6) / 16384)
            let acc = Vec3(i16(o + 8) * ka, i16(o + 10) * ka, i16(o + 12) * ka)
            let gyro = Vec3(i16(o + 14) * kg, i16(o + 16) * kg, i16(o + 18) * kg)
            samples.append(SensorSample(t: t + Double(i) * period, q: q, acc: acc, gyro: gyro, still: flags & 1 != 0))
            samples[i].lowRate = flags & 8 != 0
            samples[i].offsetUnknown = flags & 2 == 0
            if flags & 128 != 0 { samples[i].vibration = vibration }
        }
        return ImuPacket(seq: u16(b, 0), still: flags & 1 != 0, biasKnown: flags & 2 != 0,
                         freefall: flags & 4 != 0, rate: flags & 8 != 0 ? nil : Int((1 / period).rounded()), samples: samples)
    }

    public static func decodeStatus(_ data: Data) -> Status? {
        let b = [UInt8](data)
        guard (b.count == 8 || b.count == 9), b[0] <= 1 else { return nil }
        return Status(side: b[0] == 0 ? .left : .right, firmware: "\(b[1]).\(b[2])",
                      temperature: Int(Int8(bitPattern: b[3])), battery: b.count == 9 && b[8] <= 100 ? Int(b[8]) : nil, millivolts: Int(u16(b, 4)), state: Int(b[6]),
                      imuError: b[7] & 1 != 0, batteryLow: b[7] & 2 != 0, flashError: b[7] & 4 != 0)
    }

    /// nil for the factory default (identity), which means "not calibrated yet".
    public static func decodeCalibration(_ data: Data) -> MountCalibration? {
        let b = [UInt8](data)
        guard b.count == 40 else { return nil }
        let f = (0..<10).map { Double(Float(bitPattern: u32(b, $0 * 4))) }
        guard f.allSatisfy({ $0.isFinite }), let m = Mat3(array: Array(f[0..<9])), m != .identity else { return nil }
        let c = MountCalibration(rBS: m, theta0: f[9])
        return c.isValid ? c : nil
    }

    public static func encode(_ c: MountCalibration) -> Data {
        var d = Data()
        for v in c.rBS.array + [c.theta0] {
            let u = Float(v).bitPattern
            d.append(contentsOf: [UInt8(u & 0xFF), UInt8(u >> 8 & 0xFF), UInt8(u >> 16 & 0xFF), UInt8(u >> 24)])
        }
        return d
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 { UInt16(b[o]) | UInt16(b[o + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 { UInt32(u16(b, o)) | UInt32(u16(b, o + 2)) << 16 }
}

/// One instance per connected boot. Never bridge a rate switch, a clock reset or a time that is not reliable.
struct PacketRecovery {
    private var previous: MosProtocol.ImuPacket?

    mutating func accept(_ packet: MosProtocol.ImuPacket) -> [SensorSample] {
        guard let old = previous, let a = old.samples.last, let b = packet.samples.first else {
            previous = packet
            return packet.samples
        }
        let distance = packet.seq &- old.seq
        guard distance > 0, distance < 32768 else {
            // A late or repeated packet is older. A lower number with a newer time is a sensor that started again.
            guard b.t > a.t + 0.5 else { return [] }
            previous = packet
            return packet.samples
        }
        previous = packet
        let dt = b.t - a.t
        guard distance == 2, !b.afterTimeGap, !a.lowRate, !b.lowRate, !a.clockUncertain, !b.clockUncertain, a.q.isUnit, b.q.isUnit,
              abs(dt - 5.0/104) < 0.009 else { return packet.samples }
        let x = a.q, y = b.q
        let dot = x.w*y.w + x.x*y.x + x.y*y.y + x.z*y.z
        var filled: [SensorSample] = []
        for i in 1...4 {
            let u = Double(i)/5
            let v = dot < 0 ? -u : u
            let h = 1-u
            let q = Quat(h*x.w+v*y.w, h*x.x+v*y.x, h*x.y+v*y.y, h*x.z+v*y.z)
            var s = SensorSample(t: a.t + u*dt, q: Quat(matrix: q.matrix),
                                 acc: a.acc*h + b.acc*u, gyro: a.gyro*h + b.gyro*u)
            s.reconstructed = true
            filled.append(s)
        }
        return filled + packet.samples
    }
}
