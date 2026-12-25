import Foundation

/// A rounded or cut number for display. nil where `Int(_:)` would stop the app: not finite, or too large for an `Int`,
/// which only damaged or imported data can be.
public enum Whole {
    public static func rounded(_ v: Double) -> Int? { Int(exactly: v.rounded()) }
    public static func cut(_ v: Double) -> Int? { Int(exactly: v.rounded(.towardZero)) }
}
