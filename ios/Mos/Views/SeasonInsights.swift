import MosCoachCore
import MosFusion
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

// MARK: Values

/// Days that a summary covers.
enum Period: Hashable {
    case day(Date), season(Int)

    func contains(_ date: Date) -> Bool {
        switch self {
        case .day(let d): return Calendar.current.isDate(d, inSameDayAs: date)
        case .season(let year): return SeasonIndex.year(of: date) == year
        }
    }
    var title: String {
        switch self {
        case .day(let d): return Show.shortDay(d)
        case .season(let year): return SeasonIndex.name(year)
        }
    }
}

/// How long the app recorded and how much of it was skiing.
enum SkiTime {
    /// Time inside the detected runs. A recording started by hand may contain lifts and is left out.
    static func skiing(_ runs: [Run]) -> Double {
        TimeSpans.covered(runs.filter { $0.summary.phone?.manual != true }.map { ($0.start, $0.end) })
    }
    /// From START to END. A recording that was cut off counts up to its last saved run.
    static func recording(_ runs: [Run]) -> Double {
        var seen = Set<PersistentIdentifier>(), spans: [(start: Date, end: Date)] = []
        for run in runs {
            guard let session = run.session, seen.insert(session.persistentModelID).inserted,
                  let end = session.end ?? session.runs.map(\.end).max() else { continue }
            spans.append((session.start, end))
        }
        return TimeSpans.covered(spans)
    }
}

/// Highest point of a run. The track is read once, because a season has many.
@MainActor enum Peak {
    private static var known: [PersistentIdentifier: Double?] = [:]
    static func of(_ run: Run) -> Double? {
        let id = run.persistentModelID
        if let value = known[id] { return value }
        let value = run.track.compactMap(\.shownAltitude).max()
        known.updateValue(value, forKey: id)
        return value
    }
    /// Reads the tracks bit by bit, so that the screen stays responsive.
    static func prepare(_ runs: [Run]) async {
        for run in runs {
            if Task.isCancelled { return }
            _ = of(run)
            await Task.yield()
        }
    }
    static func highest(_ runs: [Run]) -> (run: Run, metres: Double)? {
        var best: (run: Run, metres: Double)?
        for run in runs { if let v = of(run), v > (best?.metres ?? -.infinity) { best = (run, v) } }
        return best
    }
}

/// Share of each turn type. Only reliable turns have one, all others are counted as unknown.
struct TurnTypes {
    struct Share: Identifiable {
        let kind: TurnStyle
        let count: Int
        /// Turns per minute.
        let tempo: Double?
        var id: TurnStyle { kind }
    }
    let shares: [Share]
    let total: Int
    var unknown: Int { total - shares.reduce(0) { $0 + $1.count } }

    /// A turn between two styles has none.
    static func kind(_ turn: TurnMetrics) -> TurnStyle? { turn.reliable == true ? turn.prediction?.style : nil }

    /// `total` also counts turns of runs without technique, whose rows are not in `rows`.
    init(_ rows: [TurnMetrics], total: Int? = nil) {
        self.total = max(total ?? 0, rows.count)
        let groups = Dictionary(grouping: rows.filter { Self.kind($0) != nil }) { Self.kind($0) }
        shares = TurnStyle.allCases.compactMap { kind in
            guard let turns = groups[kind], !turns.isEmpty else { return nil }
            return Share(kind: kind, count: turns.count, tempo: RunAnalysis.tempo(turns))
        }
    }
}

/// Value whose daily average can be followed over a season.
enum TrendValue: Hashable {
    case metric(Metric), figure(TurnFigure)

    @MainActor static let all: [TrendValue] = [.figure(.iq)] + Metric.pillars.indices.map { .figure(.pillar($0)) } + [.figure(.tempo), .figure(.peakG), .figure(.smoothness)]
        + MetricsView.fields.map { .metric($0) }

    var title: String {
        switch self {
        case .metric(let m): return m.label
        case .figure(let f): return f.title
        }
    }
    var definition: String {
        switch self {
        case .metric(let m): return m.definition
        case .figure(let f): return f.definition
        }
    }
    func mean(_ rows: [TurnMetrics]) -> Double? {
        switch self {
        case .metric(let m): return m.meanValue(rows)
        case .figure(.tempo): return RunAnalysis.tempo(rows.filter { $0.reliable == true })
        case .figure(.smoothness): return EdgingSmoothness.of(rows)?.value
        case .figure(let f):
            let values = rows.compactMap { f.reading($0) }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
    }
    func text(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "--" }
        switch self {
        case .metric(let m): return m.text(v)
        case .figure(let f): return f.text(v)
        }
    }
    /// Scale of the drawing. The score starts at 80 as in the reference unless a day lies below it.
    @MainActor func scale(_ values: [Double]) -> ClosedRange<Double> {
        let high = values.max() ?? 1
        switch self {
        case .figure(.iq): return min(80, ((values.min() ?? 80) / 20).rounded(.down) * 20)...160
        case .figure(.pillar), .figure(.smoothness): return 0...100
        case .metric(let m) where m.unit == "%": return 0...100
        default: return 0...TurnBars.limit(high)
        }
    }
}

/// Turns of the rated runs of one ski day.
struct TrendDay: Identifiable {
    let id: Date
    let rows: [TurnMetrics]

    /// Oldest day first. Runs without technique are left out, they are not zero.
    @MainActor static func load(_ runs: [Run]) async -> [TrendDay] {
        var days = [Date: [TurnMetrics]]()
        for run in runs {
            let summary = run.summary
            guard summary.rated, summary.countsInTotals else { continue }
            if Task.isCancelled { return [] }
            let turns = run.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.metricsData) }
            days[Calendar.current.startOfDay(for: run.start), default: []] += turns
            await Task.yield()
        }
        return days.map { TrendDay(id: $0.key, rows: $0.value) }.sorted { $0.id < $1.id }
    }
}

// MARK: Goals

/// The part of a chart that belongs to the next level of a skill. The levels are Alto's own, not values of other skiers.
struct SkillGoal {
    let level: Int
    let value: Double
    let text: String

    /// Edge angle and G-force get no goal, because nobody should ski for a higher number there.
    static func of(_ skill: SkiSkill?, average: Double?, trained: Int?) -> SkillGoal? {
        guard let skill, skill.leveled, let average, average.isFinite else { return nil }
        let level = trained ?? min(30, skill.level(average) + 1)
        return skill.target(level).map { SkillGoal(level: level, value: $0, text: skill.text($0)) }
    }
}

extension Metric {
    /// Skill whose level is measured with exactly this value.
    var skill: SkiSkill? {
        switch self {
        case .parallel: return .parallel
        case .early: return .grip
        default: return nil
        }
    }
}
extension AppModel {
    func goal(_ skill: SkiSkill?, average: Double?) -> SkillGoal? {
        .of(skill, average: average, trained: skill != nil && skill == card?.skill ? training.level : nil)
    }
}

// MARK: Cards

/// Best moments of a day or a season. Each row opens what is behind it.
struct Highlight: Identifiable {
    let symbol: String
    let title: String
    let value: String
    let route: Route
    var id: String { title }

    @MainActor static func day(_ runs: [Run]) -> [Highlight] {
        let counted = runs.counted
        var out = [Highlight]()
        // newest first, of the style skied last
        let segments = runs.sorted { $0.start > $1.start }.flatMap { run in
            RunAnalysis.of(run).segments.enumerated().reversed().map { i, s in (route: Route.segment(run.persistentModelID, i), segment: s) }
        }
        if let best = segments.bestLikeNewest(\.segment) {
            out.append(Highlight(symbol: "star", title: "Best segment", value: "\(best.segment.discipline.rawValue), \(best.segment.iq)", route: best.route))
        }
        if let run = counted.max(by: { $0.descent < $1.descent }), run.descent > 0 {
            out.append(Highlight(symbol: "arrow.down.right", title: "Longest descent", value: "Run \(run.number), \(Show.height(run.descent))", route: .trace(run.persistentModelID, nil, .altitude)))
        }
        if let run = counted.max(by: { $0.turnCount < $1.turnCount }), run.turnCount > 0 {
            out.append(Highlight(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Most turns", value: "Run \(run.number), \(Show.turnText(run.turnCount))", route: .run(run.persistentModelID)))
        }
        if let top = Peak.highest(counted) { out.append(peak(top.run, top.metres)) }
        return out
    }

    @MainActor static func season(_ runs: [Run], _ entries: [SeasonIndex.Entry]) -> [Highlight] {
        let counted = runs.counted
        let days = Dictionary(grouping: counted) { Calendar.current.startOfDay(for: $0.start) }
        var out = [Highlight]()
        if let best = entries.bestLikeNewest(\.segment) {
            out.append(Highlight(symbol: "star", title: "Best segment", value: "\(best.segment.discipline.rawValue), \(best.segment.iq), \(Show.shortDay(best.day))", route: best.route))
        }
        let height = days.mapValues { $0.reduce(0.0) { $0 + $1.descent } }
        if let top = height.max(by: { $0.value < $1.value }), top.value > 0 {
            out.append(Highlight(symbol: "arrow.down.right", title: "Day with the most vertical", value: "\(Show.shortDay(top.key)), \(Show.height(top.value))", route: .day(top.key)))
        }
        let turns = days.mapValues { $0.reduce(0) { $0 + $1.turnCount } }
        if let top = turns.max(by: { $0.value < $1.value }), top.value > 0 {
            out.append(Highlight(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Day with the most turns", value: "\(Show.shortDay(top.key)), \(Show.turnText(top.value))", route: .day(top.key)))
        }
        if let top = Peak.highest(counted) { out.append(peak(top.run, top.metres)) }
        return out
    }

    private static func peak(_ run: Run, _ metres: Double) -> Highlight {
        Highlight(symbol: "mountain.2", title: "Highest point", value: "\(Show.grouped(metres)) m", route: .trace(run.persistentModelID, nil, .altitude))
    }
}

struct HighlightCard: View {
    let title: String
    let items: [Highlight]
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Caps(title, size: 12, color: MosColor.text).padding(.bottom, 12)
                ForEach(items) { item in
                    Rectangle().fill(MosColor.line).frame(height: 1)
                    NavigationLink(value: item.route) {
                        HStack(spacing: 14) {
                            Image(systemName: item.symbol).font(.system(size: 18)).foregroundStyle(MosColor.deepTeal).frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Caps(item.title, size: 10)
                                Text(item.value).font(MosFont.of(15, .medium)).monospacedDigit()
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                        }.frame(minHeight: 64).contentShape(Rectangle())
                    }.accessibilityElement(children: .combine)
                }
            }.padding(.horizontal, 22).padding(.top, 21).padding(.bottom, 8).instrumentCard()
        }
    }
}

/// One bar for each turn type with its number of turns and its tempo. A bar opens the runs with these turns.
struct TurnTypesCard: View {
    let types: TurnTypes
    let period: Period
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Caps("Turn types", size: 12, color: MosColor.text)
            if types.shares.isEmpty {
                Text("No turn type is known. That needs reliable turns with both boot sensors and a known speed.")
                    .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            }
            ForEach(types.shares) { share in
                NavigationLink(value: Route.kind(period, share.kind)) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(share.kind.title).font(MosFont.of(14, .medium))
                                Text("(\(Show.turnText(share.count)))").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                            }
                            GeometryReader { geo in
                                Capsule().fill(MosColor.tile)
                                Capsule().fill(MosColor.navy).frame(width: max(8, geo.size.width * CGFloat(share.count) / CGFloat(max(1, types.total))))
                            }.frame(height: 8)
                            Text("Tempo: \(share.tempo.map { Show.int($0) } ?? "--") turns/min").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    }.frame(minHeight: 58).contentShape(Rectangle())
                }.accessibilityElement(children: .combine).accessibilityHint("Opens the runs with these turns")
            }
            if types.unknown > 0, !types.shares.isEmpty {
                Text("\(Show.turnText(types.unknown)) without a reliable type").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
    }
}

/// Times, highlights and turn types below the runs of a day.
struct DaySummary: View {
    let date: Date
    let runs: [Run]
    var body: some View {
        let counted = runs.counted, year = SeasonIndex.year(of: date)
        if !counted.isEmpty {
            HStack {
                StatLink(title: "Recording", value: Show.hours(SkiTime.recording(counted)), route: .season(year, .recording))
                StatLink(title: "Skiing", value: Show.hours(SkiTime.skiing(counted)), route: .season(year, .skiing))
                StatLink(title: "Vertical", value: Show.height(counted.reduce(0.0) { $0 + $1.descent }), route: .season(year, .vertical))
                Stat(title: "Distance", value: Show.distance(counted.reduce(0.0) { $0 + $1.distance }))
            }.padding(22).instrumentCard()
            HighlightCard(title: "Day highlights", items: Highlight.day(runs))
            TurnTypesCard(types: TurnTypes(counted.flatMap { RunAnalysis.of($0).rows }), period: .day(date))
        }
    }
}

// MARK: Screens

/// Runs that contain one turn type.
struct KindView: View {
    let period: Period
    let kind: TurnStyle
    let runs: [Run]
    @State private var rows: [Row]?
    private struct Row: Identifiable { let run: Run; let count: Int; let total: Int; var id: PersistentIdentifier { run.persistentModelID } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let rows {
                    if rows.isEmpty { Text("No run has turns of this type.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary).padding(30) } else {
                        VStack(spacing: 0) {
                            ForEach(rows) { row in
                                if row.id != rows.first?.id { Rectangle().fill(MosColor.line).frame(height: 1) }
                                NavigationLink(value: Route.run(row.id)) { line(row) }.accessibilityElement(children: .combine).accessibilityHint("Opens the run")
                            }
                        }.padding(.horizontal, 22).padding(.vertical, 6).instrumentCard()
                    }
                } else { ProgressView().padding(40) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle("\(kind.title), \(period.title)")
        .task {
            var found = [Row]()
            for run in runs.reversed() where period.contains(run.start) && run.summary.countsInTotals {
                if Task.isCancelled { return }
                let turns = RunAnalysis.of(run).rows
                let count = turns.filter { TurnTypes.kind($0) == kind }.count
                if count > 0 { found.append(Row(run: run, count: count, total: turns.count)) }
                await Task.yield()
            }
            rows = found
        }
    }

    private func line(_ row: Row) -> some View {
        HStack(spacing: 15) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Run \(row.run.number), \(Show.shortDay(row.run.start))")
                    Spacer()
                    Text("\(row.count) of \(row.total) turns").monospacedDigit()
                }.font(MosFont.of(14, .medium))
                GeometryReader { geo in
                    Capsule().fill(MosColor.tile)
                    Capsule().fill(MosColor.teal).frame(width: max(8, geo.size.width * CGFloat(row.count) / CGFloat(max(1, row.total))))
                }.frame(height: 8)
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
        }.frame(minHeight: 66).contentShape(Rectangle())
    }
}

/// Line over the ski days of a season. A tap picks a day.
struct TrendChart: View {
    struct Point: Identifiable { let id: Date; let value: Double }
    let points: [Point]
    let value: TrendValue
    @Binding var pick: Date?
    private let plot: CGFloat = 160
    private let axis: CGFloat = 38

    var body: some View {
        let range = value.scale(points.map(\.value)), span = range.upperBound - range.lowerBound
        GeometryReader { geo in
            let room = geo.size.width - axis
            let step = max(52, room / CGFloat(max(1, points.count)))
            let y = { (v: Double) -> CGFloat in 8 + plot * CGFloat(1 - min(1, max(0, (v - range.lowerBound) / span))) }
            ZStack(alignment: .topLeading) {
                ForEach(0...4, id: \.self) { i in
                    let v = range.lowerBound + span * Double(i) / 4
                    Text(span >= 10 ? Show.int(v) : String(format: "%.1f", v)).font(MosFont.of(11)).monospacedDigit().foregroundStyle(MosColor.secondary)
                        .frame(width: axis - 8, alignment: .trailing).offset(y: y(v) - 7)
                    Rectangle().fill(MosColor.line).frame(width: room, height: 1).offset(x: axis, y: y(v))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    drawing(step: step, width: max(room, step * CGFloat(points.count)), y: y)
                }
                .defaultScrollAnchor(.trailing)
                .scrollDisabled(step * CGFloat(points.count) <= room + 1)
                .frame(width: room).offset(x: axis)
            }
        }.frame(height: plot + 52)
    }

    private func drawing(step: CGFloat, width: CGFloat, y: @escaping (Double) -> CGFloat) -> some View {
        let places = points.indices.map { CGPoint(x: step * (CGFloat($0) + 0.5), y: y(points[$0].value)) }
        return ZStack(alignment: .topLeading) {
            if let first = places.first, let last = places.last, places.count > 1 {
                Path { p in
                    p.addLines(places)
                    p.addLine(to: CGPoint(x: last.x, y: 8 + plot))
                    p.addLine(to: CGPoint(x: first.x, y: 8 + plot))
                    p.closeSubpath()
                }.fill(LinearGradient(colors: [MosColor.glacier.opacity(0.45), MosColor.glacier.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                Path { $0.addLines(places) }.stroke(MosColor.glacier, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            ForEach(points.indices, id: \.self) { i in
                let on = points[i].id == pick
                Circle().fill(on ? MosColor.teal : MosColor.navy).frame(width: on ? 13 : 8, height: on ? 13 : 8).position(places[i])
                Text(Show.shortDay(points[i].id)).font(MosFont.of(10, on ? .semibold : .regular)).foregroundStyle(on ? MosColor.text : MosColor.secondary)
                    .fixedSize().position(x: places[i].x, y: 8 + plot + 24)
            }
        }
        .frame(width: width, height: plot + 52, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { point in
            guard !points.isEmpty else { return }
            withAnimation(.spring(duration: 0.25)) { pick = points[min(points.count - 1, max(0, Int(point.x / step)))].id }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value.title) over \(points.count) days")
        .accessibilityValue(points.first { $0.id == pick }.map { "\(Show.shortDay($0.id)), \(value.text($0.value))" } ?? "No day selected")
        .accessibilityAdjustableAction { direction in
            let now = points.firstIndex { $0.id == pick } ?? -1
            let next = now + (direction == .increment ? 1 : -1)
            if points.indices.contains(next) { pick = points[next].id }
        }
    }
}

/// Daily average of one value over a season.
struct TrendView: View {
    let year: Int
    @State var value: TrendValue
    let runs: [Run]
    @State private var days: [TrendDay]?
    @State private var pick: Date?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Menu {
                    Picker("Value", selection: $value) { ForEach(TrendValue.all, id: \.self) { Text($0.title).tag($0) } }
                } label: {
                    HStack {
                        Text(value.title).font(MosFont.of(14, .medium))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
                    }.padding(.horizontal, 21).frame(minHeight: 58).background(MosColor.card, in: Capsule())
                }
                if let days { content(days) } else { ProgressView().padding(40) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle(SeasonIndex.name(year))
        .task {
            let all = await TrendDay.load(runs.filter { SeasonIndex.year(of: $0.start) == year })
            if !Task.isCancelled { days = all }
        }
    }

    @ViewBuilder private func content(_ days: [TrendDay]) -> some View {
        let points = days.compactMap { day in value.mean(day.rows).map { TrendChart.Point(id: day.id, value: $0) } }
        let chosen = points.first { $0.id == pick } ?? points.last
        VStack(alignment: .leading, spacing: 16) {
            Text("Your \(value.title) over time").font(MosFont.of(17, .medium))
            if points.isEmpty {
                Text("No ski day of this season has a reliable value. That needs both boot sensors without a data gap.")
                    .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            } else {
                TrendChart(points: points, value: value, pick: Binding(get: { chosen?.id }, set: { pick = $0 }))
                Text("Average of all reliable turns of a day\(points.count < days.count ? ". \(days.count - points.count) days have no value" : "").")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
        if let chosen {
            NavigationLink(value: Route.day(chosen.id)) {
                HStack {
                    Text(Show.day(chosen.id)).font(MosFont.of(14, .medium))
                    Spacer()
                    Text(value.text(chosen.value)).font(MosFont.of(15, .medium)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }.padding(.horizontal, 22).frame(minHeight: 64).contentShape(Rectangle()).instrumentCard()
            }.accessibilityHint("Opens the day")
        }
        VStack(alignment: .leading, spacing: 11) {
            Caps("Definition", size: 12, color: MosColor.text)
            Text(value.definition).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
    }
}

/// Everything about one season on one page.
struct RecapView: View {
    let year: Int
    let runs: [Run]
    @State private var loaded: Loaded?
    private struct Loaded { var entries: [SeasonIndex.Entry]; var days: [TrendDay]; var highlights: [Highlight]; var types: TurnTypes; var peak: Double }

    private var season: [Run] { runs.filter { SeasonIndex.year(of: $0.start) == year } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let loaded {
                    totals(loaded)
                    HighlightCard(title: "Season highlights", items: loaded.highlights)
                    score(loaded.days)
                    TurnTypesCard(types: loaded.types, period: .season(year))
                    styles(loaded.entries)
                    SnowBestCard(runs: season)
                } else { ProgressView().padding(40) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle("Season recap")
        .task {
            let season = season, counted = season.counted
            let entries = await SeasonIndex.load(season.reversed())
            let days = await TrendDay.load(season)
            await Peak.prepare(counted)
            if Task.isCancelled { return }
            let turns = counted.reduce(0) { $0 + $1.turnCount }
            loaded = Loaded(entries: entries, days: days, highlights: Highlight.season(season, entries),
                            types: TurnTypes(days.flatMap(\.rows), total: turns), peak: Peak.highest(counted)?.metres ?? 0)
        }
    }

    private func totals(_ loaded: Loaded) -> some View {
        let counted = season.counted
        let days = Set(counted.map { Calendar.current.startOfDay(for: $0.start) }).count
        let best = loaded.entries.bestLikeNewest(\.segment)?.segment
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ScoreTile(score: best?.iq, label: "Segment")
                VStack(alignment: .leading, spacing: 5) {
                    Caps(SeasonIndex.name(year), size: 14, color: .white)
                    Caps(best.map { "Season best, " + $0.discipline.rawValue } ?? "Season best", size: 10, color: .white)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                link("Turns made", .turns, counted)
                StatLink(title: "Days skied", value: days > 0 ? String(days) : "--", route: .season(year, .runs), strong: true)
                link("Vertical", .vertical, counted)
                link("Total skied", .distance, counted)
                link("Segments", .segments, nil, Double(loaded.entries.count))
                link("Skiing time", .skiing, counted)
                link("Recording time", .recording, counted)
                link("Top speed", .speed, counted)
                link("Highest point", .altitude, nil, loaded.peak)
            }
        }
        .padding(20).background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
    }

    private func link(_ title: String, _ value: SeasonValue, _ counted: [Run]?, _ known: Double = 0) -> some View {
        StatLink(title: title, value: value.text(counted.map { value.total($0) } ?? known), route: .season(year, value), strong: true)
    }

    @ViewBuilder private func score(_ days: [TrendDay]) -> some View {
        let value = TrendValue.figure(.iq)
        let points = days.compactMap { day in value.mean(day.rows).map { TrendChart.Point(id: day.id, value: $0) } }
        VStack(alignment: .leading, spacing: 16) {
            NavigationLink(value: Route.trend(year, value)) {
                HStack {
                    Text("Your \(ScoreName.title) over time").font(MosFont.of(17, .medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityHint("Opens the course of every value")
            if points.isEmpty {
                Text("No ski day of this season has a reliable score.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            } else { RecapChart(points: points, value: value) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
    }

    @ViewBuilder private func styles(_ entries: [SeasonIndex.Entry]) -> some View {
        let best = Discipline.allCases.compactMap { d in entries.comparable(\.segment).filter { $0.segment.discipline == d }.max { $0.segment.iq < $1.segment.iq } }
        if !best.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Caps("Best segment per style", size: 12, color: MosColor.text).padding(.bottom, 8)
                ForEach(best.indices, id: \.self) { i in
                    NavigationLink(value: best[i].route) {
                        HStack(spacing: 12) {
                            DisciplineIcon(discipline: best[i].segment.discipline)
                            Text(best[i].segment.discipline.rawValue).font(MosFont.of(14))
                            Spacer()
                            Text(Show.shortDay(best[i].day)).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                            ScoreText(score: best[i].segment.iq, size: 17, label: "Segment")
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.accessibilityElement(children: .combine).accessibilityHint("Opens the segment")
                }
            }.padding(22).instrumentCard()
        }
    }
}

/// The score line of the recap. A picked day can be opened below it.
private struct RecapChart: View {
    let points: [TrendChart.Point]
    let value: TrendValue
    @State private var pick: Date?
    var body: some View {
        TrendChart(points: points, value: value, pick: $pick)
        if let point = points.first(where: { $0.id == pick }) {
            NavigationLink(value: Route.day(point.id)) {
                HStack {
                    Text(Show.day(point.id)).font(MosFont.of(14, .medium))
                    Spacer()
                    Text(value.text(point.value)).font(MosFont.of(15, .medium)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }.padding(.horizontal, 18).frame(minHeight: 50).background(MosColor.tile, in: Capsule()).contentShape(Capsule())
            }.accessibilityHint("Opens the day")
        } else {
            Text("Tap a day to see its value.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity)
        }
    }
}
