import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Decoded turns, track and style segments of one run. Everything shown on the detail screens comes from here.
struct RunAnalysis {
    var rows: [TurnMetrics] = []
    var track: [TrackPoint] = []
    var segments: [SkillSegment] = []
    /// False for phone recordings and runs with a data gap. Those get no technique score.
    var technique = false

    @MainActor private static var cache: [PersistentIdentifier: RunAnalysis] = [:]
    @MainActor private static var order: [PersistentIdentifier] = []

    @MainActor static func of(_ run: Run) -> RunAnalysis {
        let id = run.persistentModelID
        if let known = cache[id] { return known }
        let summary = run.summary
        let decoder = JSONDecoder()
        var a = RunAnalysis()
        a.rows = run.turns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0.metricsData) }.sorted { $0.start < $1.start }
        a.track = run.track
        a.technique = summary.rated
        if a.technique { a.segments = SkillSegment.split(a.rows) } else {
            // a gap or a missing boot measurement makes every technique value of the run unusable, not only the turns next to it
            for i in a.rows.indices { a.rows[i].reliable = false }
        }
        cache[id] = a
        order.append(id)
        if order.count > 40 { cache[order.removeFirst()] = nil }
        return a
    }

    func turns(_ segment: Int?) -> [TurnMetrics] {
        guard let segment, segments.indices.contains(segment) else { return rows }
        return Array(rows[segments[segment].turnRange])
    }

    func track(_ segment: Int?) -> [TrackPoint] {
        let part = turns(segment)
        guard segment != nil, let a = part.first?.start, let b = part.last?.end else { return track }
        return track.filter { $0.t >= a && $0.t <= b }
    }

    func range(_ segment: Int?) -> Range<Int> {
        guard let segment, segments.indices.contains(segment) else { return rows.indices }
        return segments[segment].turnRange
    }

    /// The turn at the point of the track that was tapped.
    func turn(_ lat: Double, _ lon: Double, within metres: Double) -> Int? {
        let k = cos(lat * .pi / 180)
        var best: (t: Double, d: Double)?
        for p in track where p.lat.isFinite && p.lon.isFinite && (p.lat != 0 || p.lon != 0) {
            let d = hypot(p.lat - lat, (p.lon - lon) * k) * 111_320
            if d <= metres, d < (best?.d ?? .infinity) { best = (p.t, d) }
        }
        guard let best else { return nil }
        return rows.firstIndex { $0.start <= best.t && best.t < $0.end }
    }

    /// Most common snow type with the mean certainty of its turns.
    func terrain(_ segment: Int?) -> (name: String, confidence: Int?)? {
        let named = turns(segment).compactMap(\.prediction).filter { $0.terrainLabel != nil }
        let groups = Dictionary(grouping: named, by: { $0.terrainLabel ?? "" })
        guard let best = groups.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { return nil }
        let sure = best.value.compactMap(\.surfaceConfidence)
        return (best.key, sure.isEmpty ? nil : sure.reduce(0, +) / sure.count)
    }

    /// Turns that belong to no segment, for example because the style changed too often.
    var leftover: Int { rows.count - segments.reduce(0) { $0 + $1.turnRange.count } }

    static func drop(_ part: [TrackPoint]) -> Double? {
        let heights = part.compactMap(\.shownAltitude)
        guard heights.count > 1, let a = heights.first, let b = heights.last else { return nil }
        return max(0, a - b)
    }
    static func top(_ part: [TrackPoint]) -> Double? { part.compactMap(\.shownSpeed).max() }
    /// Turns per minute.
    static func tempo(_ part: [TurnMetrics]) -> Double? {
        let seconds = part.map(\.duration).filter { $0.isFinite && $0 > 0 }
        guard !seconds.isEmpty else { return nil }
        return 60 * Double(seconds.count) / seconds.reduce(0, +)
    }
}

extension RunSummary {
    /// Technique and score may be shown and compared: measured with both boots and without a data gap.
    var rated: Bool { measured && hasGap != true }
    /// Why there is no technique and no score. nil if there is.
    var unratedReason: String? {
        if rated { return nil }
        if phone != nil { return "Recorded with the iPhone only. Technique needs both boot sensors." }
        if turnCount == 0 { return "No turns were detected, so no technique was measured." }
        if hasGap == true { return "The sensor data has a gap, so this run gets no technique values and no score." }
        return "No reliable boot measurement. Edge angles and technique are unknown for this run."
    }
}

extension TrackPoint {
    /// 0 stands for an altitude that was not recorded.
    var shownAltitude: Double? { alt.isFinite && alt != 0 ? alt : nil }
    var shownSpeed: Double? { speed.isFinite && speed >= 0 ? speed : nil }
}

enum Route: Hashable {
    case profile
    case day(Date)
    case run(PersistentIdentifier)
    case segment(PersistentIdentifier, Int)
    case metrics(PersistentIdentifier, Int?)
    case metric(PersistentIdentifier, Int?, Metric, turn: Int? = nil)
    case figure(PersistentIdentifier, Int?, TurnFigure, turn: Int? = nil)
    case trace(PersistentIdentifier, Int?, TraceKind)
    case style(Discipline)
    case season(Int, SeasonValue)
}

/// Resolves a route to its screen and handles a run that has been deleted meanwhile.
struct RouteScreen: View {
    let route: Route
    @Query(sort: \Run.start) private var runs: [Run]
    private func run(_ id: PersistentIdentifier) -> Run? { runs.first { $0.persistentModelID == id } }

    var body: some View {
        switch route {
        case .profile: ProfileView(runs: runs)
        case .day(let date): DayView(date: date, runs: runs.filter { Calendar.current.isDate($0.start, inSameDayAs: date) })
        case .run(let id): found(id) { RunDetailView(run: $0) }
        case .segment(let id, let i): found(id) { SegmentView(run: $0, index: i) }
        case .metrics(let id, let i): found(id) { MetricsView(run: $0, segment: i) }
        case .metric(let id, let i, let m, let turn): found(id) { MetricView(run: $0, segment: i, metric: m, pick: turn) }
        case .figure(let id, let i, let f, let turn): found(id) { FigureView(run: $0, segment: i, figure: f, pick: turn) }
        case .trace(let id, let i, let kind): found(id) { TraceView(run: $0, segment: i, kind: kind) }
        case .style(let d): StyleView(discipline: d, runs: runs)
        case .season(let year, let value): SeasonView(year: year, value: value, runs: runs)
        }
    }

    @ViewBuilder private func found<Content: View>(_ id: PersistentIdentifier, @ViewBuilder _ content: (Run) -> Content) -> some View {
        if let run = run(id) { content(run) } else {
            Text("This run has been deleted.").frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.tile)
        }
    }
}

// MARK: Day

/// Map on top, below it every run of the day with its segments and the way up in between.
struct DayView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("lightMap") private var light = true
    @AppStorage("speedPath") private var speed = false
    let date: Date
    let runs: [Run]
    private struct Spot: Equatable { var run: PersistentIdentifier; var segment: Int? }
    @State private var spot: Spot?
    @State private var open: Route?

    private var current: Run? { runs.first { $0.persistentModelID == spot?.run } ?? runs.first }

    var body: some View {
        VStack(spacing: 0) {
            map.frame(height: 270)
            ScrollView {
                VStack(spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Show.day(date)).font(MosFont.of(18, .medium))
                        Spacer()
                        Text(runs.countText).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    }
                    .padding(.horizontal, 6)
                    if runs.isEmpty { Text("No runs on this day.").foregroundStyle(MosColor.secondary) }
                    ForEach(Array(runs.enumerated()), id: \.element.persistentModelID) { i, run in
                        if i > 0, let climb = climb(from: runs[i - 1], to: run) { ascent(climb) }
                        card(run)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.card)
        }
        .ignoresSafeArea(edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(MosColor.text)
        .navigationDestination(item: $open) { RouteScreen(route: $0) }
    }

    @ViewBuilder private var map: some View {
        if let run = current {
            let a = RunAnalysis.of(run)
            let id = run.persistentModelID, edge = a.technique && !speed
            MosMapView(track: a.track, fitTrack: true, styleVersion: model.maps.version)
                .dayStyle(light).colour(edge ? .edge : .speed)
                .pins(pins(a, spot?.run == id ? spot?.segment : nil))
                .onSelection { pin in open = Int(pin).map { .segment(id, $0) } }
                .onTap { lat, lon, reach in
                    guard let turn = a.turn(lat, lon, within: reach) else { return }
                    if let i = a.segments.firstIndex(where: { $0.turnRange.contains(turn) }) { spot = Spot(run: id, segment: i) }
                }
                .id(id)
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom) {
                        MapCredit()
                        Spacer(minLength: 0)
                        if a.track.count > 1 { MapLegend(speed: !edge) }
                    }
                }
                .overlay { if a.track.isEmpty { NoMapNote() } }
        } else {
            MosMapView(styleVersion: model.maps.version).dayStyle(light)
        }
    }

    private func pins(_ a: RunAnalysis, _ segment: Int?) -> [MapPin] {
        a.segments.indices.compactMap { i in
            let part = a.turns(i)
            guard !part.isEmpty, let place = part[part.count / 2].position(on: a.track) else { return nil }
            return MapPin(id: String(i), title: "Segment \(i + 1)", lat: place.0, lon: place.1, color: segment == i ? 0x3BE6CD : 0xB9CAD8, symbol: "figure.skiing.downhill")
        }
    }

    /// Height gained between two runs. The app does not know the name of the lift.
    private func climb(from a: Run, to b: Run) -> Double? {
        guard let low = RunAnalysis.of(a).track.last?.shownAltitude, let high = RunAnalysis.of(b).track.first?.shownAltitude,
              high - low >= 30 else { return nil }
        return high - low
    }

    private func ascent(_ metres: Double) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "cablecar").font(.system(size: 17))
            Caps("Way up", color: MosColor.text)
            Spacer()
            Text("\(Show.grouped(metres)) m").font(MosFont.of(14, .medium)).monospacedDigit()
        }
        .padding(.horizontal, 22).frame(minHeight: 60)
        .background(MosColor.tile, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func card(_ run: Run) -> some View {
        let a = RunAnalysis.of(run)
        let id = run.persistentModelID
        return VStack(alignment: .leading, spacing: 11) {
            NavigationLink(value: Route.run(id)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Caps(run.summary.phone?.manual == true ? "Recording (\(Show.clock(run.start)))" : "Run \(run.number) (\(Show.clock(run.start)))",
                             size: 12, color: MosColor.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    }
                    Text("\(Show.turnText(run.turnCount)) · \(Show.height(run.descent)) · \(Show.topSpeed(run.topSpeed))")
                        .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                }
                .padding(.horizontal, 8).contentShape(Rectangle())
            }
            ForEach(a.segments.indices, id: \.self) { i in pill(id, a, i) }
            if run.summary.hasQuestion { RunDecision(run: run) }
            if !a.technique {
                note(id, run.summary.phone != nil ? "Recorded with the iPhone only" : run.turnCount == 0 ? "No turns detected, technique not measured" : run.summary.hasGap == true ? "Not scored, sensor data has a gap" : "No reliable boot measurement")
            } else if a.segments.isEmpty || a.leftover > 0 {
                note(id, "3 turns in one style required")
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 18)
        .background(MosColor.tile, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private func pill(_ id: PersistentIdentifier, _ a: RunAnalysis, _ i: Int) -> some View {
        let on = spot == Spot(run: id, segment: i)
        let segment = a.segments[i]
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.3)) { spot = Spot(run: id, segment: i) }
            } label: {
                HStack {
                    if on { Capsule().fill(MosColor.teal).frame(width: 3, height: 26) }
                    ScoreText(score: segment.iq, size: 19)
                    Spacer()
                    DisciplineChip(discipline: segment.discipline)
                }.contentShape(Rectangle())
            }
            .accessibilityHint("Shows the segment on the map")
            NavigationLink(value: Route.segment(id, i)) {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 60).contentShape(Rectangle())
            }
            .accessibilityLabel("Open segment")
        }
        .padding(.leading, 20).padding(.trailing, 1).frame(minHeight: 62)
        .background(MosColor.card, in: Capsule())
        .sensoryFeedback(.selection, trigger: on)
    }

    /// Row without a score. It shows the run on the map like a segment does.
    private func note(_ id: PersistentIdentifier, _ text: String) -> some View {
        let on = spot == Spot(run: id, segment: nil)
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.3)) { spot = Spot(run: id, segment: nil) }
            } label: {
                HStack {
                    if on { Capsule().fill(MosColor.teal).frame(width: 3, height: 26) }
                    ScoreText(score: nil, size: 19)
                    Spacer()
                    Text(text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.trailing)
                }.frame(minHeight: 60).contentShape(Rectangle())
            }.accessibilityHint("Shows the run on the map")
            NavigationLink(value: Route.run(id)) {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 60).contentShape(Rectangle())
            }.accessibilityLabel("Open run")
        }
        .padding(.leading, 20).padding(.trailing, 1).frame(minHeight: 62)
        .background(MosColor.card, in: Capsule())
    }
}

/// Short licence line. The full text of all sources is under More, Map sources.
struct MapCredit: View {
    var body: some View {
        Text("© OpenStreetMap · OpenSkiMap · Protomaps · Mapterhorn")
            .font(.system(size: 8)).foregroundStyle(MosColor.text)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(MosColor.card.opacity(0.75), in: Capsule())
            .padding(6).allowsHitTesting(false)
    }
}

/// What the colours of the track mean. Same scale as in the run.
struct MapLegend: View {
    var speed: Bool
    var body: some View {
        Text(speed ? "Speed 0 to 70 km/h, light to dark" : "Edge angle 0 to 70°, light to dark").font(.system(size: 9, weight: .medium)).foregroundStyle(MosColor.text)
            .padding(.horizontal, 8).padding(.vertical, 4).background(MosColor.card.opacity(0.85), in: Capsule())
            .padding(6).allowsHitTesting(false)
    }
}

struct NoMapNote: View {
    var body: some View {
        Text("No track. There was no GPS signal during this run.").font(MosFont.of(13, .medium)).multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 11).background(MosColor.card, in: Capsule()).allowsHitTesting(false)
    }
}

// MARK: Segment

struct SegmentView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("lightMap") private var light = true
    @AppStorage("speedPath") private var speed = false
    @State private var turn: TurnRef?
    private struct TurnRef: Identifiable { let id: Int }
    let run: Run
    let index: Int

    var body: some View {
        let a = RunAnalysis.of(run)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MosMapView(track: a.track(index), fitTrack: true, styleVersion: model.maps.version)
                    .dayStyle(light).colour(speed ? .speed : .edge).pins(pins(a))
                    .onSelection { pin in turn = Int(pin).map(TurnRef.init) }
                    .onTap { lat, lon, reach in
                        if let i = a.turn(lat, lon, within: reach), a.range(index).contains(i) { turn = TurnRef(id: i) }
                    }
                    .frame(height: 290)
                    .overlay(alignment: .bottom) {
                        HStack(alignment: .bottom) {
                            MapCredit()
                            Spacer(minLength: 0)
                            if a.track.count > 1 { MapLegend(speed: speed) }
                        }
                    }
                    .overlay { if a.track.isEmpty { NoMapNote() } }
                if a.segments.indices.contains(index) { content(a, a.segments[index]) }
                else { Text("This segment is no longer available.").padding() }
            }
            .padding(.bottom, 24)
        }
        .background(MosColor.tile)
        .ignoresSafeArea(edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(MosColor.text)
        .sheet(item: $turn) { pick in
            if a.rows.indices.contains(pick.id) {
                IQDetail(title: "Turn \(pick.id + 1)", quality: a.rows[pick.id].quality, rows: [a.rows[pick.id]], single: true, run: run, turn: pick.id)
            }
        }
    }

    private func pins(_ a: RunAnalysis) -> [MapPin] {
        a.range(index).compactMap { i in
            a.rows[i].position(on: a.track).map {
                MapPin(id: String(i), title: "Turn \(i + 1)", lat: $0.0, lon: $0.1, symbol: a.rows[i].isRight ? "arrow.turn.up.right" : "arrow.turn.up.left")
            }
        }
    }

    @ViewBuilder private func content(_ a: RunAnalysis, _ segment: SkillSegment) -> some View {
        let rows = a.turns(index), id = run.persistentModelID
        let begin = run.start.addingTimeInterval((rows.first?.start ?? run.summary.start) - run.summary.start)
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Segment").font(MosFont.of(17, .medium))
                HStack {
                    Text("Run \(run.number)")
                    Spacer()
                    Text("\(Show.shortDay(begin)), \(Show.clock(begin))")
                }.font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }.padding(.horizontal, 4)
            heading("\(rows.count) scored turns", MosColor.teal)
            NavigationLink(value: Route.figure(id, index, .iq)) { SegmentPill(segment: segment) }.accessibilityHint("Opens the score of each turn")
            HStack(spacing: 13) {
                NavigationLink(value: Route.figure(id, index, .pitch)) { pitch(rows) }.frame(maxWidth: 118)
                NavigationLink(value: Route.figure(id, index, .surface)) { surface(a) }
            }.fixedSize(horizontal: false, vertical: true)
            highlights(segment, id)
            HStack(alignment: .top) {
                NavigationLink(value: Route.figure(id, index, .tempo)) { figure("metronome", "Tempo", RunAnalysis.tempo(rows).map { Show.int($0) + " tpm" }) }
                NavigationLink(value: Route.metric(id, index, .angle)) { figure("angle", "Edge angle", Metric.angle.meanValue(rows).map { Show.int($0) + "°" }) }
                NavigationLink(value: Route.figure(id, index, .peakG)) { figure("arrow.down.to.line", "Peak G", rows.compactMap { TurnFigure.peakG.reading($0) }.max().map { Show.decimal($0) + " g" }) }
            }.padding(.vertical, 20).instrumentCard()
            heading("Entire segment", MosColor.grey)
            stats(rows, a.track(index))
        }
        .padding(.horizontal, 14).frame(maxWidth: 620).frame(maxWidth: .infinity)
    }

    private func heading(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 9) {
            Circle().fill(color).frame(width: 9, height: 9)
            Caps(text, size: 12, color: MosColor.text)
        }.padding(.top, 8).padding(.leading, 6)
    }

    private func pitch(_ rows: [TurnMetrics]) -> some View {
        let values = rows.compactMap { $0.prediction?.grade }.filter(\.isFinite)
        let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        return VStack(alignment: .leading, spacing: 14) {
            Caps("Pitch", size: 10)
            HStack(spacing: 8) {
                SlopeSketch(degrees: mean ?? 0).stroke(MosColor.text, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
                    .frame(width: 32, height: 20).opacity(mean == nil ? 0.3 : 1)
                Text(mean.map { Show.int($0) + "°" } ?? "--").font(MosFont.of(15, .medium))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(18).instrumentCard()
        .accessibilityElement(children: .combine)
    }

    private func surface(_ a: RunAnalysis) -> some View {
        let best = a.terrain(index)
        return VStack(alignment: .leading, spacing: 14) {
            Caps("Snow surface", size: 10)
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.needle").font(.system(size: 20)).foregroundStyle(MosColor.deepTeal)
                VStack(alignment: .leading, spacing: 1) {
                    Text(best?.name ?? "--").font(MosFont.of(15, .medium))
                    Text(best == nil ? "Not detected" : best?.confidence.map { "Estimate · \($0) %" } ?? "Estimate").font(MosFont.of(10)).foregroundStyle(MosColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(18).instrumentCard()
        .accessibilityElement(children: .combine)
    }

    private func highlights(_ segment: SkillSegment, _ id: PersistentIdentifier) -> some View {
        let known = segment.discipline.skills.filter { segment.metrics[$0] != nil }
        let trained = model.discipline == segment.discipline ? model.skill : nil
        let weakest = known.min { $0.level(segment.metrics[$0] ?? 0) < $1.level(segment.metrics[$1] ?? 0) }
        let strongest = known.max { $0.level(segment.metrics[$0] ?? 0) < $1.level(segment.metrics[$1] ?? 0) }
        var shown = [SkiSkill]()
        for s in [trained, strongest, weakest].compactMap({ $0 }) where known.contains(s) && !shown.contains(s) { shown.append(s) }
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Caps("Skill highlights", size: 10)
                Spacer()
                NavigationLink(value: Route.metrics(id, index)) {
                    Text("All metrics").font(MosFont.of(13, .medium)).underline().foregroundStyle(MosColor.iceBlue).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            ForEach(shown, id: \.self) { skill in
                NavigationLink(value: Route.figure(id, index, .skill(skill))) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Caps("Skill \((segment.discipline.skills.firstIndex(of: skill) ?? 0) + 1)", size: 10)
                            Text(skill.rawValue).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
                            if skill == trained {
                                tag("scope", "Skill you are training")
                            } else if skill == strongest {
                                tag("star", "Strongest skill here")
                            } else {
                                tag("arrow.up.forward", "Most room to improve")
                            }
                        }
                        Spacer()
                        LevelBadge(level: segment.metrics[skill].map(skill.level), width: 40)
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                    }.contentShape(Rectangle())
                }
            }
            if shown.isEmpty { Text("No skill could be scored in this segment.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
        }
        .padding(20).instrumentCard()
    }

    private func tag(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(MosFont.of(11)).foregroundStyle(Color(hex: 0x4B2A66))
            .padding(.horizontal, 9).frame(height: 23).background(Color(hex: 0xE9D9F5), in: Capsule())
    }

    private func figure(_ symbol: String, _ title: String, _ value: String?) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 23, weight: .light)).foregroundStyle(MosColor.deepTeal).frame(height: 30)
            Caps(title, size: 9)
            Text(value ?? "--").font(MosFont.of(14, .medium)).monospacedDigit()
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func stats(_ rows: [TurnMetrics], _ part: [TrackPoint]) -> some View {
        let seconds = (rows.last?.end ?? 0) - (rows.first?.start ?? 0)
        return HStack {
            Stat(title: "Time", value: rows.isEmpty ? "--" : Show.time(seconds))
            StatLink(title: "Turns", value: String(rows.count), route: .metric(run.persistentModelID, index, .angle))
            StatLink(title: "Vertical", value: RunAnalysis.drop(part).map { Show.grouped($0) + " m" } ?? "--", route: .trace(run.persistentModelID, index, .altitude))
            StatLink(title: "Top speed", value: RunAnalysis.top(part).map { Show.speed($0) } ?? "--", route: .trace(run.persistentModelID, index, .speed))
        }.padding(20).instrumentCard()
    }
}

struct SegmentPill: View {
    var segment: SkillSegment
    var body: some View {
        HStack {
            ScoreText(score: segment.iq, size: 20)
            Spacer()
            DisciplineChip(discipline: segment.discipline)
        }
        .padding(.horizontal, 21).frame(minHeight: 68)
        .background(MosColor.card, in: Capsule())
    }
}

/// Triangle with the real pitch, drawn at least ten degrees steep so it stays visible.
struct SlopeSketch: Shape {
    var degrees: Double
    func path(in rect: CGRect) -> Path {
        let angle = min(38, max(10, abs(degrees))) * .pi / 180
        let h = min(rect.height, rect.width * tan(angle))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - h))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: Metrics

struct MetricsView: View {
    let run: Run
    var segment: Int?
    static let fields: [Metric] = [.parallel, .early, .similarity, .angle, .shape, .rhythm, .transition, .centered, .stability, .pressure, .separation, .sync, .rotation]

    var body: some View {
        let a = RunAnalysis.of(run)
        let rows = a.turns(segment).filter { $0.reliable == true }, id = run.persistentModelID
        ScrollView {
            VStack(spacing: 14) {
                if let segment, a.segments.indices.contains(segment) {
                    NavigationLink(value: Route.figure(run.persistentModelID, segment, .iq)) { SegmentPill(segment: a.segments[segment]) }
                        .accessibilityHint("Opens the score of each turn")
                } else {
                    NavigationLink(value: Route.figure(run.persistentModelID, nil, .iq)) {
                        HStack {
                            ScoreText(score: a.technique ? run.summary.quality?.iq : nil, size: 20)
                            Spacer()
                            Caps("Entire run")
                        }.padding(.horizontal, 21).frame(minHeight: 68).background(MosColor.card, in: Capsule())
                    }.accessibilityHint("Opens the score of each turn")
                }
                Text("All metrics").font(MosFont.of(15, .medium)).frame(minHeight: 56)
                VStack(spacing: 0) {
                    line(.figure(id, segment, .tempo), title: "Turn tempo", value: RunAnalysis.tempo(rows).map { Show.int($0) + " tpm" })
                    Rectangle().fill(MosColor.line).frame(height: 1)
                    line(.metric(id, segment, .duration), title: Metric.duration.label, value: Metric.duration.meanValue(rows).map { Metric.duration.text($0) })
                    ForEach(Self.fields, id: \.self) { field in
                        Rectangle().fill(MosColor.line).frame(height: 1)
                        let value = field.meanValue(rows)
                        line(.metric(id, segment, field), title: field.label, value: value.map { field.text($0) }, share: field.unit == "%" ? value : nil)
                    }
                    Rectangle().fill(MosColor.line).frame(height: 1)
                    let release = releaseEstimate(turns: rows, samples: a.track(segment))
                    line(.figure(id, segment, .release), title: "Weight release, estimate", value: release.map { Show.int($0) + "%" }, share: release)
                }.padding(.horizontal, 22).instrumentCard()
                Text("All values are estimated from the motion of your boots. Open a value marked -- to see why it is missing. Turns without reliable data are left out.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 10)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .navigationTitle(segment == nil ? "Run Details" : "Segment Details").navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ route: Route, title: String, value: String?, share: Double? = nil) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 18) {
                VStack(spacing: 11) {
                    HStack {
                        Caps(title, size: 11)
                        Spacer(minLength: 8)
                        Text(value ?? "--").font(MosFont.of(15, .medium)).monospacedDigit()
                    }
                    if let share {
                        GeometryReader { geo in
                            Capsule().fill(MosColor.tile)
                            Capsule().fill(MosColor.navy).frame(width: max(8, geo.size.width * min(1, max(0, share / 100))))
                        }.frame(height: 8)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            }
            .frame(minHeight: share == nil ? 64 : 80).contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value ?? "not measured")")
        .accessibilityAddTraits(.isButton)
    }
}

struct MetricView: View {
    let run: Run
    var segment: Int?
    @State var metric: Metric
    @State var pick: Int? = nil

    var body: some View {
        let a = RunAnalysis.of(run)
        let scored = a.turns(segment)
        ScrollView {
            VStack(spacing: 13) {
                selector(scored)
                VStack(alignment: .leading, spacing: 11) {
                    Caps("Definition", color: MosColor.text)
                    Text(metric.definition).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Turn-by-turn analysis", color: MosColor.text)
                    TurnBars(rows: a.rows, scored: a.range(segment), series: TurnSeries(metric, a.rows).because(run), pick: $pick)
                    if metric.meanValue(a.rows) != nil { TurnPick(run: run, rows: a.rows, pick: pick) }
                }.padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 14) {
                    Caps("Average turn path", color: MosColor.text)
                    AverageTurnPath(rows: scored.filter { $0.reliable == true }, points: a.track)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .navigationTitle("Metric Details").navigationBarTitleDisplayMode(.inline)
        .onChange(of: metric) { _, _ in pick = nil }
        #if DEBUG
        .onAppear { if pick == nil, UserDefaults.standard.string(forKey: "review") != nil { pick = a.rows.indices.last.map { $0 / 2 } } }
        #endif
    }

    private func selector(_ rows: [TurnMetrics]) -> some View {
        Menu {
            Picker("Metric", selection: $metric) {
                ForEach([Metric.duration] + MetricsView.fields, id: \.self) { m in
                    if m == metric || m.meanValue(rows) != nil { Text(m.label).tag(m) }
                }
            }
        } label: {
            HStack {
                Text("\(metric.label) (\(metric.text(metric.meanValue(rows))))").font(MosFont.of(14, .medium))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
            }.padding(.horizontal, 21).frame(minHeight: 58).background(MosColor.card, in: Capsule())
        }
    }
}

/// Bars of all turns of the run. Tap or drag to read one turn.
struct TurnBars: View {
    let rows: [TurnMetrics]
    /// Turns that belong to the score. nil if the run has none, for example with the iPhone alone.
    let scored: Range<Int>?
    let series: TurnSeries
    @Binding var pick: Int?
    private let plotHeight: CGFloat = 150
    private let top: CGFloat = 78
    private let axis: CGFloat = 34

    /// The next round number above the highest value.
    static func limit(_ highest: Double) -> Double {
        guard highest > 0 else { return 1 }
        let base = pow(10, floor(log10(highest)))
        return ([1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].first { $0 * base >= highest } ?? 10) * base
    }

    var body: some View {
        let shown = series.values
        let limit = series.top ?? Self.limit(shown.compactMap { $0 }.max() ?? 0)
        VStack(spacing: 14) {
            if shown.compactMap({ $0 }).isEmpty {
                Text(series.missing).multilineTextAlignment(.center).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                GeometryReader { geo in
                    let room = geo.size.width - axis
                    let step = max(13, room / CGFloat(max(1, shown.count)))
                    ZStack(alignment: .topLeading) {
                        grid(limit, width: geo.size.width)
                        ScrollView(.horizontal, showsIndicators: false) {
                            bars(shown, limit: limit, step: step, room: room)
                        }
                        .scrollDisabled(step * CGFloat(shown.count) <= room + 1)
                        .frame(width: room).offset(x: axis)
                    }
                }.frame(height: top + plotHeight + 22)
                if let scored {
                    HStack(spacing: 18) {
                        key(MosColor.teal, "\(ScoreName.title) turns")
                        if scored.count < rows.count { key(MosColor.grey, "Other turns") }
                    }.frame(maxWidth: .infinity)
                }
            }
        }
        .animation(.spring(duration: 0.4), value: series.title)
        .sensoryFeedback(.selection, trigger: pick)
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
    }

    private func grid(_ limit: Double, width: CGFloat) -> some View {
        ForEach(0...5, id: \.self) { i in
            let value = limit * Double(i) / 5
            let y = top + plotHeight * (1 - CGFloat(i) / 5)
            Text(limit >= 10 ? Show.int(value) : String(format: limit >= 1 ? "%.1f" : "%.2f", value))
                .font(MosFont.of(10, .medium)).monospacedDigit().foregroundStyle(MosColor.secondary)
                .frame(width: axis - 8, alignment: .trailing).offset(y: y - 6)
            Rectangle().fill(MosColor.line).frame(width: width - axis, height: 1).offset(x: axis, y: y)
        }
    }

    private func bars(_ shown: [Double?], limit: Double, step: CGFloat, room: CGFloat) -> some View {
        let total = max(room, step * CGFloat(shown.count))
        return ZStack(alignment: .topLeading) {
            ForEach(shown.indices, id: \.self) { i in
                let h = max(2, plotHeight * CGFloat(min(1, max(0, (shown[i] ?? 0) / limit))))
                UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                    .fill(shown[i] == nil ? MosColor.line : scored?.contains(i) != false ? MosColor.teal : MosColor.grey)
                    .opacity(pick == nil || pick == i ? 1 : 0.55)
                    .frame(width: min(10, step * 0.45), height: h)
                    .offset(x: step * (CGFloat(i) + 0.5) - min(10, step * 0.45) / 2, y: top + plotHeight - h)
            }
            if let pick, shown.indices.contains(pick) {
                bubble(pick, shown[pick], x: step * (CGFloat(pick) + 0.5), total: total,
                       barTop: top + plotHeight * (1 - CGFloat(min(1, max(0, (shown[pick] ?? 0) / limit)))))
            }
        }
        .frame(width: total, height: top + plotHeight + 22, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { point in select(point.x, step, shown.count) }
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
            guard step * CGFloat(shown.count) <= room + 1, abs(drag.translation.width) > abs(drag.translation.height) else { return }
            select(drag.location.x, step, shown.count)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(series.title) for \(shown.count) turns")
        .accessibilityValue(pick.flatMap { i in shown.indices.contains(i) ? "Turn \(i + 1), \(shown[i].map { series.text(i, $0) } ?? "not measured")" : nil } ?? "No turn selected")
        .accessibilityAdjustableAction { direction in
            let next = (pick ?? -1) + (direction == .increment ? 1 : -1)
            if shown.indices.contains(next) { pick = next }
        }
    }

    private func select(_ x: CGFloat, _ step: CGFloat, _ count: Int) {
        let i = min(count - 1, max(0, Int(x / step)))
        withAnimation(.spring(duration: 0.25)) { pick = i }
    }

    private func bubble(_ i: Int, _ value: Double?, x: CGFloat, total: CGFloat, barTop: CGFloat) -> some View {
        let width: CGFloat = 104
        return ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: x, y: 52)); p.addLine(to: CGPoint(x: x, y: max(54, barTop - 2))) }
                .stroke(MosColor.navy, style: StrokeStyle(lineWidth: 1.4, dash: [2, 2.5]))
            VStack(alignment: .leading, spacing: 1) {
                Text(value.map { series.text(i, $0) } ?? "Not measured").font(MosFont.of(value == nil ? 13 : 16, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8)
                Text("\(rows[i].isRight ? "Right" : "Left") turn \(i + 1)").font(MosFont.of(11))
            }
            .foregroundStyle(.white).frame(width: width, height: 50)
            .background(MosColor.navy, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .offset(x: min(max(0, x - width / 2), max(0, total - width)))
        }.allowsHitTesting(false)
    }
}

/// Mean edge angle over a left and a right turn, integrated to a path. Darker means more edge.
struct AverageTurnPath: View {
    let rows: [TurnMetrics]
    let points: [TrackPoint]
    @State private var bin: Int?
    private static let bins = 20

    private func means(_ right: Bool) -> [Double?] {
        var sums = [Double](repeating: 0, count: Self.bins), counts = [Int](repeating: 0, count: Self.bins)
        var i = 0
        for t in rows where t.isRight == right && t.duration > 0 {
            while i < points.count && points[i].t < t.start { i += 1 }
            while i < points.count && points[i].t < t.end {
                let p = points[i]
                let bin = min(Self.bins - 1, Int(Double(Self.bins) * (p.t - t.start) / t.duration))
                if let edge = right ? p.edges().left : p.edges().right { sums[bin] += edge; counts[bin] += 1 }
                i += 1
            }
        }
        return sums.indices.map { counts[$0] == 0 ? nil : sums[$0] / Double(counts[$0]) }
    }

    private func reading(_ all: [Double?]) -> String {
        guard let bin, all.indices.contains(bin) else { return "Tap the path to read the edge angle." }
        let share = Int((Double(bin % Self.bins) + 0.5) / Double(Self.bins) * 100)
        return "\(bin < Self.bins ? "Left" : "Right") turn, \(share) % through: " + (all[bin].map { Show.int($0) + "° edge" } ?? "not measured")
    }

    private static func shade(_ angle: Double) -> Color {
        let f = min(1, max(0, angle / 45))
        // sand for flat skis, light blue, then nearly black
        let stops: [(Double, Double, Double)] = [(0.93, 0.86, 0.70), (0.55, 0.80, 0.90), (0.09, 0.12, 0.18)]
        let k = f * 2, j = min(1, Int(k)), u = k - Double(j)
        let a = stops[j], b = stops[j + 1]
        return Color(red: a.0 + (b.0 - a.0) * u, green: a.1 + (b.1 - a.1) * u, blue: a.2 + (b.2 - a.2) * u)
    }

    var body: some View {
        let left = means(false), right = means(true)
        let all = left + right
        if left.contains(where: { $0 != nil }) && right.contains(where: { $0 != nil }) {
            VStack(spacing: 16) {
                Canvas { context, size in
                    let side = all.map { sin(($0 ?? 0) * .pi / 180) }
                    let widest = max(0.5, side.prefix(Self.bins).reduce(0, +), side.suffix(Self.bins).reduce(0, +))
                    let scale = Double(size.width) * 0.32 / widest
                    var x = 0.0, y = 0.0, line = [CGPoint.zero]
                    let dy = Double(size.height) / Double(all.count)
                    for i in all.indices {
                        let u = (Double(i % Self.bins) + 0.5) / Double(Self.bins)
                        x += scale * side[i] * cos(u * .pi) * (i < Self.bins ? 1 : -1)
                        y += dy
                        line.append(CGPoint(x: x, y: y))
                    }
                    let lo = line.map(\.x).min() ?? 0, hi = line.map(\.x).max() ?? 0
                    let shift = Double(size.width) / 2 - Double(lo + hi) / 2
                    for i in all.indices {
                        guard let angle = all[i] else { continue }
                        let a = line[i], b = line[i + 1]
                        for ski in [-9.0, 9.0] {
                            var path = Path()
                            path.move(to: CGPoint(x: Double(a.x) + shift + ski, y: Double(a.y)))
                            path.addLine(to: CGPoint(x: Double(b.x) + shift + ski, y: Double(b.y) + 0.6))
                            context.stroke(path, with: .color(Self.shade(angle)), style: StrokeStyle(lineWidth: 8))
                        }
                    }
                    if let bin, all.indices.contains(bin) {
                        let p = CGPoint(x: Double(line[bin].x + line[bin + 1].x) / 2 + shift, y: Double(line[bin].y + line[bin + 1].y) / 2)
                        let ring = Path(ellipseIn: CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32))
                        context.stroke(ring, with: .color(MosColor.iceBlue), lineWidth: 2.5)
                    }
                }
                .frame(height: 240).contentShape(Rectangle())
                .onTapGesture { p in bin = min(all.count - 1, max(0, Int(p.y / 240 * CGFloat(all.count)))) }
                .sensoryFeedback(.selection, trigger: bin)
                .accessibilityElement().accessibilityLabel("Average turn path").accessibilityValue(reading(all))
                .accessibilityAdjustableAction { bin = min(all.count - 1, max(0, (bin ?? 0) + ($0 == .increment ? 1 : -1))) }
                Text(reading(all)).font(MosFont.of(13, .medium)).monospacedDigit().frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    Text("Flat")
                    LinearGradient(colors: [Self.shade(0), Self.shade(22), Self.shade(45)], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 90, height: 6).clipShape(Capsule())
                    Text("45° edge")
                }.font(MosFont.of(11)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity)
                Text("Shape estimated from edge angles, not a measured track.").font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
            }
        } else {
            Text("Needs scored left and right turns.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }
    }
}
