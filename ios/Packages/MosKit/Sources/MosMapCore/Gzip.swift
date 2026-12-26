import Foundation

/// The usual checksum of zip and png. It finds accidental damage, it is no protection against somebody who wants to deceive.
public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    public static func of(_ data: Data) -> UInt32 {
        let table = table
        return ~data.withUnsafeBytes { $0.reduce(~UInt32(0)) { table[Int(UInt8(truncatingIfNeeded: $0) ^ $1)] ^ ($0 >> 8) } }
    }
}

/// Unpacks gzip (RFC 1952 and 1951) for the few kilobytes at the start of a map file. MapLibre does the same with the rest. Written out
/// because Foundation has no gzip and the check has to run where the tests run.
enum Gzip {
    /// nil if anything is damaged, cut off or left over, also if the checksum or the length does not fit. Never makes more than `limit` bytes.
    static func unpack(_ data: Data, limit: Int) -> Data? {
        let b = [UInt8](data)
        guard b.count >= 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8, b[3] & 0xE0 == 0 else { return nil }
        let flags = b[3], end = b.count - 8
        var at = 10
        if flags & 4 != 0 { at += 2 + Int(b[10]) + Int(b[11]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {      // name and comment, each up to a zero
            while at < end, b[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at < end else { return nil }
        var bits = Bits(bytes: b, at: at, end: end)
        guard let out = inflate(&bits, limit: limit), bits.at == end else { return nil }
        func number(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[at + $1]) << UInt32(8 * $1) } }
        let result = Data(out)
        return number(end) == CRC32.of(result) && number(end + 4) == UInt32(truncatingIfNeeded: out.count) ? result : nil
    }

    private struct Bits {
        let bytes: [UInt8]
        var at: Int             // next byte
        let end: Int
        var held: UInt32 = 0, count = 0

        mutating func take(_ n: Int) -> Int? {
            while count < n {
                guard at < end else { return nil }
                held |= UInt32(bytes[at]) << UInt32(count)
                at += 1; count += 8
            }
            let v = held & (1 << UInt32(n) - 1)
            held >>= UInt32(n); count -= n
            return Int(v)
        }
    }

    /// A Huffman code by the lengths of its words.
    private struct Code {
        var counts = [Int](repeating: 0, count: 16), symbols: [Int] = []

        /// nil if the lengths are no code. An incomplete one is allowed only with a single word, as in the format.
        init?(_ lengths: some Collection<Int>) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var free = 1
            for l in 1...15 {
                free = free * 2 - counts[l]
                if free < 0 { return nil }
            }
            let words = counts.reduce(0, +)
            guard free == 0 || words <= 1 else { return nil }
            symbols = lengths.enumerated().filter { $0.element > 0 }.sorted { ($0.element, $0.offset) < ($1.element, $1.offset) }.map(\.offset)
        }

        func next(_ bits: inout Bits) -> Int? {
            var code = 0, first = 0, index = 0
            for l in 1...15 {
                guard let bit = bits.take(1) else { return nil }
                code |= bit
                if code - first < counts[l] { return symbols[index + code - first] }
                index += counts[l]
                first = (first + counts[l]) << 1
                code <<= 1
            }
            return nil
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                       4097, 6145, 8193, 12289, 16385, 24577]
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixed = (Code([Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112) + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8)),
                                Code([Int](repeating: 5, count: 32)))

    private static func inflate(_ bits: inout Bits, limit: Int) -> [UInt8]? {
        var out: [UInt8] = []
        while true {
            guard let last = bits.take(1), let kind = bits.take(2) else { return nil }
            switch kind {
            case 0:
                bits.held = 0; bits.count = 0       // the rest of this byte is not used
                guard let n = bits.take(16), let check = bits.take(16), n ^ check == 0xFFFF, bits.at + n <= bits.end, out.count + n <= limit else { return nil }
                out += bits.bytes[bits.at..<bits.at + n]
                bits.at += n
            case 1, 2:
                guard let (literals, distances) = kind == 1 ? both(fixed) : codes(&bits) else { return nil }
                while true {
                    guard let symbol = literals.next(&bits) else { return nil }
                    if symbol == 256 { break }
                    if symbol < 256 {
                        guard out.count < limit else { return nil }
                        out.append(UInt8(symbol))
                        continue
                    }
                    guard symbol - 257 < lengthBase.count, let more = bits.take(lengthExtra[symbol - 257]),
                          let d = distances.next(&bits), d < distanceBase.count, let further = bits.take(max(0, d / 2 - 1)) else { return nil }
                    let length = lengthBase[symbol - 257] + more, back = distanceBase[d] + further
                    guard back <= out.count, out.count + length <= limit else { return nil }
                    for _ in 0..<length { out.append(out[out.count - back]) }
                }
            default: return nil
            }
            if last == 1 { return out }
        }
    }

    private static func both(_ c: (Code?, Code?)) -> (Code, Code)? { c.0.flatMap { a in c.1.map { (a, $0) } } }

    /// The codes that a block brings with it.
    private static func codes(_ bits: inout Bits) -> (Code, Code)? {
        guard let l = bits.take(5), let d = bits.take(5), let c = bits.take(4), l <= 29 else { return nil }
        var short = [Int](repeating: 0, count: 19)
        for i in 0..<c + 4 {
            guard let v = bits.take(3) else { return nil }
            short[order[i]] = v
        }
        guard let code = Code(short) else { return nil }
        var lengths: [Int] = []
        let all = l + 257 + d + 1
        while lengths.count < all {
            guard let symbol = code.next(&bits) else { return nil }
            switch symbol {
            case 0..<16: lengths.append(symbol)
            case 16:
                guard let old = lengths.last, let n = bits.take(2) else { return nil }
                lengths += [Int](repeating: old, count: n + 3)
            default:
                guard let n = bits.take(symbol == 17 ? 3 : 7) else { return nil }
                lengths += [Int](repeating: 0, count: n + (symbol == 17 ? 3 : 11))
            }
        }
        guard lengths.count == all, lengths[256] > 0 else { return nil }
        return both((Code(lengths[..<(l + 257)]), Code(lengths[(l + 257)...])))
    }
}
