import Foundation

/// A press on the AirPods or on the lock screen.
public enum HeadsetPress: Equatable, Sendable {
    case mute, unmute, accept, listen
    /// `riding`: skiing, or nobody knows whether the rider stands. The microphone never opens then, and nothing is accepted.
    /// A muted coach always speaks again with the first press, also at a stop, because its answer would not be heard.
    public init(riding: Bool, muted: Bool, offered: Bool) {
        self = muted ? .unmute : riding ? .mute : offered ? .accept : .listen
    }
}

/// What one opening of the microphone has heard, without the microphone. The recogniser runs on the phone and sends the
/// whole sentence again and again while it grows.
public struct Listening: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// "Hey Coach" was heard: the tone, and the question may follow.
        case woke
        /// Words of the question so far. A pause after them ends the question.
        case heard(String)
        /// The question is over.
        case finish
        /// Nobody has called the coach. Close without a word.
        case cancel
    }
    /// Opened for "Hey Coach", not by a button.
    public let wake: Bool
    /// Still waits for "Hey Coach".
    public private(set) var armed: Bool
    public private(set) var question = ""
    /// Seconds without the wake words before the microphone is opened anew, and seconds for a question.
    public static let wait = 48, patience = 6
    /// Seconds of silence that end a question.
    public static let pause = 1.3
    public init(wake: Bool) { self.wake = wake; armed = wake }

    public mutating func hear(_ text: String?, final: Bool = false, failed: Bool = false) -> [Step] {
        var steps = [Step]()
        if armed {
            guard let text, Wake.tail(text) != nil else { return final || failed ? [.cancel] : [] }
            armed = false
            steps.append(.woke)
        }
        if let words = wake ? text.flatMap(Wake.tail) : text, !words.isEmpty {
            question = words
            steps.append(.heard(words))
        }
        if final || failed { steps.append(.finish) }
        return steps
    }
}
