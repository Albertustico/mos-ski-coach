import Foundation
import MosFusion

public enum Discipline: String, CaseIterable, Codable, Sendable {
    case parallel = "Parallel", carving = "Carving", short = "Short Turns", moguls = "Moguls", powder = "Powder"

    /// nil: the turn lies between the styles or was not measured reliably.
    /// Moguls, ruts and chopped snow look the same to the sensors, and so do powder and slush. These two styles are only
    /// used if the rider has chosen them, and then only for turns that fit.
    public init?(_ turn: TurnMetrics, chosen: Discipline? = nil) {
        guard turn.reliable == true, turn.quality != nil, let prediction = turn.prediction else { return nil }
        if chosen == .moguls, prediction.uneven == true { self = .moguls; return }
        if chosen == .powder, prediction.snow == .soft { self = .powder; return }
        guard let style = prediction.style else { return nil }
        self.init(style, chosen: chosen)
    }
    /// A medium turn is neither clearly short nor clearly long. It fits both, so only the choice of the rider decides.
    init?(_ style: TurnStyle, chosen: Discipline?) {
        if style == .medium, chosen == .carving || chosen == .short { self = chosen! } else { self.init(style) }
    }
    /// nil for medium turns: neither clearly short nor clearly long.
    init?(_ style: TurnStyle) {
        switch style {
        case .medium: return nil
        case .short: self = .short
        case .long: self = .carving
        case .skidded: self = .parallel
        }
    }

    public var skills:[SkiSkill] {
        switch self {
        case .parallel: return [.parallel,.linking,.balance,.control]
        case .carving: return [.control,.grip,.dynamic,.linking,.angle,.force]
        case .short: return [.linking,.parallel,.grip,.dynamic]
        case .moguls: return [.control,.absorption,.linking]
        case .powder: return [.balance,.linking,.parallel]
        }
    }

    /// How the Alto:IQ and the segments of new runs weigh the four parts.
    public var contract: ScoreContract { self == .short ? .short : .standard }
    // Only for segments of runs saved before the contracts, so that their values stay as they were. No source for the numbers.
    // Ordered balance / edging / rotary / rhythm.
    public var weights: [Double] {
        switch self {
        case .parallel: return [0.30,0.15,0.35,0.20]
        case .carving: return [0.20,0.45,0.25,0.10]
        case .short: return [0.15,0.20,0.30,0.35]
        case .moguls: return [0.35,0.10,0.20,0.35]
        case .powder: return [0.40,0.10,0.15,0.35]
        }
    }
    func earlierScore(_ quality: TurnQuality) -> Int {
        Int((zip(quality.axes,weights).reduce(0.0) { $0 + $1.0 * $1.1 }*1.6).rounded())
    }
}

public enum SkiSkill: String, CaseIterable, Sendable {
    case parallel = "Bringing your skis parallel"
    case balance = "Refining your pace balance"
    case absorption = "Absorbing moguls"
    case control = "Turning without skidding"
    case grip = "Starting turns with grip"
    case dynamic = "Skiing dynamically"
    case linking = "Smoothly linking turns"
    case angle = "Getting lower to the snow"
    case force = "Dialing up the G-force"

    public var exercise: Exercise {
        switch self {
        case .parallel: return .tracks
        case .balance,.absorption: return .steps
        case .control: return .outside
        case .grip,.angle: return .tracks
        case .dynamic: return .leapers
        case .linking: return .steps
        case .force: return .javelin
        }
    }
    public var unit: String {
        switch self {
        case .angle: return "°"
        case .force: return " g"
        default: return "%"
        }
    }
    public func measurement(_ t: TurnMetrics) -> Double? {
        guard t.reliable == true else { return nil }
        switch self {
        case .parallel: return Metric.parallel.reading(t)
        case .balance: return t.quality?.balance
        case .absorption: return Metric.stability.reading(t).map { max(0,100-10*abs($0)) }
        case .control: return t.quality?.rotary
        case .grip: return t.earlyEdging
        case .dynamic: return t.quality?.edging
        case .linking: return t.quality.flatMap { $0.rhythmKnown == false ? nil : $0.rhythm }
        case .angle: return t.maxEdge
        case .force: return t.gPeak
        }
    }
    /// Edge angle and G-force are only shown. Nobody should ski for a higher number there, so they have no level.
    public var leveled: Bool { self != .angle && self != .force }
    /// nil for a skill without levels.
    public func target(_ level: Int) -> Double? {
        guard leveled else { return nil }
        let factor = Double(min(30,max(1,level))-1)/29
        return 25+factor*70
    }
    public func level(_ value: Double) -> Int {
        (1...30).last { n in target(n).map { $0 <= value } ?? false } ?? 0
    }

    public var tip: String {
        switch self {
        case .parallel: return "Match the direction of your skis through the arc. Watch the difference between the two boots."
        case .balance: return "Keep both feet underneath you as the pitch changes. Compare your centered balance across turns."
        case .absorption: return "Let the legs flex over each bump. Fore/aft stability is a proxy for this drill."
        case .control: return "Trace a rounded arc. Keep the two skis pointing together through the finish."
        case .grip: return "Release the old edges together and roll progressively into the next arc."
        case .dynamic: return "Let both legs soften through the transition. Build the new edge gradually."
        case .linking: return "Count each change. Keep the time between left and right turns even."
        case .angle: return "Tip both boots together within your range of control. Compare the two angles."
        case .force: return "Stay centered as load builds through the arc. Compare smooth turns at the same pace."
        }
    }
}

public struct SkillSegment: Sendable {
    public let discipline: Discipline
    /// Value for comparing segments of one style and one `scale`, from 3 turns on. It is no Alto:IQ, see `AltoScore`.
    public let iq: Int
    /// What made the value: the score version and the id of the `ScoreContract`, or `earlier`. Values of different scales are never compared.
    public let scale: String
    public static let earlier = "segment.1"
    public let metrics: [SkiSkill:Double]
    /// Mean of the readings behind the skills of `Discipline.path` that are no `SkiSkill`.
    public let readings: [Metric:Double]
    public private(set) var turnRange = 0..<0
    /// Turns in which a wedge was looked for, and those where one is suspected. Never a size of the wedge.
    public private(set) var wedgeChecked = 0, wedgeSuspected = 0
    /// Seconds between two turns that still belong together.
    static let longestGap = 2.0
    public init(discipline: Discipline, iq: Int, metrics: [SkiSkill:Double], readings: [Metric:Double] = [:], scale: String? = nil) {
        self.discipline = discipline
        self.scale = scale ?? Self.scale(discipline, AltoScore.currentVersion)
        self.iq = iq
        self.metrics = metrics
        self.readings = readings
    }
    /// The version belongs to it, because the four parts can change while their weights stay.
    static func scale(_ discipline: Discipline, _ version: String?) -> String {
        guard let version, ScoreContract.applies(to: version) else { return earlier }
        return version + "|" + discipline.contract.id
    }
    public func average(_ skill: PathSkill) -> Double? {
        switch skill.source {
        case .skill(let s): return metrics[s]
        case .metric(let m): return readings[m]
        case .none: return nil
        }
    }

    /// Input is one run in chronological order. Break at gaps and changes of style. `scoreVersion`: that of the run. The
    /// values are not stored, so a run of an older version is weighed the way it was then.
    public static func split(_ turns:[TurnMetrics], scoreVersion: String? = AltoScore.currentVersion) -> [Self] {
        let contracts = ScoreContract.applies(to: scoreVersion)
        var segments = [Self]()
        var group = [TurnMetrics]()
        var style: Discipline?
        var startIndex = 0
        func emit() {
            defer { group.removeAll(keepingCapacity:true) }
            guard group.count >= 3, let style, let quality = TurnQuality.average(group.compactMap(\.quality)) else { return }
            var metrics = [SkiSkill:Double]()
            for skill in SkiSkill.allCases {
                let values = group.compactMap(skill.measurement).filter(\.isFinite)
                if !values.isEmpty { metrics[skill] = values.reduce(0,+)/Double(values.count) }
            }
            var readings = [Metric:Double]()
            for metric in [Metric.shape,.similarity,.sync] { readings[metric] = metric.meanValue(group) }
            var result = Self(discipline:style,iq:contracts ? style.contract.value(quality) : style.earlierScore(quality),
                              metrics:metrics,readings:readings,scale:Self.scale(style, scoreVersion))
            result.turnRange = startIndex..<(startIndex + group.count)
            result.wedgeChecked = group.filter { $0.wedge != nil }.count
            result.wedgeSuspected = group.filter { $0.wedge == true }.count
            segments.append(result)
        }
        for (index,t) in turns.enumerated() {
            let next = Discipline(t)
            if next != style || (group.last.map { t.start-$0.end > longestGap } ?? false) { emit() }
            style = next
            if style != nil {
                if group.isEmpty { startIndex = index }
                group.append(t)
            }
        }
        emit()
        return segments
    }
}

/// Both need the elements in order of time, the newest first.
public extension Sequence {
    /// Without the values that cannot be compared with newer ones: in each style only the scale of its newest segment stays.
    func comparable(_ segment: (Element) -> SkillSegment) -> [Element] {
        var scales = [Discipline:String]()
        return filter { element in
            let s = segment(element)
            if scales[s.discipline] == nil { scales[s.discipline] = s.scale }
            return scales[s.discipline] == s.scale
        }
    }
    /// The best one among those of the same style and scale as the newest one. Styles are not ranked against each other.
    func bestLikeNewest(_ segment: (Element) -> SkillSegment) -> Element? {
        let all = comparable(segment)
        guard let style = all.first.map({ segment($0).discipline }) else { return nil }
        return all.filter { segment($0).discipline == style }.max { segment($0).iq < segment($1).iq }
    }
}

public struct SkillReport: Sendable {
    public let best: [Discipline:Int]
    public let averages: [SkiSkill:Double]
    private let readings: [Metric:Double]
    private let supports: [String:Int]
    /// Median and middle half of all segments of this style among the last 50, next to the best ones above. The middle
    /// half needs four segments. Styles are never mixed.
    public let typical: Int?
    public let usual: ClosedRange<Int>?
    public let count: Int
    private let discipline: Discipline
    public let leaders:[Int]
    public let included: Int
    /// Over the newest segments of this style, not the best ones. nil: a wedge was never looked for.
    public let wedge: (suspected: Int, checked: Int)?
    /// Without a segment of this style among the last 50. Older ones of the season are not forgotten.
    public var emptyNote: String {
        best[discipline] == nil ? "No \(discipline.rawValue) segment this season yet. It takes three turns in a row in this style."
            : "No \(discipline.rawValue) segment among your last 50. Your season best stays, and so does every level you earned."
    }
    public init(newestFirst: [SkillSegment], discipline: Discipline) {
        self.discipline = discipline
        let window = newestFirst.prefix(50).comparable { $0 }
        best = Dictionary(grouping:newestFirst.comparable { $0 },by:\.discipline).compactMapValues { $0.map(\.iq).max() }
        let newest = window.filter { $0.discipline == discipline }.prefix(Self.recentSegments)
        let checked = newest.reduce(0) { $0 + $1.wedgeChecked }
        wedge = checked > 0 ? (newest.reduce(0) { $0 + $1.wedgeSuspected }, checked) : nil
        let same = window.filter { $0.discipline == discipline }.sorted { $0.iq > $1.iq }
        let top = same.prefix(5)
        count = same.count
        typical = OfflineCoach.median(same.map { Double($0.iq) }).map { Int($0.rounded()) }
        usual = same.count < 4 ? nil : same[same.count - 1 - same.count/4].iq...same[same.count/4].iq
        leaders = top.map(\.iq)
        included = top.count
        var result = [SkiSkill:Double]()
        for skill in SkiSkill.allCases {
            let values = top.compactMap { $0.metrics[skill] }.filter(\.isFinite)
            if !values.isEmpty { result[skill] = values.reduce(0,+)/Double(values.count) }
        }
        averages = result
        var means = [Metric:Double]()
        for metric in Set(top.flatMap(\.readings.keys)) {
            let values = top.compactMap { $0.readings[metric] }.filter(\.isFinite)
            if !values.isEmpty { means[metric] = values.reduce(0,+)/Double(values.count) }
        }
        readings = means
        supports = Dictionary(uniqueKeysWithValues:(discipline.path + discipline.extras).map { card in
            (card.key,top.filter { $0.average(card)?.isFinite == true }.count)
        })
    }
    public static let recentSegments = 10
    /// For the drill that makes the snowplow smaller, the only one with this reading. It is no level and no target.
    public func wedgeNote(_ card: PathSkill) -> String? {
        guard card.title == "Making your snowplow smaller", let wedge else { return nil }
        return "Possible wedge in \(wedge.suspected) of your last \(wedge.checked) checked turns. An estimate from the boots, not a width."
    }
    /// Fewer segments than this are too few for an estimated level.
    public static let neededSupport = 3
    /// How many of the `included` segments really have a reading for this card. Show it as "3 of 5".
    public func support(_ skill: PathSkill) -> Int { supports[skill.key] ?? 0 }
    public func average(_ skill: PathSkill) -> Double? {
        switch skill.source {
        case .skill(let s): return averages[s]
        case .metric(let m): return readings[m]
        case .none: return nil
        }
    }
    /// The measured card of the path with the lowest level. A card without a level is never recommended.
    public var recommendedCard: PathSkill? {
        discipline.path.compactMap { card in card.level(average(card)).map { (card,$0) } }.min { $0.1 < $1.1 }?.0
    }
    public var recommended: SkiSkill? {
        discipline.skills.filter { $0.leveled && averages[$0] != nil }.min { $0.level(averages[$0] ?? 0) < $1.level(averages[$1] ?? 0) }
    }
}

/// Mean relative decrease in boot acceleration near the transition, not a pressure measurement.
/// Both arrays must be chronological and use the same time base.
public func releaseEstimate(turns:[TurnMetrics],samples:[TrackPoint]) -> Double? {
    var index = 0
    var values = [Double]()
    for turn in turns where turn.reliable == true && turn.duration > 0 && turn.gPeak > 0 {
        let start = turn.end - min(0.35,turn.duration*0.25)
        while index < samples.count && samples[index].t < start { index += 1 }
        var readings = [Double]()
        while index < samples.count && samples[index].t <= turn.end {
            let g = samples[index].g
            if g.isFinite && g > 0 { readings.append(g) }
            index += 1
        }
        if readings.count >= 2,let g = OfflineCoach.median(readings) {
            values.append(max(0,100*(1-g/turn.gPeak)))
        }
    }
    return values.isEmpty ? nil : values.reduce(0,+)/Double(values.count)
}
