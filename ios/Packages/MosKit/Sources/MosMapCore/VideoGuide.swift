import Foundation
import MosFusion

/// Shown before a video is filmed or imported. Advice only: the app cannot check any of it.
public enum FilmingGuide {
    public static let title = "Before you film"
    public static let rules = [
        "The filmer stands still beside the skiing line, somewhere safe and easy to see.",
        "Never in the middle of the piste or in a blind turn. Make way for others.",
        "Nobody films while skiing.",
        "Ask the person in the picture before you film or keep a video of them.",
        "Tip: film about ten turns. That promises no score, so never ski on or stop in a bad place for it.",
    ]
}

/// What a number beside or inside a video stands for.
public enum VideoLabel {
    /// One single turn. It is not the Alto:IQ.
    public static let turnQuality = "Turn quality"
    /// The 8 turns behind the Alto:IQ, and only when the video shows all of them.
    public static let window = "\(ScoreName.title) · 8-turn window"

    /// The Alto:IQ of a run beside its video. `turns`: all turns of the run in order of time, `range`: the ones behind the
    /// score. nil unless all of them lie in the confirmed part of the video.
    public static func windowScore(_ score: Int?, range: Range<Int>?, turns: [TurnMetrics], sync: VideoSync?) -> Int? {
        guard let score, let sync, let range, range.count == AltoScore.turnsNeeded,
              range.lowerBound >= 0, range.upperBound <= turns.count,
              sync.covers(track: turns[range.lowerBound].start, to: turns[range.upperBound - 1].end) else { return nil }
        return score
    }

    /// The live score while the app films: nil as long as its window began before the recording.
    public static func windowScore(_ score: AltoScore?, recordedFrom: Double?) -> Int? {
        guard let score, let recordedFrom, score.start >= recordedFrom else { return nil }
        return score.value
    }
}
