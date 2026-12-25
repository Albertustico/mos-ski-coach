import Foundation

/// What the database holds of the coach's targets and focus. A fault is no empty profile: only what is `usable` or `absent` may be
/// written over, everything else keeps its bytes until the rider resets the learning profile.
public enum StoredMemory: Equatable, Sendable {
    case absent, usable(CoachMemory)
    /// The bytes are there, but nobody can read them.
    case undecodable
    /// Several different profiles. Which one is right is not known.
    case ambiguous
    /// The database did not answer.
    case inaccessible

    /// `rows`: the bytes of every stored profile, nil if they could not be fetched.
    public init(_ rows: [Data]?) {
        guard let rows else { self = .inaccessible; return }
        // an earlier version left an empty one behind when it could not encode
        let kept = Set(rows.filter { !$0.isEmpty })
        guard let data = kept.first else { self = .absent; return }
        guard kept.count == 1 else { self = .ambiguous; return }
        self = (try? JSONDecoder().decode(CoachMemory.self, from: data)).map(Self.usable) ?? .undecodable
    }

    /// nil if a number in it is not finite. Then nothing may be written.
    public static func data(_ memory: CoachMemory) -> Data? { try? JSONEncoder().encode(memory) }

    /// For the next recording. Without a usable profile the coach begins with its defaults.
    public var memory: CoachMemory { if case .usable(let m) = self { return m } else { return CoachMemory() } }
    /// Whether something that began with this may be stored.
    public var maySave: Bool {
        switch self {
        case .absent, .usable: return true
        case .undecodable, .ambiguous, .inaccessible: return false
        }
    }
    /// For the ski screen. Recording goes on as usual.
    public var problem: String? {
        switch self {
        case .absent, .usable: return nil
        case .inaccessible: return "The coach cannot open its saved targets right now. It starts with standard targets and changes nothing that is saved."
        case .undecodable, .ambiguous: return "The coach's saved targets cannot be read. They are kept unchanged, and new ones are not saved. Reset the learning profile in Settings to start again."
        }
    }
}
