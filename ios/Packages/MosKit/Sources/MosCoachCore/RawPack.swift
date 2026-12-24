import Foundation
import MosFusion

/// Raw rows of one sensor or of the phone behind each other. As single rows they need up to four times the space, and a day of skiing is
/// written to the flash more than once. Nothing is left out: packets and arrival times are kept bit by bit, the motion of the phone in the
/// single precision that its sensors do not reach.
public struct RawPack: Codable, Equatable, Sendable {
    static let packetSize = 88, motionSize = 8 + 9 * 4
    /// nil: motion of the phone.
    public var side: Side?
    /// Packets as they came, or the time in seconds and nine values for each sample of the phone.
    public var rows: Data
    /// Seconds on the session clock for each packet, NaN if not recorded.
    public var arrivals: Data?

    /// Little endian, as the packets of the sensors.
    private static func add(_ v: Double, to d: inout Data) { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
    private static func add(_ v: Float, to d: inout Data) { withUnsafeBytes(of: v.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
    private static func double(_ d: Data, _ at: Int) -> Double {
        Double(bitPattern: d.dropFirst(at).prefix(8).reversed().reduce(0) { $0 << 8 | UInt64($1) })
    }
    private static func float(_ d: Data, _ at: Int) -> Float {
        Float(bitPattern: d.dropFirst(at).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
    }

    /// At most one pack for each side and one for the phone, and the rows that do not have the usual form.
    static func make(_ raw: [RunJournal.Row]) -> [RunJournal.Row] {
        var packs = [Side: RawPack](), motion = Data(), rest = [RunJournal.Row]()
        for row in raw {
            if let side = row.side, let p = row.packet, p.count == packetSize, row.phone == nil {
                var pack = packs[side] ?? RawPack(side: side, rows: Data(), arrivals: Data())
                pack.rows.append(p)
                add(row.arrival ?? .nan, to: &pack.arrivals!)
                packs[side] = pack
            } else if let v = row.phone, v.count == 10, row.packet == nil {
                add(v[0], to: &motion)
                for x in v.dropFirst() { add(Float(x), to: &motion) }
            } else { rest.append(row) }
        }
        if !motion.isEmpty { rest.append(.init(pack: RawPack(side: nil, rows: motion, arrivals: nil))) }
        return Side.allCases.compactMap { packs[$0].map { .init(pack: $0) } } + rest
    }

    /// The single rows again, in the order they came.
    public var unpacked: [RunJournal.Row] {
        guard let side else {
            return stride(from: 0, to: rows.count - Self.motionSize + 1, by: Self.motionSize).map { at in
                .init(phone: [Self.double(rows, at)] + (0..<9).map { Double(Self.float(rows, at + 8 + 4 * $0)) })
            }
        }
        return (0..<rows.count / Self.packetSize).map { i in
            let arrival = arrivals.flatMap { $0.count >= 8 * (i + 1) ? Self.double($0, 8 * i) : nil }
            return .init(side: side, packet: Data(rows.dropFirst(i * Self.packetSize).prefix(Self.packetSize)), arrival: arrival.flatMap { $0.isNaN ? nil : $0 })
        }
    }
}
