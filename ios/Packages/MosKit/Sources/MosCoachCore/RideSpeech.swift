import Foundation

/// How fast an iOS voice reads, so that no sentence takes longer than `RideSpeech.longest` during a descent. It begins with a careful
/// guess and learns from every sentence the voice has read to the end on this phone. Stored in "voicePace.v1".
public struct SpeechPace: Codable, Equatable, Sendable {
    /// Characters per second. The guess is not measured on an iPhone.
    static let guess = 14.0
    /// Until the first sound.
    static let latency = 0.4
    private var recent = [String: [Double]]()
    public init() {}
    /// The slowest of the last sentences counts.
    private func pace(_ voice: String) -> Double { recent[voice]?.min() ?? Self.guess }
    public func isMeasured(_ voice: String) -> Bool { recent[voice]?.isEmpty == false }
    public func seconds(_ text: String, voice: String) -> Double { Self.latency + Double(SpokenText.prepare(text).count) / pace(voice) }
    /// A sentence was read to the end, or stopped after `seconds`: then it is at least that slow. Short ones prove little.
    /// false: nothing was learned.
    @discardableResult public mutating func learn(_ text: String, voice: String, seconds: Double) -> Bool {
        let length = SpokenText.prepare(text).count
        guard length >= 20, seconds.isFinite, seconds > Self.latency + 0.2, seconds < 60 else { return false }
        recent[voice] = Array(((recent[voice] ?? []) + [Double(length) / (seconds - Self.latency)]).suffix(5))
        return true
    }
}

/// What an iOS voice may read while the rider skis.
public enum RideSpeech {
    /// Seconds. The studio recordings for the descent are all shorter.
    public static let longest = 4.0
    /// The same hints in fewer words, for the recordings whose text takes an iOS voice too long.
    static let short = [
        "rot_005": "Keep the skis moving as a pair.",
        "rot_004": "The skis came round together there.",
        "bal_002": "Keep your ankles soft.",
        "bal_008": "Feel for light contact at the shin.",
        "rhy_001": "Let the finish lead into the next turn.",
        "rhy_004": "Think even space, not even speed.",
        "rhy_005": "Finish the turn before the next one.",
        "sym_002": "The left turn is catching up.",
        "sym_005": "The same shape on both sides now.",
        "sym_008": "Match the start of the right turn.",
        "beat_003": "I've found a regular beat.",
        "chl_006": "Halfway there.",
        "chl_007": "Halfway through, same shape.",
        "chl_008": "Ten seconds left."
    ]
    /// `clip`: the recording the text belongs to. nil: there is nothing short enough, so the rider hears nothing.
    public static func line(_ text: String, clip: String?, voice: String, pace: SpeechPace) -> String? {
        [text, clip.flatMap { short[$0] }].compactMap { $0 }.first { pace.seconds($0, voice: voice) <= longest }
    }
    /// The longest sentence with this voice, for the settings.
    public static func note(_ texts: [String: String], voice: String, pace: SpeechPace) -> String {
        let all = texts.compactMap { line($0.value, clip: $0.key, voice: voice, pace: pace) }
        let top = all.map { pace.seconds($0, voice: voice) }.max() ?? 0
        let left = texts.count - all.count
        return "Longest hint while skiing: about \(String(format: "%.1f", top)) s, \(pace.isMeasured(voice) ? "measured with this voice" : "not measured yet, play a sample"). Limit \(Int(longest)) s."
            + (left > 0 ? " \(left) hint\(left == 1 ? " is" : "s are") left out, because this voice is too slow for \(left == 1 ? "it" : "them")." : "")
    }
}
