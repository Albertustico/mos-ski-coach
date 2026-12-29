import MosCoachCore
import MosFusion
import MosMap
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// Decoded turns, track and style segments of one run. Everything shown on the detail screens comes from here.
struct RunAnalysis {
    var rows: [TurnMetrics] = []
    var track: [TrackPoint] = []
    /// Tells a run without GPS from one whose track is damaged. Turns and score do not depend on it.
    var trackStatus = StoredTrack.Status.empty
    var segments: [SkillSegment] = []
    /// The usual level of the run next to its best 8 turns. No score: never used for records or trophies.
    var median: AltoMedian?
    /// False for phone recordings and runs with a data gap. Those get no technique score.
    var phoneTiming: PhoneRunTiming?
    var technique = false
    /// The 8 turns behind the score of the run, nil without a score or if they cannot be matched any more.
    var scored: Range<Int>?
    /// Positions from the GPS fixes. The rows of the track repeat the last fix, so they are no positions of their own.
    var replay = TrackReplay([], rated: false)

    /// Where the middle of a turn was. nil in a GPS gap: no pin is better than a pin at the wrong place.
    func place(_ turn: TurnMetrics, marking: Bool = false) -> (Double, Double)? {
        replay.position(at: turn.start + turn.duration / 2).flatMap { !marking || $0.marksPlace ? ($0.lat, $0.lon) : nil }
    }

    /// What the analysis was made from. A run that has changed is read again.
    private struct Revision: Equatable { let summary: Data; let turns, completed: Int }
    @MainActor private static var cache: [PersistentIdentifier: (revision: Revision, analysis: RunAnalysis)] = [:]
    @MainActor private static var order: [PersistentIdentifier] = []

    /// Short of memory, iOS would otherwise end the app, and with it a recording.
    @MainActor private static let warning: any NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { cache = [:]; order = [] } }

    @MainActor static func of(_ run: Run) -> RunAnalysis {
        _ = warning
        let id = run.persistentModelID
        let revision = Revision(summary: run.summaryData, turns: run.turnCount, completed: CompletedRuns.shared.count)
        if let known = cache[id], known.revision == revision { return known.analysis }
        let summary = run.summary
        let decoder = JSONDecoder()
        var a = RunAnalysis()
        a.rows = run.effectiveTurns.compactMap { try? decoder.decode(TurnMetrics.self, from: $0.metricsData) }.sorted { $0.start < $1.start }
        let stored = run.storedTrack
        (a.track, a.trackStatus) = (stored.points, stored.status)
        a.phoneTiming = PhoneRunTiming(summary, turns: a.rows)
        a.technique = summary.rated
        a.replay = TrackReplay(a.track, rated: a.technique)
        if a.technique { a.segments = SkillSegment.split(a.rows, scoreVersion: summary.scoreVersion) } else {
            // a gap or a missing boot measurement makes every technique value of the run unusable, not only the turns next to it
            for i in a.rows.indices { a.rows[i].reliable = false }
        }
        if a.technique, case .scored(let range) = ScoreExplanation(summary, turns: a.rows).scope { a.scored = range }
        if cache[id] == nil { order.append(id) }
        if a.technique && summary.altoIQ != nil && summary.scoreVersion == AltoScore.currentVersion { a.median = AltoMedian(a.rows) }
        cache[id] = (revision, a)
        if order.count > 40 { cache[order.removeFirst()] = nil }
        return a
    }

    func turns(_ segment: Int?) -> [TurnMetrics] {
        guard let segment, segments.indices.contains(segment) else { return rows }
        return Array(rows[segments[segment].turnRange])
    }

    func track(_ segment: Int?) -> [TrackPoint] {
        segment == nil || turns(segment).isEmpty ? track : RunParts.track(track, during: turns(segment))
    }

    /// From the first to the last turn of a segment, nil for the whole run.
    func time(_ segment: Int?) -> ClosedRange<Double>? {
        guard segment != nil, let first = turns(segment).first, let last = turns(segment).last, first.start <= last.end else { return nil }
        return first.start...last.end
    }

    func range(_ segment: Int?) -> Range<Int> {
        guard let segment, segments.indices.contains(segment) else { return rows.indices }
        return segments[segment].turnRange
    }

    /// The turns that stand out in a chart: those of the segment, or the 8 behind the score of the run. nil if there are none.
    func marked(_ segment: Int?) -> Range<Int>? { technique ? segment == nil ? scored : range(segment) : nil }

    /// The turn at the point of the track that was tapped.
    func turn(_ lat: Double, _ lon: Double, within metres: Double) -> Int? {
        RunParts.turn(rows, on: track, lat: lat, lon: lon, within: metres)
    }

    /// Most common snow type with the mean certainty of its turns.
    func terrain(_ segment: Int?) -> (name: String, confidence: Int?)? {
        let named = turns(segment).filter { $0.reliable == true }.compactMap(\.prediction).filter { $0.terrainLabel != nil }
        let groups = Dictionary(grouping: named, by: { $0.terrainLabel ?? "" })
        guard let best = groups.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }) else { return nil }
        // the value belongs to the snow class of a turn, not to "uneven", which is measured on its own
        let sure = best.value.filter { $0.uneven != true }.compactMap(\.surfaceConfidence)
        return (best.key, sure.isEmpty ? nil : sure.reduce(0, +) / sure.count)
    }

    /// Turns that belong to no segment, for example because the style changed too often.
    var leftover: Int { rows.count - segments.reduce(0) { $0 + $1.turnRange.count } }

    static func drop(_ part: [TrackPoint]) -> Double? { RunParts.drop(part) }
    static func top(_ part: [TrackPoint]) -> Double? { RunParts.topSpeed(part) }
    /// Turns per minute.
    static func tempo(_ part: [TurnMetrics]) -> Double? { TurnAverages.tempo(part.map(\.duration)) }
}

enum Route: Hashable {
    case profile
    case day(Date)
    /// The same screen, opened on its summary: after STOP.
    case daySummary(Date)
    case run(PersistentIdentifier)
    case segment(PersistentIdentifier, Int)
    case metrics(PersistentIdentifier, Int?)
    case metric(PersistentIdentifier, Int?, Metric, turn: Int? = nil)
    case figure(PersistentIdentifier, Int?, TurnFigure, turn: Int? = nil)
    case trace(PersistentIdentifier, Int?, TraceKind)
    case style(Discipline)
    case season(Int, SeasonValue)
    case kind(Period, TurnKind)
    case trend(Int, TrendValue)
    case recap(Int)
}

private struct PushRouteKey: EnvironmentKey { static let defaultValue: (Route) -> Void = { _ in } }

extension EnvironmentValues {
    /// Opens a screen from code, for example from a pin on a map. It goes onto the path like a tapped link: a screen pushed
    /// beside the path would be thrown away by the next link on it, and Back would skip it. Every stack with routes sets this.
    var pushRoute: (Route) -> Void {
        get { self[PushRouteKey.self] }
        set { self[PushRouteKey.self] = newValue }
    }
}

/// A navigation stack of routes for a sheet, which has no path of its own outside.
struct RouteStack<Root: View>: View {
    @State private var path = [Route]()
    @ViewBuilder var root: Root
    var body: some View {
        NavigationStack(path: $path) { root.navigationDestination(for: Route.self) { RouteScreen(route: $0) } }
            .environment(\.pushRoute) { path.append($0) }
    }
}

/// Resolves a route to its screen and handles a run that has been deleted meanwhile.
struct RouteScreen: View {
    let route: Route
    @Query(sort: \Run.start) private var runs: [Run]
    private func run(_ id: PersistentIdentifier) -> Run? { runs.first { $0.persistentModelID == id } }

    var body: some View { screen.scoreCurtain(.page) }

    @ViewBuilder private var screen: some View {
        switch route {
        case .profile: ProfileView(runs: runs)
        case .day(let date): DayView(date: date, runs: runs.filter { Calendar.current.isDate($0.shownStart, inSameDayAs: date) })
        case .daySummary(let date): DayView(date: date, runs: runs.filter { Calendar.current.isDate($0.shownStart, inSameDayAs: date) }, opening: .summary)
        case .run(let id): found(id) { RunDetailView(run: $0) }
        case .segment(let id, let i): found(id) { SegmentView(run: $0, index: i) }
        case .metrics(let id, let i): found(id) { MetricsView(run: $0, segment: i) }
        case .metric(let id, let i, let m, let turn): found(id) { MetricView(run: $0, segment: i, metric: m, pick: turn) }
        case .figure(let id, let i, let f, let turn): found(id) { FigureView(run: $0, segment: i, figure: f, pick: turn) }
        case .trace(let id, let i, let kind): found(id) { TraceView(run: $0, segment: i, kind: kind) }
        case .style(let d): StyleView(discipline: d, runs: runs)
        case .season(let year, let value): SeasonView(year: year, value: value, runs: runs)
        case .kind(let period, let kind): KindView(period: period, kind: kind, runs: runs)
        case .trend(let year, let value): TrendView(year: year, value: value, runs: runs)
        case .recap(let year): RecapView(year: year, runs: runs)
        }
    }

    @ViewBuilder private func found<Content: View>(_ id: PersistentIdentifier, @ViewBuilder _ content: (Run) -> Content) -> some View {
        if let run = run(id) { content(run) } else {
            Text("This run has been deleted.").frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.tile).pageTitle("", color: MosColor.tile)
        }
    }
}

// MARK: Day

/// Map on top, below it every run of the day with its segments and the height between them.
struct DayView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("lightMap") private var light = true
    @AppStorage("speedPath") private var speed = false
    let date: Date
    let runs: [Run]
    /// The page the screen starts on. It never changes by itself, so an answered question does not move the list.
    var opening = DayPage.runs
    private struct Spot: Equatable { var run: PersistentIdentifier; var segment: Int? }
    @State private var spot: Spot?
    /// nil until the rider chooses.
    @State private var chosenPage: DayPage?
    enum DayPage: String, CaseIterable { case summary = "Summary", runs = "Runs" }
    private var page: DayPage { chosenPage ?? opening }
    @Environment(\.pushRoute) private var push
    /// Tracks of all counted runs of the day. Shown until a row or the map is tapped.
    @State private var dayTrack: [TrackPoint] = []

    private var whole: [Run] { runs.counted.filter { !RunAnalysis.of($0).track.isEmpty } }
    private var current: Run? { whole.first { $0.persistentModelID == spot?.run } ?? whole.first ?? runs.first { $0.summary.phone == nil || $0.summary.countsInTotals } }
    /// Without a choice the first run with a track is the one on the map.
    private var chosen: Spot? {
        if let spot { return spot }
        guard let run = current else { return nil }
        return Spot(run: run.persistentModelID, segment: RunAnalysis.of(run).segments.isEmpty ? nil : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            map.frame(height: 305)
            ScrollView {
                VStack(spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Show.day(date)).font(MosFont.of(18, .medium))
                        Spacer()
                        Text(runs.countText).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    }
                    .padding(.horizontal, 6)
                    if !runs.isEmpty {
                        Picker("Page", selection: Binding(get: { page }, set: { chosenPage = $0 })) {
                            ForEach(DayPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented)
                    }
                    // also the way back to the only track from a run without one
                    if let spot, whole.contains(where: { $0.persistentModelID != spot.run }) {
                        Button { withAnimation(.spring(duration: 0.3)) { self.spot = nil } } label: {
                            Label("Show the whole day on the map", systemImage: "map").font(MosFont.of(13, .medium))
                                .frame(maxWidth: .infinity, minHeight: 44).background(MosColor.tile, in: Capsule())
                        }
                    }
                    if runs.isEmpty { Text("No runs on this day.").foregroundStyle(MosColor.secondary) }
                    if page == .runs {
                        ForEach(Array(runs.enumerated()), id: \.element.persistentModelID) { i, run in
                            if let lifts = run.summary.phone?.liftsBefore, !lifts.isEmpty {
                                ForEach(lifts.indices, id: \.self) { j in
                                    let lift = lifts[j]
                                    HStack {
                                        Image(systemName: "cablecar")
                                        VStack(alignment: .leading) {
                                            Text("Detected lift").font(MosFont.of(15,.medium))
                                            Text("Observed GPS only · \(lift.fixes) fixes").font(MosFont.of(12))
                                        }
                                        Spacer()
                                        Text("\(Show.time(lift.seconds)) · \(Show.distance(lift.distance))")
                                            .font(MosFont.of(14,.medium)).monospacedDigit()
                                    }.padding(18).instrumentCard(26)
                                }
                            } else if i > 0, runs[i-1].summary.phone?.isLift != true, run.summary.phone?.isLift != true, let climb = climb(from: runs[i - 1], to: run) { ascent(climb) }
                            card(run)
                        }
                    } else {
                        bestByStyle
                        let lifts = runs.filter { $0.summary.phone?.isLift == true }
                        if !lifts.isEmpty {
                            VStack(alignment:.leading,spacing:8) {
                                Label("Lift rides · \(lifts.count)",systemImage:"cablecar").font(MosFont.of(18,.semibold))
                                Text("\(Show.time(lifts.reduce(0) { $0 + ($1.summary.phone?.liftSeconds ?? 0) })) connected · \(Show.distance(lifts.reduce(0) { $0 + $1.distance }))")
                                    .font(MosFont.of(15,.medium)).monospacedDigit()
                                Text("Separate from downhill totals").foregroundStyle(MosColor.secondary).font(MosFont.of(13))
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(18).instrumentCard(26)
                        }
                        DaySummary(date: date, runs: runs)
                        TrainedSkillsCard(date: date)
                        if !runs.isEmpty {
                            DayNoteCard(date: date)
                            RecordingNotesCard(runs: runs)
                            DayPhotosCard(date: date)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 16)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.card)
        }
        .ignoresSafeArea(edges: .top)
        .mapPage()
        .foregroundStyle(MosColor.text)
        .task(id: whole.map(\.summaryData)) {
            if let spot, !whole.contains(where: { $0.persistentModelID == spot.run }) { self.spot = nil }
            dayTrack = DayTrack.join(whole.map { .init(start: $0.start.timeIntervalSinceReferenceDate, points: RunAnalysis.of($0).track) })
        }
    }

    private typealias Best = (style: Discipline, score: Int, key: (run: Run, segment: Int))

    private var best: [Best] {
        let all = runs.counted.sorted { $0.start < $1.start }.flatMap { run in
            RunAnalysis.of(run).segments.enumerated().map { i, s in (segment: s, key: (run: run, segment: i)) }
        }
        return DayBest.perStyle(all.reversed().comparable(\.segment).reversed().map { (style: $0.segment.discipline, score: $0.segment.iq, key: $0.key) })
    }

    @ViewBuilder private var bestByStyle: some View {
        let list = best
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Caps("Best segment by style", size: 12, color: MosColor.text).padding(.horizontal, 8)
                ForEach(list, id: \.style) { entry in
                    NavigationLink(value: Route.segment(entry.key.run.persistentModelID, entry.key.segment)) {
                        HStack {
                            ScoreText(score: entry.score, size: 19, label: "Segment")
                            Text("Run \(entry.key.run.number)").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                            Spacer()
                            DisciplineChip(discipline: entry.style)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 20).frame(minHeight: 70).background(MosColor.card, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 18)
            .background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        }
    }

    /// All runs of the day with a pin on the best segment of each style. A pin opens its segment.
    private var dayMap: some View {
        let list = best
        let edge = !speed && whole.contains { RunAnalysis.of($0).technique }
        let pins: [MapPin] = list.enumerated().compactMap { n, entry in
            let a = RunAnalysis.of(entry.key.run), part = a.turns(entry.key.segment)
            // no star where the GPS was too coarse to say where the segment was skied
            guard !part.isEmpty, let place = a.place(part[part.count / 2], marking: true) else { return nil }
            return MapPin(id: String(n), title: "Best \(entry.style.rawValue), segment score \(entry.score)",
                          lat: place.0, lon: place.1, color: 0x3BE6CD, symbol: "star.fill")
        }
        return MosMapView(track: dayTrack, fitTrack: true, styleVersion: model.maps.version)
            .dayStyle(light).colour(edge ? .edge : .speed)
            .pins(pins)
            .onSelection { pin in
                guard let n = Int(pin), list.indices.contains(n) else { return }
                push(.segment(list[n].key.run.persistentModelID, list[n].key.segment))
            }
            .onTap { lat, lon, reach in
                for run in whole {
                    let a = RunAnalysis.of(run)
                    guard let turn = a.turn(lat, lon, within: reach),
                          let i = a.segments.firstIndex(where: { $0.turnRange.contains(turn) }) else { continue }
                    spot = Spot(run: run.persistentModelID, segment: i)
                    chosenPage = .runs      // the tapped segment is marked there
                    return
                }
                // Phone runs have no boot technique segments. Select the nearest recorded fix.
                var match: (id: PersistentIdentifier, distance: Double)?
                for run in whole where run.summary.phone != nil {
                    if let distance = RunAnalysis.of(run).replay.phoneTapDistance(lat: lat, lon: lon, within: reach),
                       distance < (match?.distance ?? .infinity) {
                        match = (run.persistentModelID, distance)
                    }
                }
                if let match { push(.run(match.id)) }
            }
            // the map frames its track only once, so it starts again when the joined track arrives
            .id(dayTrack.count)
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom) {
                    MapCredit()
                    Spacer(minLength: 0)
                    MapLegend(speed: !edge)
                }
            }
    }

    @ViewBuilder private var map: some View {
        if spot == nil && whole.count > 1 && !dayTrack.isEmpty {
            dayMap
        } else if let run = current {
            let a = RunAnalysis.of(run)
            let id = run.persistentModelID, edge = a.technique && !speed
            MosMapView(track: a.track, fitTrack: true, styleVersion: model.maps.version)
                .dayStyle(light).colour(edge ? .edge : .speed)
                .pins(pins(a, chosen?.run == id ? chosen?.segment : nil))
                // the chosen segment stands out on the track, as in the reference
                .section(a.time(chosen?.run == id ? chosen?.segment : nil))
                .onSelection { pin in if let i = Int(pin) { push(.segment(id, i)) } }
                .onTap { lat, lon, reach in
                    if run.summary.phone != nil {
                        if a.replay.phoneTapDistance(lat: lat, lon: lon, within: reach) != nil { push(.run(id)) }
                        return
                    }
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
                .overlay { if a.track.isEmpty { NoMapNote(status: a.trackStatus) } }
        } else {
            MosMapView(styleVersion: model.maps.version).dayStyle(light)
        }
    }

    private func pins(_ a: RunAnalysis, _ segment: Int?) -> [MapPin] {
        a.segments.indices.compactMap { i in
            let part = a.turns(i)
            guard !part.isEmpty, let place = a.place(part[part.count / 2]) else { return nil }
            return MapPin(id: String(i), title: "Segment \(i + 1)", lat: place.0, lon: place.1, color: segment == i ? 0x3BE6CD : 0xB9CAD8, symbol: "figure.skiing.downhill")
        }
    }

    /// Height between two runs of the same recording.
    private func climb(from a: Run, to b: Run) -> Double? {
        HeightBetweenRuns.gain(
            from: .init(session: a.session?.persistentModelID, time: a.effectiveEnd, altitude: RunAnalysis.of(a).track.last?.shownAltitude),
            to: .init(session: b.session?.persistentModelID, time: b.start, altitude: RunAnalysis.of(b).track.first?.shownAltitude))
    }

    private func ascent(_ metres: Double) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.up.right").font(.system(size: 17))
            VStack(alignment: .leading, spacing: 3) {
                Caps("Higher start", color: MosColor.text)
                Text("Between runs, lift not detected").font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
            }
            Spacer()
            Text("\(Show.grouped(metres)) m").font(MosFont.of(14, .medium)).monospacedDigit()
        }
        .padding(.horizontal, 26).frame(minHeight: 76)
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
                        Caps("\(run.activityTitle) (\(Show.clock(run.shownStart)))",
                             size: 12, color: MosColor.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    }
                    if run.summary.phone?.isLift == true {
                        Label("\(Show.time(run.summary.phone?.liftSeconds ?? run.summary.activeSeconds)) · \(Show.distance(run.distance)) · GPS", systemImage: "cablecar")
                            .font(MosFont.of(15,.medium))
                    } else {
                        Text("\(Show.turnText(run.turnCount)) · \(Show.height(run.descent)) · \(Show.topSpeed(run.topSpeed))")
                            .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    }
                }
                .padding(.horizontal, 8).contentShape(Rectangle())
            }
            if run.summary.phone != nil {
                NavigationLink { RevisionView(run:run).pageTitle("") } label: {
                    Label("Edit timeline", systemImage:"slider.horizontal.3")
                        .font(MosFont.of(15,.medium)).frame(maxWidth:.infinity,minHeight:46)
                        .background(MosColor.tile,in:Capsule())
                }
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
        .background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
    }

    private func pill(_ id: PersistentIdentifier, _ a: RunAnalysis, _ i: Int) -> some View {
        let on = chosen == Spot(run: id, segment: i)
        let segment = a.segments[i]
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.3)) { spot = Spot(run: id, segment: i) }
            } label: {
                HStack {
                    if on { Capsule().fill(MosColor.teal).frame(width: 3, height: 26) }
                    ScoreText(score: segment.iq, size: 19, label: "Segment")
                    Spacer()
                    DisciplineChip(discipline: segment.discipline)
                }.frame(minHeight: 70).contentShape(Rectangle())
            }
            .accessibilityHint("Shows the segment on the map")
            .accessibilityAction(named: "Open segment") { push(.segment(id, i)) }
            if on { arrow(.segment(id, i), "Open segment") }
        }
        .padding(.leading, 20).padding(.trailing, on ? 1 : 22).frame(minHeight: 70)
        .background(MosColor.card, in: Capsule())
        .sensoryFeedback(.selection, trigger: on)
    }

    /// Only the row on the map has the arrow, so the first tap shows a row and the second one opens it.
    private func arrow(_ route: Route, _ label: String) -> some View {
        NavigationLink(value: route) {
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 70).contentShape(Rectangle())
        }.accessibilityLabel(label).transition(.opacity)
    }

    /// Row without a score. It shows the run on the map like a segment does.
    private func note(_ id: PersistentIdentifier, _ text: String) -> some View {
        let on = chosen == Spot(run: id, segment: nil)
        return HStack(spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.3)) { spot = Spot(run: id, segment: nil) }
            } label: {
                HStack {
                    if on { Capsule().fill(MosColor.teal).frame(width: 3, height: 26) }
                    ScoreText(score: nil, size: 19)
                    Spacer()
                    Text(text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.trailing)
                }.frame(minHeight: 70).contentShape(Rectangle())
            }.accessibilityHint("Shows the run on the map").accessibilityAction(named: "Open run") { push(.run(id)) }
            if on { arrow(.run(id), "Open run") }
        }
        .padding(.leading, 20).padding(.trailing, on ? 1 : 22).frame(minHeight: 70)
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
    let status: StoredTrack.Status
    var body: some View {
        Text(status.note ?? "No track.").font(MosFont.of(13, .medium)).multilineTextAlignment(.center)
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
                    .frame(height: 285)
                    .overlay(alignment: .bottom) {
                        HStack(alignment: .bottom) {
                            MapCredit()
                            Spacer(minLength: 0)
                            if a.track.count > 1 { MapLegend(speed: speed) }
                        }
                    }
                    .overlay { if a.track.isEmpty { NoMapNote(status: a.trackStatus) } }
                if a.segments.indices.contains(index) { content(a, a.segments[index]) }
                else { Text("This segment is no longer available.").padding() }
            }
            .padding(.bottom, 24)
        }
        .background(MosColor.tile)
        .ignoresSafeArea(edges: .top)
        .mapPage()
        .foregroundStyle(MosColor.text)
        .sheet(item: $turn) { pick in
            if a.rows.indices.contains(pick.id) {
                IQDetail(title: "Turn \(pick.id + 1)", quality: a.rows[pick.id].quality, rows: [a.rows[pick.id]], single: true, run: run, turn: pick.id)
            }
        }
    }

    private func pins(_ a: RunAnalysis) -> [MapPin] {
        a.range(index).compactMap { i in
            a.place(a.rows[i]).map {
                MapPin(id: String(i), title: "Turn \(i + 1)", lat: $0.0, lon: $0.1, symbol: a.rows[i].isRight ? "arrow.turn.up.right" : "arrow.turn.up.left",
                       small: a.range(index).count > 6)
            }
        }
    }

    @ViewBuilder private func content(_ a: RunAnalysis, _ segment: SkillSegment) -> some View {
        let rows = a.turns(index), id = run.persistentModelID
        let begin = run.start.addingTimeInterval((rows.first?.start ?? run.summary.start) - run.summary.start)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Segment").font(MosFont.of(16.5, .medium))
                HStack {
                    Text("Run \(run.number)")
                    Spacer()
                    Text("\(Show.shortDay(begin)), \(Show.clock(begin))")
                }.font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                Rectangle().fill(MosColor.line).frame(height: 1).padding(.top, 12)
            }.padding(.horizontal, 4)
            heading("\(rows.count) scored turns", MosColor.teal)
            NavigationLink(value: Route.figure(id, index, .iq)) { SegmentPill(segment: segment) }.accessibilityHint("Opens the score of each turn")
            HStack(spacing: 16) {
                NavigationLink(value: Route.figure(id, index, .pitch)) { pitch(rows) }.frame(maxWidth: 120)
                NavigationLink(value: Route.figure(id, index, .surface)) { surface(a) }
            }.fixedSize(horizontal: false, vertical: true)
            highlights(segment, id)
            HStack(alignment: .top, spacing: 0) {
                NavigationLink(value: Route.figure(id, index, .tempo)) { figure("metronome", "Tempo", RunAnalysis.tempo(rows).map { Show.int($0) + " tpm" }) }
                divider
                NavigationLink(value: Route.metric(id, index, .angle)) { figure("angle", "Edge angle", Metric.angle.meanValue(rows).map { Show.int($0) + "°" }) }
                divider
                NavigationLink(value: Route.figure(id, index, .peakG)) { figure("arrow.down.to.line", "Peak G", rows.compactMap { TurnFigure.peakG.reading($0) }.max().map { Show.decimal($0) + " g" }) }
            }.frame(minHeight: 133).instrumentCard()
            heading("Entire segment", MosColor.grey)
            stats(rows, a.track(index))
            // Alto's own cards stand below what the reference shows, so that its order stays
            SegmentHalvesCard(turns: rows)
            if let range = SegmentNote.Range(rows) { SegmentNoteCard(run: run.mark, range: range) }
        }
        .padding(.horizontal, 14).frame(maxWidth: 620).frame(maxWidth: .infinity)
    }

    private var divider: some View { Rectangle().fill(MosColor.line).frame(width: 1, height: 88) }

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
                    .overlay { SlopeSketch(degrees: mean ?? 0, arc: true).stroke(MosColor.teal, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)) }
                    .frame(width: 37, height: 24).opacity(mean == nil ? 0.3 : 1)
                Text(mean.map { Show.int($0) + "°" } ?? "--").font(MosFont.of(15, .medium))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(18).frame(minHeight: 102).instrumentCard()
        .accessibilityElement(children: .combine)
    }

    private func surface(_ a: RunAnalysis) -> some View {
        let best = a.terrain(index)
        return VStack(alignment: .leading, spacing: 14) {
            Caps("Snow surface", size: 10)
            HStack(spacing: 8) {
                SurfaceGauge(share: best?.confidence.map { Double($0) / 100 }).frame(width: 38, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(best?.name ?? "--").font(MosFont.of(15, .medium))
                    Text(best == nil ? "Not detected" : "Estimate").font(MosFont.of(10)).foregroundStyle(MosColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(18).frame(minHeight: 102).instrumentCard()
        .accessibilityElement(children: .combine)
    }

    private func highlights(_ segment: SkillSegment, _ id: PersistentIdentifier) -> some View {
        let known = segment.discipline.skills.filter { segment.metrics[$0] != nil }
        let trained = model.discipline == segment.discipline ? model.card?.skill : nil
        let weakest = known.filter(\.leveled).min { $0.level(segment.metrics[$0] ?? 0) < $1.level(segment.metrics[$1] ?? 0) }
        // one skill as in the reference, all others are behind "All metrics"
        let shown = [trained, weakest].compactMap { $0 }.first { known.contains($0) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Caps("Skill highlights", size: 10)
                Spacer()
                NavigationLink(value: Route.metrics(id, index)) {
                    Text("All metrics").font(MosFont.of(13, .medium)).underline().foregroundStyle(MosColor.iceBlue).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            Rectangle().fill(MosColor.line).frame(height: 1)
            if let skill = shown {
                NavigationLink(value: Route.figure(id, index, .skill(skill))) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Caps("Skill \((segment.discipline.skills.firstIndex(of: skill) ?? 0) + 1)", size: 10)
                            Text(skill.rawValue).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
                            if skill == trained {
                                tag("scope", "Skill you are training")
                            } else {
                                tag("arrow.up.forward", "Most room to improve")
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                    }.contentShape(Rectangle())
                }
            }
            if shown == nil { Text("No skill could be scored in this segment.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
        }
        .padding(20).instrumentCard()
    }

    private func tag(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(MosFont.of(11)).foregroundStyle(Color(hex: 0x4B2A66))
            .padding(.horizontal, 9).frame(height: 23).background(Color(hex: 0xE9D9F5), in: Capsule())
    }

    private func figure(_ symbol: String, _ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(MosColor.deepTeal).frame(height: 38)
            Caps(title, size: 9)
            Text(value ?? "--").font(MosFont.of(14, .medium)).monospacedDigit()
        }.padding(.leading, 20).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).accessibilityElement(children: .combine)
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
            ScoreText(score: segment.iq, size: 20, label: "Segment")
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
    /// Only the arc at the angle, drawn in its own colour.
    var arc = false
    func path(in rect: CGRect) -> Path {
        let angle = min(38, max(10, abs(degrees))) * .pi / 180
        let h = min(rect.height, rect.width * tan(angle))
        var p = Path()
        if arc {
            p.addArc(center: CGPoint(x: rect.maxX, y: rect.maxY), radius: rect.width * 0.5,
                     startAngle: .degrees(180), endAngle: .degrees(180 + atan2(Double(h), Double(rect.width)) * 180 / .pi), clockwise: false)
            return p
        }
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - h))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Half circle in three parts. The needle shows how sure the estimate is and is missing without one.
struct SurfaceGauge: View {
    var share: Double?
    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height - 2), r = min(size.width / 2, size.height) - 2
            for i in 0..<3 {
                var p = Path()
                p.addArc(center: c, radius: r, startAngle: .degrees(180 + Double(i) * 60 + 5), endAngle: .degrees(180 + Double(i + 1) * 60 - 5), clockwise: false)
                context.stroke(p, with: .color(share == nil ? MosColor.line : MosColor.teal), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            guard let share else { return }
            let a = Double.pi * (1 + min(1, max(0, share)))
            var needle = Path()
            needle.move(to: c)
            needle.addLine(to: CGPoint(x: c.x + r * 0.68 * CGFloat(cos(a)), y: c.y + r * 0.68 * CGFloat(sin(a))))
            context.stroke(needle, with: .color(MosColor.text), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(MosColor.text))
        }.accessibilityHidden(true)
    }
}

// MARK: Metrics

struct MetricsView: View {
    let run: Run
    var segment: Int?
    /// Order of the reference first, then Alto's own values.
    static let fields: [Metric] = [.parallel, .early, .similarity, .angle, .duration, .shape, .rhythm, .transition, .centered, .stability, .pressure, .separation, .sync, .rotation]

    var body: some View {
        let a = RunAnalysis.of(run)
        let rows = a.turns(segment).filter { $0.reliable == true }, id = run.persistentModelID
        ScrollView {
            LazyVStack(spacing: 14, pinnedViews: .sectionHeaders) {
                if let segment, a.segments.indices.contains(segment) {
                    NavigationLink(value: Route.figure(run.persistentModelID, segment, .iq)) { SegmentPill(segment: a.segments[segment]) }
                        .accessibilityHint("Opens the score of each turn")
                } else {
                    NavigationLink(value: Route.figure(run.persistentModelID, nil, .iq)) {
                        HStack {
                            ScoreText(score: a.technique ? run.summary.altoIQ : nil, size: 20)
                            Spacer()
                            Caps("Entire run")
                        }.padding(.horizontal, 21).frame(minHeight: 68).background(MosColor.card, in: Capsule())
                    }.accessibilityHint("Opens the score of each turn")
                }
                Section {
                    VStack(spacing: 0) {
                        line(.figure(id, segment, .tempo), title: "Turn tempo", value: RunAnalysis.tempo(rows).map { Show.int($0) + " tpm" })
                        ForEach(Self.fields.prefix(4), id: \.self) { row($0, rows, id) }
                        let release = releaseEstimate(turns: rows, samples: a.track(segment))
                        rule
                        line(.figure(id, segment, .release), title: "Weight release, estimate", value: release.map { Show.int($0) + "%" }, share: release)
                        let force = mean(.peakG, rows), pitch = mean(.pitch, rows)
                        rule
                        line(.figure(id, segment, .peakG), title: "G-force", value: force.map { Show.decimal($0) + " g" }, share: force.map { $0 / 4 * 100 })
                        rule
                        line(.figure(id, segment, .pitch), title: "Slope pitch, estimate", value: pitch.map { Show.int($0) + "°" })
                        ForEach(Self.fields.dropFirst(4), id: \.self) { row($0, rows, id) }
                        let smooth = EdgingSmoothness.of(rows)?.value
                        rule
                        line(.figure(id, segment, .smoothness), title: "Edging smoothness, estimate", value: smooth.map { Show.int($0) + "%" }, share: smooth)
                        ForEach([TurnFigure.heldEdge, .bootTurn, .distance], id: \.self) { figure in
                            let value = mean(figure, rows)
                            rule
                            line(.figure(id, segment, figure), title: figure.title, value: value.map(figure.text), share: figure == .heldEdge ? value : nil)
                        }
                    }.padding(.leading, 27).padding(.trailing, 18).instrumentCard()
                    Text("All values are estimated from the motion of your boots. Open a value marked -- to see why it is missing. Turns without reliable data are left out.")
                        .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 10)
                } header: { header(id) }
            }
            .padding(.horizontal, 15).padding(.vertical, 14).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .pageTitle(segment == nil ? "Run Details" : "Segment Details", line: true, color: MosColor.tile)
    }

    /// Stays below the title while the values scroll. The arrow leads from the segment to the whole run.
    @ViewBuilder private func header(_ id: PersistentIdentifier) -> some View {
        let title = Text("All metrics").font(MosFont.of(14.5, .medium)).frame(maxWidth: .infinity)
        Group {
            if segment != nil {
                NavigationLink(value: Route.metrics(id, nil)) {
                    title.overlay(alignment: .trailing) { Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).padding(.trailing, 5) }
                        .frame(minHeight: 72).contentShape(Rectangle())
                }.accessibilityHint("Opens the values of the whole run")
            } else { title.frame(minHeight: 72) }
        }.background(MosColor.tile)
    }

    private var rule: some View { Rectangle().fill(MosColor.line).frame(height: 1) }

    private func mean(_ figure: TurnFigure, _ rows: [TurnMetrics]) -> Double? {
        let values = rows.compactMap { figure.reading($0) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    @ViewBuilder private func row(_ field: Metric, _ rows: [TurnMetrics], _ id: PersistentIdentifier) -> some View {
        let value = field.meanValue(rows)
        rule
        line(.metric(id, segment, field), title: field.label, value: value.map { field.text($0) },
             share: field.unit == "%" ? value : field == .angle ? value.map { $0 / 90 * 100 } : nil)
    }

    private func line(_ route: Route, title: String, value: String?, share: Double? = nil) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 25) {
                VStack(spacing: 11) {
                    HStack {
                        Caps(title, size: 10.5)
                        Spacer(minLength: 8)
                        Text(value ?? "--").font(MosFont.of(15.5, .medium)).monospacedDigit()
                    }
                    if let share {
                        GeometryReader { geo in
                            Capsule().fill(MosColor.tile)
                            Capsule().fill(MosColor.navy).frame(width: max(8, geo.size.width * min(1, max(0, share / 100))))
                        }.frame(height: 9.5)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            }
            .frame(minHeight: share == nil ? 72 : 91).contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value ?? "not measured")")
        .accessibilityAddTraits(.isButton)
    }
}

struct MetricView: View {
    @Environment(AppModel.self) private var model
    let run: Run
    var segment: Int?
    @State var metric: Metric
    @State var pick: Int? = nil

    var body: some View {
        let a = RunAnalysis.of(run)
        let scored = a.turns(segment)
        ScrollViewReader { reader in
        ScrollView {
            VStack(spacing: 13) {
                selector(scored)
                // the tiles that lead here name the median and the highest, so the same numbers come first
                if metric == .angle {
                    let edges = scored.compactMap(metric.reading)
                    HStack {
                        Stat(title: "Edge median", value: edges.isEmpty ? "--" : metric.text(median(edges)))
                        Stat(title: "Edge max", value: metric.text(edges.max()))
                        Stat(title: "Average", value: metric.text(metric.meanValue(scored)))
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
                }
                VStack(alignment: .leading, spacing: 11) {
                    Caps("Definition", size: 12, color: MosColor.text)
                    Text(metric.definition).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard()
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Turn-by-turn analysis", size: 12, color: MosColor.text)
                    TurnBars(rows: a.rows, marked: a.marked(segment), ofSegment: segment != nil, series: TurnSeries(metric, a.rows).because(run).aiming(at: model.goal(metric.skill, average: metric.meanValue(scored))), run: run, pick: $pick)
                    if metric.meanValue(a.rows) != nil { TurnPick(run: run, rows: a.rows, pick: pick) }
                }.padding(21).instrumentCard()
                if metric == .angle && a.technique, let i = pick, a.rows.indices.contains(i) {
                    BootRollCard(roll: TurnRoll(turn: a.rows[i], track: a.track)).padding(21).instrumentCard()
                }
                VStack(alignment: .leading, spacing: 14) {
                    Caps("Average turn path", size: 12, color: MosColor.text)
                    AverageTurnPath(rows: scored.filter { $0.reliable == true }, points: a.track)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(21).instrumentCard().id("path")
                MotionCard(run: run, turn: pick)
                TrendLink(date: run.shownStart, value: .metric(metric))
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .pageTitle("Metric Details", line: true, color: MosColor.tile)
        .onChange(of: metric) { _, _ in pick = nil }
        #if DEBUG
        .onAppear { if pick == nil, UserDefaults.standard.string(forKey: "review") != nil { pick = a.rows.indices.last.map { $0 / 2 } } }
        .task {
            guard UserDefaults.standard.string(forKey: "review") == "87" else { return }
            try? await Task.sleep(for: .seconds(1))
            reader.scrollTo("path", anchor: .center)
        }
        #endif
        }
    }

    private func selector(_ rows: [TurnMetrics]) -> some View {
        Menu {
            Picker("Metric", selection: $metric) {
                ForEach(MetricsView.fields, id: \.self) { m in
                    if m == metric || m.meanValue(rows) != nil { Text(m.label).tag(m) }
                }
            }
        } label: {
            HStack {
                Text("\(metric.label) (\(metric.text(metric.meanValue(rows))))").font(MosFont.of(14, .medium))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
            }.padding(.horizontal, 25).frame(minHeight: 66).background(MosColor.card, in: Capsule())
        }
    }
}

/// Bars of all turns of the run. Tap or drag to read one turn.
struct TurnBars: View {
    let rows: [TurnMetrics]
    /// See `RunAnalysis.marked`. nil: all bars look the same, and there is no legend.
    let marked: Range<Int>?
    let ofSegment: Bool
    let series: TurnSeries
    /// Run of the turns. With it a tap on the bubble opens the turn.
    var run: Run? = nil
    @Binding var pick: Int?
    @State private var detail: Detail?
    private struct Detail: Identifiable { let id: Int }
    private let plotHeight: CGFloat = 182
    private let top: CGFloat = 84
    private static let bubbleSize = CGSize(width: 95, height: 60)
    private static let bubbleMark = "bubble"
    private let axis: CGFloat = 34

    var body: some View {
        let shown = series.values
        let limit = series.top ?? ChartScale.limit(shown.compactMap { $0 }.max() ?? 0)
        VStack(spacing: 14) {
            if shown.compactMap({ $0 }).isEmpty {
                Text(series.missing).multilineTextAlignment(.center).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                GeometryReader { geo in
                    let room = geo.size.width - axis
                    let step = max(13, room / CGFloat(max(1, shown.count)))
                    ZStack(alignment: .topLeading) {
                        if let goal = series.goal, goal.value < limit { zone(goal, limit, width: geo.size.width) }
                        grid(limit, width: geo.size.width)
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                bars(shown, limit: limit, step: step, room: room)
                            }
                            .scrollDisabled(step * CGFloat(shown.count) <= room + 1)
                            // a long run scrolls, the bubble of the picked turn must not be cut at the edge
                            .onAppear { proxy.scrollTo(Self.bubbleMark) }
                            .onChange(of: pick) { _, _ in withAnimation { proxy.scrollTo(Self.bubbleMark) } }
                        }
                        .frame(width: room).offset(x: axis)
                    }
                }.frame(height: top + plotHeight + 22)
                if let marked {
                    HStack(spacing: 18) {
                        key(MosColor.teal, ofSegment ? "Turns of the segment" : "\(ScoreName.title) turns")
                        if marked.count < rows.count { key(MosColor.grey, "Other turns") }
                    }.frame(maxWidth: .infinity)
                }
                if let goal = series.goal {
                    Text("Shaded: goal of level \(goal.level), from \(goal.skill.text(goal.value)). Alto's own levels.")
                        .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity)
                }
            }
        }
        .animation(.spring(duration: 0.4), value: series.title)
        .sensoryFeedback(.selection, trigger: pick)
        .sheet(item: $detail) { turn in
            if rows.indices.contains(turn.id) {
                let m = rows[turn.id]
                IQDetail(title: "Turn \(turn.id + 1)", quality: m.reliable == true ? m.quality : nil, rows: [m], single: true, run: run, turn: turn.id,
                         reason: run?.summary.unratedReason)
            }
        }
    }

    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 7, height: 7); Text(text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
    }

    private func zone(_ goal: SkillGoal, _ limit: Double, width: CGFloat) -> some View {
        let height = plotHeight * CGFloat(1 - max(0, goal.value) / limit)
        return ZStack(alignment: .bottom) {
            Rectangle().fill(MosColor.glacier.opacity(0.18))
            Path { p in p.move(to: CGPoint(x: 0, y: height)); p.addLine(to: CGPoint(x: width - axis, y: height)) }
                .stroke(MosColor.iceBlue, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        }
        .frame(width: width - axis, height: height).offset(x: axis, y: top).accessibilityHidden(true)
    }

    private func grid(_ limit: Double, width: CGFloat) -> some View {
        ForEach(0...5, id: \.self) { i in
            let value = limit * Double(i) / 5
            let y = top + plotHeight * (1 - CGFloat(i) / 5)
            Text(limit >= 10 ? Show.int(value) : String(format: limit >= 1 ? "%.1f" : "%.2f", value))
                .font(MosFont.of(10.5, .semibold)).monospacedDigit().foregroundStyle(MosColor.text)
                .frame(width: axis - 8, alignment: .trailing).offset(y: y - 6)
            Rectangle().fill(MosColor.line).frame(width: width - axis, height: 1).offset(x: axis, y: y)
        }
    }

    private func bars(_ shown: [Double?], limit: Double, step: CGFloat, room: CGFloat) -> some View {
        let total = max(room, step * CGFloat(shown.count))
        return ZStack(alignment: .topLeading) {
            ForEach(shown.indices, id: \.self) { i in
                let width = min(9, step * 0.47), x = step * (CGFloat(i) + 0.5) - width / 2
                if let value = shown[i] {
                    let h = max(2, plotHeight * CGFloat(min(1, max(0, value / limit))))
                    UnevenRoundedRectangle(topLeadingRadius: 2.5, topTrailingRadius: 2.5)
                        .fill(marked?.contains(i) != false ? MosColor.teal : MosColor.grey)
                        .frame(width: width, height: h).offset(x: x, y: top + plotHeight - h)
                } else {
                    // no bar, because a low one would look like a value near 0
                    Circle().stroke(MosColor.grey, lineWidth: 1.2).frame(width: 5, height: 5)
                        .offset(x: x + width / 2 - 2.5, y: top + plotHeight + 7)
                }
            }
            if let pick, shown.indices.contains(pick) {
                bubble(pick, shown[pick], x: step * (CGFloat(pick) + 0.5), total: total,
                       barTop: top + plotHeight * (1 - CGFloat(min(1, max(0, (shown[pick] ?? 0) / limit)))))
                // Takes the place of the bubble in the layout, an offset alone would not be found by scrollTo.
                HStack(spacing: 0) {
                    Color.clear.frame(width: bubbleLeft(step * (CGFloat(pick) + 0.5), total), height: 1)
                    Color.clear.frame(width: Self.bubbleSize.width, height: 1).id(Self.bubbleMark)
                }.allowsHitTesting(false)
            }
        }
        .frame(width: total, height: top + plotHeight + 22, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { point in
            if run != nil, let pick, shown.indices.contains(pick), point.y <= Self.bubbleSize.height,
               abs(point.x - bubbleLeft(step * (CGFloat(pick) + 0.5), total) - Self.bubbleSize.width / 2) <= Self.bubbleSize.width / 2 {
                detail = Detail(id: pick)
            } else { select(point.x, step, shown.count) }
        }
        // a long run scrolls sideways instead
        .sidewaysDrag(step * CGFloat(shown.count) <= room + 1) { select($0, step, shown.count) }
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

    private func bubbleLeft(_ x: CGFloat, _ total: CGFloat) -> CGFloat { min(max(0, x - Self.bubbleSize.width / 2), max(0, total - Self.bubbleSize.width)) }

    private func bubble(_ i: Int, _ value: Double?, x: CGFloat, total: CGFloat, barTop: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { p in p.move(to: CGPoint(x: x, y: Self.bubbleSize.height)); p.addLine(to: CGPoint(x: x, y: max(Self.bubbleSize.height + 2, barTop - 2))) }
                .stroke(MosColor.navy, style: StrokeStyle(lineWidth: 1.4, dash: [2, 2.5]))
            VStack(alignment: .leading, spacing: 4) {
                Text(value.map { series.text(i, $0) } ?? "Not measured").font(MosFont.of(value == nil ? 13 : 16, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(rows[i].isRight ? "Right turn" : "Left turn").font(MosFont.of(11))
            }
            .foregroundStyle(.white).padding(.leading, 20).padding(.trailing, 6).frame(width: Self.bubbleSize.width, height: Self.bubbleSize.height, alignment: .leading)
            .background(MosColor.navy, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .offset(x: bubbleLeft(x, total))
        }.allowsHitTesting(false)
    }
}

/// Mean edge angle over a left and a right turn, integrated to a path. Darker means more edge.
struct AverageTurnPath: View {
    let rows: [TurnMetrics]
    let points: [TrackPoint]
    @State private var bin: Int?
    private static let bins = 20

    private func means(_ right: Bool) -> [Double?] { TurnAverages.edgePath(rows, rows: points, right: right, bins: Self.bins) }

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
