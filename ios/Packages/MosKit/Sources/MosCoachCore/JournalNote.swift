import Foundation
import MosFusion

/// What happened besides the packets of a recording. Whoever calculates it again from the raw data needs it: the packets alone do not say
/// how a boot was mounted, when the clock of a sensor was set or that raw data is missing. Nothing in the app reads it.
///
/// Still not in the journal: the motion of the phone on the chest, and what the clocks saw during a pause by hand.
public struct JournalNote: Codable, Equatable, Sendable {
    /// Text and not an enumeration, so that this version reads the journals of later ones.
    public struct Kind: RawRepresentable, Codable, Equatable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        /// The mounting that was measured in this session, or a stored one that the sensor has confirmed.
        public static let calibrated = Self(rawValue: "calibrated")
        /// A mounting of the last hours, only the starting point until `calibrated`.
        public static let restored = Self(rawValue: "restored")
        /// The boot has moved in its mounting: the one before is not valid any more.
        public static let slipped = Self(rawValue: "slipped")
        /// The phone has sent its time to the sensor. Nobody knows whether it arrived.
        public static let syncSent = Self(rawValue: "syncSent")
        /// `PacketClock` and `PacketRecovery` begin anew: another connection, or START.
        public static let linkStarted = Self(rawValue: "linkStarted")
        /// Raw records given up because the disk stayed full.
        public static let droppedRaw = Self(rawValue: "droppedRaw")
    }
    public var kind: Kind
    public var side: Side?
    /// Seconds on the session clock. nil for `droppedRaw`.
    public var t: Double?
    /// Packets of this side that this recording has handed to the journal before. Two equal times have an order with it.
    /// The name must not contain "packet", see `RunJournal.closedRaw`.
    public var after: Int?
    public var mount: MountCalibration?
    /// Records since the note before, for `droppedRaw`.
    public var count: Int?
    public init(_ kind: Kind, side: Side? = nil, t: Double? = nil, after: Int? = nil, mount: MountCalibration? = nil, count: Int? = nil) {
        self.kind = kind; self.side = side; self.t = t; self.after = after; self.mount = mount; self.count = count
    }
}
