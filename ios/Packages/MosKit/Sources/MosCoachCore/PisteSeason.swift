import Foundation
import MosFusion
import MosMapCore

/// One season on one piste: every run that went along it, and the best Alto:IQ that was scored on it.
/// A run counts as a whole, the map does not say which of its segments lay on the piste.
public struct PisteSeason: Sendable {
    public struct Visit: Sendable, Identifiable {
        public let id: String
        public let start: Date
        /// nil if the scored 8 turns of the run did not all lie on this piste.
        public let score: Int?
    }
    /// The latest first.
    public let runs: [Visit]
    /// Only among scores of the style and score version of the latest one, see `comparableScores`.
    public let best: Int?
    public let style: TurnStyle?

    /// `season`: year in which it began, see `SeasonCalendar.year`. Damaged runs stay out.
    public init(_ matches: [PisteProgress.Match], piste: Int, season: Int) {
        let went = Array(PisteProgress.Match.inOrder(matches.filter {
            !$0.damaged && $0.pistes.contains(piste) && SeasonCalendar.year(of: $0.start) == season
        }).reversed())
        func sample(_ match: PisteProgress.Match) -> PisteSample? { match.sample.flatMap { $0.context.piste == piste ? $0 : nil } }
        runs = went.map { Visit(id: $0.id, start: $0.start, score: sample($0)?.values[.iq]) }
        let scored = went.compactMap(sample).filter { $0.values[.iq] != nil }
        let latest = scored.first?.context
        style = latest?.style
        best = scored.filter { $0.context.style == latest?.style && $0.context.version == latest?.version }.compactMap { $0.values[.iq] }.max()
    }
}
