import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Values per turn that are not one of the coaching metrics.
enum TurnFigure: Hashable {
    case iq, pillar(Int), skill(SkiSkill), tempo, release, peakG, pitch, surface, lean, smoothness

    var title: String {
        switch self {
        case .iq: return ScoreName.title
        case .pillar(let i): return Metric.pillars[i]
        case .skill(let s): return s.rawValue
        case .tempo: return "Tempo"
        case .release: return "Weight release (estimate)"
        case .peakG: return "Peak G"
        case .pitch: return "Pitch"
        case .surface: return "Snow surface"
        case .lean: return "Lean (estimate)"
        case .smoothness: return "Edging smoothness (estimate)"
        }
    }
    var definition: String {
        switch self {
        case .iq: return "Score of each turn from balance, edging, rotary and rhythm, 0 to 160. An estimate from boot motion."
        case .pillar(let i): return "How well \(Metric.pillars[i].lowercased()) scored in each turn, 0 to 100. The parts are " + Metric.groups[i].map(\.label).joined(separator: ", ") + "."
        case .skill(let s): return "The value of each turn that the level of this skill comes from. " + s.source
        case .tempo: return "Turns per minute at the pace of each turn. 30 tpm is one turn every two seconds."
        case .release: return "How much the boot acceleration drops before the next turn. An estimate from motion, not a pressure reading."
        case .peakG: return "Highest acceleration at the boots during the turn, 1 g is standing still. Not a pressure reading."
        case .pitch: return "Estimated steepness of the slope during the turn."
        case .surface: return "Snow type estimated from vibration. The bar is the value of the model from 0 to 100. It is not the chance of being right."
        case .lean: return "Lean of your body, estimated from speed and turning. Measured with the iPhone in your pocket, not an edge angle."
        case .smoothness: return "How evenly your outside boot tilts in and out during the turn. Extra corrections lower it. An estimate of Alto that has no part in any score. A high value does not prove that there were no corrections."
        }
    }
    var missing: String {
        switch self {
        case .iq, .pillar: return "No turn of this run could be scored. That needs both boot sensors without a data gap."
        case .skill, .tempo: return "No turn has a reliable value. That needs both boot sensors without a data gap."
        case .release: return "Not measured. This needs reliable turns and enough acceleration samples between them."
        case .peakG: return "No turn has reliable acceleration data."
        case .pitch: return "The pitch could not be estimated. That needs boot sensors and a known descent."
        case .surface: return "No snow type could be told apart in these turns."
        case .lean: return "The lean is unknown because the speed was not measured."
        case .smoothness: return "Not measured. It needs turns with enough edge angle and is missing in runs recorded before Alto stored it."
        }
    }
    /// The track is only needed for the weight release.
    func reading(_ m: TurnMetrics, _ track: [TrackPoint] = []) -> Double? {
        let value: Double?
        switch self {
        case .iq: value = m.reliable == true ? m.quality.map { Double($0.iq) } : nil
        case .pillar(let i): value = m.reliable == true ? m.quality.map { [$0.balance, $0.edging, $0.rotary, $0.rhythm][i] } : nil
        case .skill(let s): value = s.measurement(m)
        case .tempo: value = m.reliable == true && m.duration > 0 ? 60 / m.duration : nil
        case .release: value = releaseEstimate(turns: [m], samples: track)
        case .peakG: value = m.reliable == true ? m.gPeak : nil
        case .pitch: value = m.reliable == true ? m.prediction?.grade : nil
        case .surface: value = m.reliable != true || m.prediction?.terrainLabel == nil ? nil : m.prediction?.surfaceConfidence.map(Double.init)
        case .lean: value = m.inclination
        case .smoothness: value = m.reliable == true ? m.edgingSmoothness?.value : nil
        }
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
    func text(_ v: Double) -> String {
        switch self {
        case .iq, .pillar: return Show.int(v)
        case .skill(let s): return s.text(v)
        case .tempo: return Show.int(v) + " tpm"
        case .peakG: return Show.decimal(v) + " g"
        case .pitch, .lean: return Show.int(v) + "°"
        case .surface: return Show.int(v)
        case .release, .smoothness: return Show.int(v) + " %"
        }
    }
    func series(_ rows: [TurnMetrics], _ track: [TrackPoint]) -> TurnSeries {
        var top: Double?
        switch self {
        case .iq: top = 160
        case .pillar, .surface, .release, .smoothness: top = 100
        case .skill(let s): top = s.unit == "%" ? 100 : nil
        default: break
        }
        return TurnSeries(title: title, values: rows.map { reading($0, track) }, top: top, missing: missing) { i, v in
            self == .surface ? "\(rows[i].prediction?.terrainLabel ?? "--")" : text(v)
        }
    }
}

extension SkiSkill {
    /// Same source as `measurement`.
    var source: String {
        switch self {
        case .parallel: return Metric.parallel.definition
        case .balance: return "It is the balance part of the score."
        case .absorption: return "It falls the more the forward and backward lean of your boots varies. A stand-in, because the bend of your knees is not measured."
        case .control: return "It is the rotary part of the score. Skidding itself is not measured."
        case .grip: return Metric.early.definition
        case .dynamic: return "It is the edging part of the score."
        case .linking: return "It is the rhythm part of the score."
        case .angle: return Metric.angle.definition
        case .force: return "It is the highest acceleration at the boots. Not a pressure reading."
        }
    }
}

/// What a bar chart over all turns shows.
struct TurnSeries {
    var title: String
    var values: [Double?]
    /// Fixed end of the scale, nil for the next round number.
    var top: Double?
    var missing: String
    var text: (Int, Double) -> String
    var goal: SkillGoal?

    init(title: String, values: [Double?], top: Double?, missing: String, text: @escaping (Int, Double) -> String) {
        self.title = title; self.values = values; self.top = top; self.missing = missing; self.text = text
    }
    init(_ metric: Metric, _ rows: [TurnMetrics]) {
        self.init(title: metric.label, values: rows.map { metric.reading($0).flatMap { $0.isFinite ? $0 : nil } },
                  top: metric.unit == "%" ? 100 : nil, missing: metric.missing) { _, v in metric.text(v) }
    }
    func aiming(at goal: SkillGoal?) -> Self {
        var copy = self
        copy.goal = goal
        return copy
    }
    /// If the whole run has no technique, that is the reason to show.
    func because(_ run: Run) -> Self {
        guard let reason = run.summary.unratedReason else { return self }
        var copy = self
        copy.missing = reason
        return copy
    }
}

extension Metric {
    /// Why a value can be missing.
    var missing: String {
        switch self {
        case .separation: return "Not measured. This needs the iPhone fixed to your chest."
        case .rhythm: return "Not measured. This needs several turns in a row without a stop."
        default: return "No turn has a reliable value for this metric. That needs both boot sensors without a data gap."
        }
    }
}

/// Opens the details of the turn chosen in a chart.
struct TurnPick: View {
    let run: Run
    let rows: [TurnMetrics]
    let pick: Int?
    var hint = "Tap a bar to choose a turn."
    @State private var open = false
    var body: some View {
        if let pick, rows.indices.contains(pick) {
            let m = rows[pick]
            Button { open = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: m.isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
                    Text("\(m.isRight ? "Right" : "Left") turn \(pick + 1)").font(MosFont.of(14, .medium))
                    Spacer()
                    Text(run.summary.phone != nil ? "iPhone only" : "All values").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }.padding(.horizontal, 18).frame(minHeight: 50).background(MosColor.tile, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $open) {
                IQDetail(title: "Turn \(pick + 1)", quality: m.reliable == true ? m.quality : nil, rows: [m], single: true, run: run, turn: pick,
                         reason: run.summary.unratedReason)
            }
        } else {
            Text(hint).font(MosFont.of(12)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity)
        }
    }
}

/// One value over all turns of a run, with its meaning and the turn behind each bar.
struct FigureView: View {
    @Environment(AppModel.self) private var model
    let run: Run
    var segment: Int?
    let figure: TurnFigure
    @State var pick: Int? = nil

    private func series(_ a: RunAnalysis, _ track: [TrackPoint], _ values: [Double]) -> TurnSeries {
        let all = figure.series(a.rows, track)
        // the lean is measured with the iPhone alone, so a run without technique still has it
        if figure == .lean { return all }
        guard case .skill(let skill) = figure else { return all.because(run) }
        return all.because(run).aiming(at: model.goal(skill, average: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)))
    }

    var body: some View {
        let a = RunAnalysis.of(run)
        let part = a.turns(segment)
        let track = figure == .release ? a.track : []
        let values = part.compactMap { figure.reading($0, track) }
        ScrollView {
            VStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(figure.title).font(MosFont.of(17, .medium))
                    HStack {
                        if figure == .surface {
                            Stat(title: "Most common", value: a.terrain(segment)?.name ?? "--")
                            Stat(title: "Model value", value: a.terrain(segment)?.confidence.map { "\($0)" } ?? "--")
                        } else if figure == .smoothness {
                            // the same median as in the list, only known from six turns on
                            let all = EdgingSmoothness.of(part)
                            Stat(title: "Median", value: all.map { figure.text($0.value) } ?? "--")
                            Stat(title: "Certainty", value: all?.confidence.rawValue.capitalized ?? "--")
                        } else {
                            // first the number and name of the tile that leads here, then the average
                            let average = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
                            if figure == .tempo {
                                Stat(title: "Tempo", value: RunAnalysis.tempo(part).map(figure.text) ?? "--")
                            } else if figure == .peakG {
                                Stat(title: "G median", value: values.isEmpty ? "--" : figure.text(median(values)))
                                Stat(title: "Average", value: average.map(figure.text) ?? "--")
                            } else if figure == .iq, let segment, a.segments.indices.contains(segment) {
                                Stat(title: "Segment score", value: String(a.segments[segment].iq))
                                Stat(title: "Average", value: average.map(figure.text) ?? "--")
                            } else {
                                Stat(title: "Average", value: average.map(figure.text) ?? "--")
                            }
                            Stat(title: "Highest", value: values.max().map(figure.text) ?? "--")
                        }
                        Stat(title: "Turns with a value", value: "\(values.count) of \(part.count)")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 11) {
                    Caps("Definition", color: MosColor.text)
                    Text(figure.definition).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Turn-by-turn analysis", color: MosColor.text)
                    TurnBars(rows: a.rows, scored: a.technique ? a.range(segment) : nil, series: series(a, track, values), run: run, pick: $pick)
                    if !values.isEmpty { TurnPick(run: run, rows: a.rows, pick: pick) }
                }.padding(21).instrumentCard()
                if TrendValue.all.contains(.figure(figure)) { TrendLink(date: run.start, value: .figure(figure)) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .pageTitle(segment == nil ? "Run Details" : "Segment Details", line: true, color: MosColor.tile)
        #if DEBUG
        .onAppear { if pick == nil, UserDefaults.standard.string(forKey: "review") != nil { pick = a.range(segment).first.map { $0 + part.count / 2 } } }
        #endif
    }
}

/// Leads from a value of one run to its course over the season.
struct TrendLink: View {
    let date: Date
    let value: TrendValue
    var body: some View {
        NavigationLink(value: Route.trend(SeasonIndex.year(of: date), value)) {
            RowLabel(title: "Over the season", symbol: "chart.xyaxis.line").instrumentCard()
        }
    }
}

// MARK: Along the track

enum TraceKind: String, CaseIterable, Hashable {
    case altitude = "Altitude", speed = "Speed", force = "G-force"

    func reading(_ p: TrackPoint) -> Double? {
        switch self {
        case .altitude: return p.shownAltitude
        case .speed: return p.shownSpeed.map { $0 * 3.6 }
        case .force: return p.knownG
        }
    }
    func text(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "--" }
        switch self {
        case .altitude: return Show.grouped(v) + " m"
        case .speed: return Show.int(v) + " km/h"
        case .force: return Show.decimal(v) + " g"
        }
    }
    var definition: String {
        switch self {
        case .altitude: return "Height from the barometer of the iPhone, set to sea level with GPS."
        case .speed: return "Speed from GPS. Where the signal was missing the line has a gap."
        case .force: return "Acceleration at the boots, or in your pocket with the iPhone alone. 1 g is standing still."
        }
    }
    var missing: String {
        switch self {
        case .altitude: return "No altitude was recorded for this part."
        case .speed: return "No speed is known here, because there was no usable GPS signal."
        case .force: return "No acceleration was recorded for this part."
        }
    }
}

/// Altitude, speed or acceleration over the run or one segment. Tap or drag to read a moment and open its turn.
struct TraceView: View {
    let run: Run
    var segment: Int?
    @State var kind: TraceKind
    @State private var cursor: Int?

    var body: some View {
        let a = RunAnalysis.of(run)
        let track = a.track(segment)
        let values = track.compactMap(kind.reading)
        let at = cursor.flatMap { track.indices.contains($0) ? $0 : nil }
        let time = at.map { track[$0].t }
        ScrollView {
            VStack(spacing: 13) {
                Picker("Value", selection: $kind) { ForEach(TraceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Stat(title: "Lowest", value: kind.text(values.min()))
                        Stat(title: "Highest", value: kind.text(values.max()))
                        Stat(title: time.map { "At " + Show.time($0 - (track.first?.t ?? $0)) } ?? "Selected", value: at.map { kind.text(kind.reading(track[$0])) } ?? "--")
                    }
                    if values.count > 1 {
                        TraceChart(title: kind.rawValue, points: TracePoint.make(track, kind.reading), cursor: at).frame(height: 190)
                            .scrub { cursor = Int(($0 * Double(track.count - 1)).rounded()) }
                            .sensoryFeedback(.selection, trigger: cursor)
                            .accessibilityElement().accessibilityLabel(kind.rawValue)
                            .accessibilityValue(at.map { kind.text(kind.reading(track[$0])) } ?? "Nothing selected")
                            .accessibilityAdjustableAction { direction in
                                let step = max(1, track.count / 40)
                                cursor = min(track.count - 1, max(0, (at ?? 0) + (direction == .increment ? step : -step)))
                            }
                    } else {
                        Text(track.isEmpty ? "This run has no recorded track, because there was no GPS signal." : kind.missing)
                            .font(MosFont.of(14)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity, minHeight: 120)
                    }
                    if values.count > 1, !a.rows.isEmpty {
                        TurnPick(run: run, rows: a.rows, pick: time.flatMap { t in a.rows.firstIndex { $0.start <= t && t < $0.end } },
                                 hint: time == nil ? "Tap or drag on the line." : "No turn at this moment.")
                    }
                }.padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 11) {
                    Caps("Definition", color: MosColor.text)
                    Text(kind.definition).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .pageTitle(segment == nil ? "Run Details" : "Segment Details", line: true, color: MosColor.tile)
        #if DEBUG
        .onAppear { if UserDefaults.standard.string(forKey: "review") != nil { cursor = track.count / 2 } }
        #endif
    }
}

extension TracePoint {
    /// At most about 500 points. A missing value ends the line, so a gap is never drawn over.
    static func make(_ track: [TrackPoint], _ reading: (TrackPoint) -> Double?) -> [TracePoint] {
        let step = max(1, (track.count + 499) / 500)
        var part = 0, open = false, out = [TracePoint]()
        for i in track.indices {
            guard let v = reading(track[i]), v.isFinite else {
                if open { part += 1; open = false }
                continue
            }
            if !open || i % step == 0 || i == track.count - 1 { out.append(TracePoint(id: i, value: v, part: part)) }
            open = true
        }
        return out
    }
}

extension View {
    /// Tap or horizontal drag, given as a share of the width from 0 to 1. Vertical drags still scroll the page.
    func scrub(_ action: @escaping (Double) -> Void) -> some View {
        overlay {
            GeometryReader { geo in
                let send = { (x: CGFloat) in action(min(1, max(0, Double(x / max(1, geo.size.width))))) }
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { point in send(point.x) }
                    .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { drag in
                        if abs(drag.translation.width) > abs(drag.translation.height) { send(drag.location.x) }
                    })
            }
        }
    }
}

/// Statistic that opens the chart behind it.
struct StatLink: View {
    var title: String
    var value: String
    var route: Route
    var strong = false
    var body: some View {
        NavigationLink(value: route) { Stat(title: title, value: value, strong: strong).frame(minHeight: 40).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityHint("Opens the chart")
    }
}

// MARK: One season

enum SeasonValue: String, CaseIterable, Hashable {
    case runs = "Runs", turns = "Turns", vertical = "Vertical", distance = "Distance", speed = "Top speed", segments = "Segments"
    case skiing = "Skiing time", recording = "Recording time", altitude = "Highest point"

    @MainActor func total(_ runs: [Run]) -> Double {
        switch self {
        case .runs: return Double(runs.count)
        case .turns: return Double(runs.reduce(0) { $0 + $1.turnCount })
        case .vertical: return runs.reduce(0) { $0 + $1.descent }
        case .distance: return runs.reduce(0) { $0 + $1.distance }
        case .speed: return runs.map(\.topSpeed).max() ?? 0
        case .segments: return Double(runs.reduce(0) { $0 + RunAnalysis.of($1).segments.count })
        case .skiing: return SkiTime.skiing(runs)
        case .recording: return SkiTime.recording(runs)
        case .altitude: return Peak.highest(runs)?.metres ?? 0
        }
    }
    func text(_ v: Double) -> String {
        switch self {
        case .runs, .segments: return Show.int(v)
        case .turns: return Show.turns(Int(v))
        case .vertical: return Show.height(v)
        case .distance: return Show.distance(v)
        case .speed: return Show.topSpeed(v)
        case .skiing, .recording: return Show.hours(v)
        case .altitude: return Show.height(v)
        }
    }
}

/// One total of the season, split into its ski days. Each bar opens its day.
struct SeasonView: View {
    let year: Int
    @State var value: SeasonValue
    let runs: [Run]
    private struct Day: Identifiable { let id: Date; let value: Double }

    var body: some View {
        let season = runs.filter { SeasonIndex.year(of: $0.start) == year }
        let counted = season.counted
        let days = Dictionary(grouping: counted) { Calendar.current.startOfDay(for: $0.start) }
            .map { Day(id: $0.key, value: value.total($0.value)) }.sorted { $0.id > $1.id }
        let top = days.map(\.value).max() ?? 0
        let open = season.filter { $0.summary.needsConfirmation }
        ScrollView {
            VStack(spacing: 14) {
                Menu {
                    Picker("Value", selection: $value) { ForEach(SeasonValue.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: {
                    HStack {
                        Text("\(value.rawValue) (\(counted.isEmpty ? "--" : value.text(value.total(counted))))").font(MosFont.of(14, .medium))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
                    }.padding(.horizontal, 21).frame(minHeight: 58).background(MosColor.card, in: Capsule())
                }
                if days.isEmpty {
                    VStack(spacing: 18) {
                        Text("No runs in this season.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                        OpenSkiButton()
                    }.padding(24).frame(maxWidth: .infinity).instrumentCard()
                } else {
                    VStack(spacing: 0) {
                        ForEach(days) { day in
                            if day.id != days.first?.id { Rectangle().fill(MosColor.line).frame(height: 1) }
                            NavigationLink(value: Route.day(day.id)) { row(day, top) }.accessibilityHint("Opens the day")
                        }
                    }.padding(.horizontal, 22).padding(.vertical, 6).instrumentCard()
                }
                ForEach(open) { run in
                    NavigationLink(value: Route.run(run.persistentModelID)) {
                        RowLabel(title: "Not counted yet: run \(run.number), \(Show.shortDay(run.start))", symbol: "questionmark.circle").instrumentCard()
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle(SeasonIndex.name(year))
    }

    private func row(_ day: Day, _ top: Double) -> some View {
        HStack(spacing: 15) {
            VStack(spacing: 10) {
                HStack {
                    Text(Show.shortDay(day.id))
                    Spacer()
                    Text(value.text(day.value)).monospacedDigit()
                }.font(MosFont.of(14, .medium))
                // no bar for an unknown value, an empty one looks like 0
                if day.value > 0 && top > 0 {
                    GeometryReader { geo in
                        Capsule().fill(MosColor.tile)
                        Capsule().fill(MosColor.teal).frame(width: max(8, geo.size.width * CGFloat(day.value / top)))
                    }.frame(height: 8)
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
        }.frame(minHeight: 66).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct OpenSkiKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    /// Set by RootView. Leads from any screen to the ski screen.
    var openSki: () -> Void {
        get { self[OpenSkiKey.self] }
        set { self[OpenSkiKey.self] = newValue }
    }
}

/// Next step on an empty screen.
struct OpenSkiButton: View {
    @Environment(\.openSki) private var openSki
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Button("OPEN SKI") { dismiss(); openSki() }.buttonStyle(MainPillStyle(outlined: true))
    }
}

/// A route on top of a screen that has no navigation of its own.
struct RouteSheet: Identifiable {
    let route: Route
    var id: Route { route }
}
struct RouteSheetView: View {
    @Environment(\.dismiss) private var dismiss
    let route: Route
    var body: some View {
        NavigationStack {
            RouteScreen(route: route).environment(\.pageRoot, true)
                .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }.foregroundStyle(MosColor.text).buttonStyle(.plain).presentationDragIndicator(.visible)
    }
}

// MARK: One style

/// Scores of segments as bars above an axis that starts at 0. Each bar opens its segment.
struct SegmentBars: View {
    let entries: [SeasonIndex.Entry]
    private static let unit: CGFloat = 0.9
    var body: some View {
        if !entries.isEmpty {
            bars.padding(.leading, 30).background(alignment: .bottom) { axis }
        }
    }

    private var axis: some View {
        ZStack(alignment: .bottom) {
            ForEach([0, 40, 80, 120, 160], id: \.self) { v in
                HStack(spacing: 6) {
                    Text(String(v)).font(MosFont.of(10)).monospacedDigit().foregroundStyle(MosColor.secondary).frame(width: 24, alignment: .trailing)
                    Rectangle().fill(MosColor.line).frame(height: 1)
                }
                .frame(height: 12).offset(y: 6 - CGFloat(v) * Self.unit)
            }
        }.accessibilityHidden(true)
    }

    private var bars: some View {
        let top = entries.map(\.segment.iq).max()
        return HStack(alignment: .bottom, spacing: entries.count > 8 ? 4 : 12) {
            ForEach(entries.indices, id: \.self) { i in
                let entry = entries[i]
                NavigationLink(value: entry.route) {
                    VStack(spacing: 6) {
                        Text(String(entry.segment.iq)).font(MosFont.of(entries.count > 8 ? 9 : 14, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        RoundedRectangle(cornerRadius: 5).fill(entry.segment.iq == top ? MosColor.teal : MosColor.grey)
                            .frame(height: max(4, CGFloat(min(160, entry.segment.iq)) * Self.unit))
                    }.frame(maxWidth: 46, minHeight: 44, alignment: .bottom).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Segment score \(entry.segment.iq), \(Show.shortDay(entry.day))").accessibilityHint("Opens the segment")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// All segments of one style, newest first.
struct StyleView: View {
    let discipline: Discipline
    /// Oldest first.
    let runs: [Run]
    @State private var entries: [SeasonIndex.Entry]?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if let entries {
                    let rated = entries.comparable(\.segment)
                    HStack {
                        ScoreTile(score: rated.map(\.segment.iq).max(), label: "Segment")
                        Spacer()
                        VStack(spacing: 10) {
                            Caps("Best ever", size: 12, color: .white)
                            DisciplineChip(discipline: discipline)
                        }.padding(.trailing, 16)
                    }.padding(12).background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 37, style: .continuous))
                    if entries.isEmpty {
                        VStack(spacing: 18) {
                            Text("No segment in this style yet. A segment needs three turns in a row with both boot sensors.")
                                .font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                            OpenSkiButton()
                        }.padding(28).frame(maxWidth: .infinity).instrumentCard()
                    } else {
                        VStack(alignment: .leading, spacing: 17) {
                            Caps("Last \(min(20, rated.count)) segments", size: 12, color: MosColor.text)
                            SegmentBars(entries: Array(rated.prefix(20).reversed()))
                        }.padding(22).instrumentCard()
                        if rated.count < entries.count {
                            Text("Runs marked \"earlier scoring\" keep their values and are not compared with newer ones.")
                                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }
                        ForEach(entries.indices, id: \.self) { i in row(entries[i], earlier: entries[i].segment.scale != rated.first?.segment.scale) }
                    }
                } else { ProgressView().padding(40) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle(discipline.rawValue)
        .task(id: runs.count) {
            let all = await SeasonIndex.load(runs.reversed())
            if !Task.isCancelled { entries = all.filter { $0.segment.discipline == discipline } }
        }
    }

    private func row(_ entry: SeasonIndex.Entry, earlier: Bool) -> some View {
        NavigationLink(value: entry.route) {
            HStack(spacing: 16) {
                ScoreText(score: entry.segment.iq, size: 19, label: "Segment")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Run \(entry.number)").font(MosFont.of(15, .medium))
                    Text("\(Show.shortDay(entry.day)) · \(Show.turnText(entry.segment.turnRange.count))\(earlier ? " · earlier scoring" : "")").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
            }.padding(.horizontal, 22).frame(minHeight: 68).background(MosColor.card, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}
