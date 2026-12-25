import Foundation

/// The languages the coach can speak. The recordings and everything on the screen are English.
public enum SpokenLanguage: Equatable, Sendable {
    case english, german
    /// `voice`: the language of an iOS voice, such as "de-AT". nil: there are no texts for it.
    public init?(voice: String) {
        switch voice.prefix(while: { $0 != "-" }) {
        case "en": self = .english
        case "de": self = .german
        default: return nil
        }
    }
    /// What the rider may say: the words of both languages are understood, so the recogniser of the other one is better than none.
    public var recognizers: [String] { self == .german ? ["de-DE", "en-US"] : ["en-US", "de-DE"] }
}

/// Who speaks. The studio recordings are the standard, and only what has none, for example a number, is read by an iOS voice.
/// A chosen iOS voice reads every sentence, in its own language. Sounds stay the same.
public enum VoiceChoice: Equatable, Sendable {
    public static let key = "voiceID"
    case studio, system(String, SpokenLanguage)
    /// The chosen voice is not on this phone or reads neither English nor German. The recordings speak, and the choice is kept.
    case missing

    /// `language`: of the voice with this identifier, nil if it is not installed.
    public init(_ saved: String?, language: String?) {
        guard let saved, !saved.isEmpty else { self = .studio; return }
        self = language.flatMap(SpokenLanguage.init(voice:)).map { .system(saved, $0) } ?? .missing
    }
    /// What the rider hears. The recordings are English.
    public var language: SpokenLanguage { if case .system(_, let language) = self { return language } else { return .english } }

    public var note: String {
        switch self {
        case .studio: return "The recordings speak. Sentences without one, such as numbers, are read by an iOS voice."
        case .system(_, .german): return "This voice reads every sentence in German instead of the recordings. The screen stays English, and the coach listens in German. The greeting and the end of the day use your first name. Tones stay the same."
        case .system: return "This voice reads every sentence instead of the recordings. The greeting and the end of the day use your first name. Tones stay the same."
        case .missing: return "The chosen voice is not installed on this phone. The studio recordings speak until it is back."
        }
    }
}
