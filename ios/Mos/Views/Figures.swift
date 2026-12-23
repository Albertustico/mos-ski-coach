import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Values per turn that are not one of the coaching metrics.
enum TurnFigure: Hashable {
    case iq, pillar(Int), peakG, pitch, surface, lean

    var title: String {
        switch self {
        case .iq: return ScoreName.title
        case .pillar(let i): return Metric.pillars[i]
        case .peakG: return "Peak G"
        case .pitch: return "Pitch"
        case .surface: return "Snow surface"
        case .lean: return "Lean (estimate)"
        }
    }
    var definition: String {
        switch self {
        case .iq: return "Score of each turn from balance, edging, rotary and rhythm, 0 to 160. An estimate from boot motion."
        case .pillar(let i): return "How well \(Metric.pillars[i].lowercased()) scored in each turn, 0 to 100. The parts are " + Metric.groups[i].map(\.label).joined(separator: ", ") + "."
        case .peakG: return "Highest acceleration at the boots during the turn, 1 g is standing still. Not a pressure reading."
        case .pitch: return "Estimated steepness of the slope during the turn."
        case .surface: return "Snow type estimated from vibration. The bar shows how sure the estimate is."
        case .lean: return "Lean of your body, estimated from speed and turning. Measured with the iPhone in your pocket, not an edge angle."
        }
    }
    var missing: String {
        switch self {
        case .iq, .pillar: return "No turn of this run could be scored. That needs both boot sensors without a data gap."
        case .peakG: return "No turn has reliable acceleration data."
        case .pitch: return "The pitch could not be estimated. That needs boot sensors and a known descent."
        case .surface: return "No snow type could be told apart in these turns."
        case .lean: return "The lean is unknown because the speed was not measured."
        }
    }
    func reading(_ m: TurnMetrics) -> Double? {
        let value: Double?
        switch self {
        case .iq: value = m.reliable == true ? m.quality.map { Double($0.iq) } : nil
        case .pillar(let i): value = m.reliable == true ? m.quality.map { [$0.balance, $0.edging, $0.rotary, $0.rhythm][i] } : nil
        case .peakG: value = m.reliable == true ? m.gPeak : nil
        case .pitch: value = m.prediction?.grade
        case .surface: value = m.prediction?.terrainLabel == nil ? nil : m.prediction?.surfaceConfidence.map(Double.init)
        case .lean: value = m.inclination
        }
        return value.flatMap { $0.isFinite ? $0 : nil }
    }
    func text(_ v: Double) -> String {
        switch self {
        case .iq, .pillar: return Show.int(v)
        case .peakG: return Show.decimal(v) + " g"
        case .pitch, .lean: return Show.int(v) + "°"
        case .surface: return Show.int(v) + " %"
        }
    }
    func series(_ rows: [TurnMetrics]) -> TurnSeries {
        var top: Double?
        switch self {
        case .iq: top = 160
        case .pillar, .surface: top = 100
        default: break
        }
        return TurnSeries(title: title, values: rows.map(reading), top: top, missing: missing) { i, v in
            self == .surface ? "\(rows[i].prediction?.terrainLabel ?? "--")" : text(v)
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

    init(title: String, values: [Double?], top: Double?, missing: String, text: @escaping (Int, Double) -> String) {
        self.title = title; self.values = values; self.top = top; self.missing = missing; self.text = text
    }
    init(_ metric: Metric, _ rows: [TurnMetrics]) {
        self.init(title: metric.label, values: rows.map { metric.reading($0).flatMap { $0.isFinite ? $0 : nil } },
                  top: metric.unit == "%" ? 100 : nil, missing: metric.missing) { _, v in metric.text(v) }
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
    let run: Run
    var segment: Int?
    let figure: TurnFigure
    @State var pick: Int? = nil

    var body: some View {
        let a = RunAnalysis.of(run)
        let part = a.turns(segment)
        let values = part.compactMap(figure.reading)
        ScrollView {
            VStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(figure.title).font(MosFont.of(17, .medium))
                    HStack {
                        if figure == .surface {
                            Stat(title: "Most common", value: a.terrain(segment)?.name ?? "--")
                            Stat(title: "Certainty", value: a.terrain(segment)?.confidence.map { "\($0) %" } ?? "--")
                        } else {
                            Stat(title: "Average", value: values.isEmpty ? "--" : figure.text(values.reduce(0, +) / Double(values.count)))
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
                    TurnBars(rows: a.rows, scored: a.technique ? a.range(segment) : nil, series: figure == .lean ? figure.series(a.rows) : figure.series(a.rows).because(run), pick: $pick)
                    if !values.isEmpty { TurnPick(run: run, rows: a.rows, pick: pick) }
                }.padding(21).instrumentCard()
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .navigationTitle(segment == nil ? "Run Details" : "Segment Details").navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .onAppear { if pick == nil, UserDefaults.standard.string(forKey: "review") != nil { pick = a.range(segment).first.map { $0 + part.count / 2 } } }
        #endif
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
        .navigationTitle(segment == nil ? "Run Details" : "Segment Details").navigationBarTitleDisplayMode(.inline)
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
    var body: some View {
        NavigationLink(value: route) { Stat(title: title, value: value).frame(minHeight: 40).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityHint("Opens the chart")
    }
}

// MARK: One style

/// Scores of segments as bars. Each bar opens its segment.
struct SegmentBars: View {
    let entries: [SeasonIndex.Entry]
    var body: some View {
        let top = entries.map(\.segment.iq).max()
        HStack(alignment: .bottom, spacing: entries.count > 8 ? 4 : 12) {
            ForEach(entries.indices, id: \.self) { i in
                let entry = entries[i]
                NavigationLink(value: entry.route) {
                    VStack(spacing: 6) {
                        Text(String(entry.segment.iq)).font(MosFont.of(entries.count > 8 ? 9 : 14, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        RoundedRectangle(cornerRadius: 5).fill(entry.segment.iq == top ? MosColor.teal : MosColor.grey)
                            .frame(height: max(4, CGFloat(min(160, entry.segment.iq)) * 0.9))
                    }.frame(maxWidth: 46, minHeight: 44, alignment: .bottom).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(ScoreName.title) \(entry.segment.iq), \(Show.shortDay(entry.day))").accessibilityHint("Opens the segment")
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
                    HStack {
                        ScoreTile(score: entries.map(\.segment.iq).max())
                        Spacer()
                        VStack(spacing: 10) {
                            Caps("Best ever", size: 12, color: .white)
                            DisciplineChip(discipline: discipline)
                        }.padding(.trailing, 16)
                    }.padding(12).background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 37, style: .continuous))
                    if entries.isEmpty {
                        Text("No segment in this style yet. A segment needs three turns in a row with both boot sensors.")
                            .font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center).padding(28).frame(maxWidth: .infinity).instrumentCard()
                    } else {
                        VStack(alignment: .leading, spacing: 17) {
                            Caps("Last \(min(20, entries.count)) segments", size: 12, color: MosColor.text)
                            SegmentBars(entries: Array(entries.prefix(20).reversed()))
                        }.padding(22).instrumentCard()
                        ForEach(entries.indices, id: \.self) { i in row(entries[i]) }
                    }
                } else { ProgressView().padding(40) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .navigationTitle(discipline.rawValue).navigationBarTitleDisplayMode(.inline)
        .task(id: runs.count) {
            let all = await SeasonIndex.load(runs.reversed())
            if !Task.isCancelled { entries = all.filter { $0.segment.discipline == discipline } }
        }
    }

    private func row(_ entry: SeasonIndex.Entry) -> some View {
        NavigationLink(value: entry.route) {
            HStack(spacing: 16) {
                ScoreText(score: entry.segment.iq, size: 19)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Run \(entry.number)").font(MosFont.of(15, .medium))
                    Text("\(Show.shortDay(entry.day)) · \(Show.turnText(entry.segment.turnRange.count))").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
            }.padding(.horizontal, 22).frame(minHeight: 68).background(MosColor.card, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
}
