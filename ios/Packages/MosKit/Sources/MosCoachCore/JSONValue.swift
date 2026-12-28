import Foundation

/// Any JSON, to change single values of an encoded type. NaN and infinity become null.
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    private static let marks = ["\u{1}inf", "\u{1}-inf", "\u{1}nan"]

    public init(_ value: some Encodable) throws {
        let e = JSONEncoder()
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: Self.marks[0], negativeInfinity: Self.marks[1], nan: Self.marks[2])
        self = try JSONDecoder().decode(JSONValue.self, from: e.encode(value))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = Self.marks.contains(v) ? .null : .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> JSONValue? {
        get { if case .object(let o) = self { return o[key] } else { return nil } }
        set { if case .object(var o) = self { o[key] = newValue; self = .object(o) } }
    }

    subscript(outer: String, inner: String) -> JSONValue? {
        get { self[outer]?[inner] }
        set { if var o = self[outer] { o[inner] = newValue; self[outer] = o } }
    }
}
