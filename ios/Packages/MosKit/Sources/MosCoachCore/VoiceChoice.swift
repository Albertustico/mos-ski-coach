import Foundation

/// Who speaks. The studio recordings are the standard, and only what has none, for example a number, is read by an iOS voice.
/// A chosen iOS voice reads every sentence. Sounds stay the same.
public enum VoiceChoice: Equatable, Sendable {
    public static let key = "voiceID"
    case studio, system(String)
    /// The chosen voice is not on this phone or reads no English. The recordings speak, and the choice is kept.
    case missing

    /// `language`: of the voice with this identifier, nil if it is not installed.
    public init(_ saved: String?, language: String?) {
        guard let saved, !saved.isEmpty else { self = .studio; return }
        self = language.map(Self.reads) == true ? .system(saved) : .missing
    }
    public static func reads(_ language: String) -> Bool { language == "en" || language.hasPrefix("en-") }

    public var note: String {
        switch self {
        case .studio: return "The recordings speak. Sentences without one, such as numbers, are read by an iOS voice."
        case .system: return "This voice reads every sentence instead of the recordings. Tones stay the same."
        case .missing: return "The chosen voice is not installed on this phone. The studio recordings speak until it is back."
        }
    }
}
