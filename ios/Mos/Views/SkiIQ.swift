import SwiftUI
import SwiftData
import MosFusion
import MosStore
import MosCoachCore

struct IQDial: View {
    let score: Int?
    var size: CGFloat = 94
    /// A single turn has a turn quality, not an Alto:IQ.
    var label = ScoreName.title
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            Circle().stroke(MosColor.tile, lineWidth: 5)
            Circle().trim(from: 0, to: CGFloat(score ?? 0)/160)
                .stroke(MosColor.teal, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduced ? nil : .spring(response: 0.42, dampingFraction: 0.87), value: score)
            VStack(spacing: 0) {
                Text(score.map(String.init) ?? "--").font(MosFont.of(size*0.29,.medium)).monospacedDigit().foregroundStyle(MosColor.text)
                Text(label).font(MosFont.of(size*0.115)).foregroundStyle(MosColor.secondary)
            }
        }.frame(width:size,height:size).padding(4).accessibilityElement(children:.combine)
    }
}

struct IQDetail: View {
    let title: String
    let quality: TurnQuality?
    /// All turns of the run, or the one turn of `single`.
    let rows: [TurnMetrics]
    var single = false
    /// Saved run behind the values. Each line opens its chart then. Without it a line shows what the value means.
    var run: Run? = nil
    var turn: Int? = nil
    /// Why there is no score.
    var reason: String? = nil
    @State private var open: Metric?
    @State private var openItem: TechniqueLayout.Item?
    /// Control, Intensity and Line (true) or the four parts of the score.
    @AppStorage("techniqueCIL") private var cil = true
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @Query private var runs: [Run]
    @State private var best: [Double] = []
    @State private var high: Int?
    @State private var recordMetrics: [TurnMetrics] = []
    @State private var usual: PersonalReference?
    /// Which turns the values are made from, and what they have to do with the score.
    private var explained: ScoreExplanation {
        if single, let turn = rows.first { return ScoreExplanation(turn: turn, version: run == nil ? AltoScore.currentVersion : run?.summary.scoreVersion) }
        return ScoreExplanation(run?.summary ?? RunSummary(), turns: rows)
    }
    private static let advice = ["Stay centred over your feet and keep your shins in contact with the boot.", "Build your edge angle earlier and more evenly.",
                                 "Keep both skis parallel when you change direction.", "Make the next turns the same length."]
    private func scores(_ q: TurnQuality) -> [Double] { [q.balance,q.edging,q.rotary,q.rhythm] }

    var body: some View {
        RouteStack {
            content.toolbar(.hidden, for: .navigationBar)
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .task { await compare() }
        .scoreCurtain(.sheet)
    }

    private var content: some View {
        let explained = explained
        return Screen(title: title) {
            if let m = rows.first, single {
                HStack {
                    Value(title:"Left boot",value:m.reliable == true ? "\(Show.int(m.isRight ? m.maxEdge : m.maxEdgeInside))°" : "--")
                    Value(title:"Right boot",value:m.reliable == true ? "\(Show.int(m.isRight ? m.maxEdgeInside : m.maxEdge))°" : "--")
                    Value(title:"Duration",value:"\(Show.decimal(m.duration)) s")
                }
                Text(m.isRight ? "Right turn, peak angles" : "Left turn, peak angles")
                    .foregroundStyle(MosColor.secondary)
                if m.suspectsSnowplow == true {
                    Text("Snowplow suspected: both boots stood mostly on their inside edges. It gets no \(ScoreName.title).").font(.footnote).foregroundStyle(MosColor.secondary)
                }
            }
            if let quality {
                Card {
                    HStack(spacing:20) {
                        IQDial(score:single ? quality.iq : run?.summary.altoIQ ?? quality.iq,size:115,
                               label:single ? "Turn quality" : ScoreName.title)
                        VStack(alignment:.leading,spacing:6) {
                            Text("PRIMARY FOCUS").font(.caption.bold()).tracking(1)
                            Text(Metric.pillars[quality.focusIndex]).font(.title2.bold())
                            Text("Best \(high.map(String.init) ?? "--") of 160").font(.subheadline)
                        }
                    }
                    Text(Self.advice[quality.focusIndex])
                }
            } else {
                Card {
                    Text("Not scored").font(.title3.bold())
                    Text(reason ?? "\(ScoreName.title) needs 8 reliable turns in a row.")
                }
            }
            Picker("Grouping", selection: $cil) {
                Text("Control, Intensity, Line").tag(true)
                Text("Score parts").tag(false)
            }.pickerStyle(.segmented)
            if !rows.isEmpty {
                Text(explained.scopeText + (single || run == nil ? "" : " The charts behind the lines show the whole run."))
                    .font(.footnote).foregroundStyle(MosColor.secondary)
            }
            if cil {
                Text(explained.layoutText).font(.footnote).foregroundStyle(MosColor.secondary)
                ForEach(TechniqueLayout.groups(for: explained.discipline), id: \.category) { group($0, explained) }
                Text("Grouping by Alto. It changes no score and has no score of its own.")
                    .font(.footnote).foregroundStyle(MosColor.secondary)
            } else {
                ForEach(Metric.groups.indices,id:\.self) { i in
                    pillar(i, explained)
                }
                if let text = single ? (quality == nil ? nil : "A single turn always uses the standard weights, whatever the style.") : run?.summary.scoreWeighting {
                    Text(text).font(.footnote).foregroundStyle(MosColor.secondary)
                }
            }
            if let known = Metric.allCases.compactMap({ usual?.usual($0) }).max(by: { $0.runs < $1.runs }) {
                Text("\"Usual\" is the median of up to \(known.runs) of your other runs, \(Show.shortDay(known.from)) to \(Show.shortDay(known.to)), with the same style, snow and score version. It is what you did, not a target and not other skiers.")
                    .font(.footnote).foregroundStyle(MosColor.secondary)
            }
            Text("Local estimate from motion data. Each line is compared with your best measurement of the same kind. Load share comes from acceleration, turn shape from edge movement. Separation needs the iPhone fixed to your chest. Missing values show --.")
                .font(.footnote).foregroundStyle(MosColor.secondary)
        }.padding(.top,22).background(MosColor.background)
        .safeAreaInset(edge:.bottom) {
            // with a ground of its own, so that the lines do not run behind the button
            Button("Done"){ dismiss() }.buttonStyle(BigButtonStyle(filled:true)).padding().background(MosColor.background)
        }
    }

    /// Best values of all rated runs. Not needed if nothing can be compared with them.
    private func compare() async {
        guard quality != nil else { return }
        let decoder = JSONDecoder()
        var maxima = Array(repeating:0.0,count:4)
        var top: Int?
        var winning: [TurnMetrics] = []
        var winner: RunSummary?
        // a record only counts against runs scored in the same way and with the same kind of turn
        let group = self.run?.summary.scoreGroup
        let version = self.run == nil ? AltoScore.currentVersion : self.run?.summary.scoreVersion
        let rivals = runs.filter { run in run.summary.rated && (single ? run.summary.scoreVersion == version : group == nil || run.summary.scoreGroup == group) }
        if single {
            // in parts, so that the turns of a season never lie in memory as a whole
            for part in stride(from:0,to:rivals.count,by:20) {
                let some = Array(rivals[part..<min(part+20,rivals.count)])
                guard let read = await RunDigests.turns(some) else { return }
                for t in some.flatMap({ read[$0.persistentModelID] ?? [] }) where t.reliable == true {
                    guard let q = t.quality else { continue }
                    maxima = zip(maxima,scores(q)).map { max($0.0,$0.1) }
                    if q.iq > (top ?? -1) { top=q.iq; winning=[t] }
                }
            }
        }
        for run in single ? [] : rivals where run.isStored {
            if let q = run.summary.scoredQuality, let iq = run.summary.altoIQ {
                maxima = zip(maxima,scores(q)).map { max($0.0,$0.1) }
                if iq > (top ?? -1) {
                    top=iq; winner=run.summary
                    winning=run.turns.compactMap { try? decoder.decode(TurnMetrics.self,from:$0.metricsData) }
                }
            }
            await Task.yield()
            if Task.isCancelled { return }
        }
        // of the winning run only the turns behind its score, like the values they stand next to
        if !single, let summary = winner { winning = ScoreExplanation(summary, turns: winning.sorted { $0.start < $1.start }).turns }
        high=top; best=top == nil ? [] : maxima; recordMetrics=winning
        if !single, let run = self.run, run.isStored {
            let others = runs.filter { $0.isStored && $0.persistentModelID != run.persistentModelID && $0.summary.rated && $0.summary.scoreGroup == group }
                .sorted { $0.start > $1.start }.prefix(20)
            let own = input(run), inputs = others.count < PersonalReference.runsNeeded ? [] : others.map(input)
            let found = await Task.detached { PersonalReference(for: own, others: inputs) }.value
            if !Task.isCancelled { usual = found }
        }
    }
    private func input(_ run: Run) -> PisteRunInput {
        PisteRunInput(id: "\(run.persistentModelID)", start: run.shownStart, summary: run.summary, turns: run.turns.map(\.metricsData),
                      track: Data(), notedSnow: model.dayNote(on: run.shownStart).snow)
    }

    private func pillar(_ i: Int, _ explained: ScoreExplanation) -> some View {
        let v = quality.flatMap { i == 3 && $0.rhythmKnown == false ? nil : scores($0)[i] }
        return Card {
            if let id = run?.persistentModelID {
                NavigationLink(value: Route.figure(id, nil, .pillar(i), turn: turn)) { head(i, v, explained.pointsText(i), arrow: true) }.accessibilityHint("Opens the chart")
            } else { head(i, v, explained.pointsText(i), arrow: false) }
            ForEach(Metric.groups[i],id:\.self) { metric in
                if let id = run?.persistentModelID {
                    NavigationLink(value: Route.metric(id, nil, metric, turn: turn)) { line(metric, explained, "chevron.right") }.accessibilityHint("Opens the chart")
                } else {
                    Button { withAnimation(.spring(duration: 0.3)) { open = open == metric ? nil : metric } } label: {
                        line(metric, explained, open == metric ? "chevron.up" : "chevron.down")
                    }.accessibilityHint("Shows what the value means")
                    if open == metric {
                        Text(metric.definition + (metric.meanValue(explained.turns) == nil ? " " + (reason ?? metric.missing) : ""))
                            .font(.footnote).foregroundStyle(MosColor.secondary)
                    }
                }
            }
        }
    }
    /// Without a value there is no bar, because an empty one looks like 0.
    private func head(_ i: Int, _ v: Double?, _ points: String?, arrow: Bool) -> some View {
        VStack(spacing:9) {
            HStack {
                Text(Metric.pillars[i]).font(.title3.bold())
                Spacer()
                Text(v.map { "\(Show.int($0)) / 100" } ?? "--").font(MosFont.number(16))
                if let v, best.indices.contains(i) {
                    Text(v >= best[i] ? "★" : "↓ \(Show.int(best[i]-v))").font(.caption)
                }
                if arrow { Image(systemName:"chevron.right").font(.system(size:13,weight:.semibold)) }
            }
            if let v { ProgressView(value:min(100,max(0,v)),total:100).tint(MosColor.navy) }
            if let points { Text(points).font(.caption).foregroundStyle(MosColor.secondary).frame(maxWidth:.infinity,alignment:.leading) }
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func group(_ group: TechniqueLayout.Group, _ explained: ScoreExplanation) -> some View {
        Card {
            Text(group.category.rawValue).font(.title3.bold())
            ForEach(group.items, id: \.self) { item($0, explained) }
        }
    }
    @ViewBuilder private func item(_ item: TechniqueLayout.Item, _ explained: ScoreExplanation) -> some View {
        switch item {
        case .metric(let metric):
            if let id = run?.persistentModelID {
                NavigationLink(value: Route.metric(id, nil, metric, turn: turn)) { line(metric, explained, "chevron.right") }.accessibilityHint("Opens the chart")
            } else {
                Button { withAnimation(.spring(duration: 0.3)) { open = open == metric ? nil : metric } } label: {
                    line(metric, explained, open == metric ? "chevron.up" : "chevron.down")
                }.accessibilityHint("Shows what the value means")
                if open == metric {
                    Text(metric.definition + (metric.meanValue(explained.turns) == nil ? " " + (reason ?? metric.missing) : ""))
                        .font(.footnote).foregroundStyle(MosColor.secondary)
                }
            }
        case .smoothness: figureItem(item, .smoothness, explained)
        case .heldEdge: figureItem(item, .heldEdge, explained)
        case .peakG: figureItem(item, .peakG, explained)
        case .notMeasured(let name, let why):
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(name).font(.subheadline)
                    Spacer()
                    Text("--").monospacedDigit()
                }
                Text(explained.note(item) + ". " + why).font(.caption).foregroundStyle(MosColor.secondary)
            }.frame(minHeight: 44).accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private func figureItem(_ item: TechniqueLayout.Item, _ figure: TurnFigure, _ explained: ScoreExplanation) -> some View {
        let value = item.value(explained.turns).map(figure.text) ?? "--"
        if let id = run?.persistentModelID {
            NavigationLink(value: Route.figure(id, nil, figure, turn: turn)) { row(figure.title, explained.note(item), value, nil, "chevron.right") }
                .accessibilityHint("Opens the chart")
        } else {
            Button { withAnimation(.spring(duration: 0.3)) { openItem = openItem == item ? nil : item } } label: {
                row(figure.title, explained.note(item), value, nil, openItem == item ? "chevron.up" : "chevron.down")
            }.accessibilityHint("Shows what the value means")
            if openItem == item {
                Text(figure.definition + (value == "--" ? " " + (reason ?? figure.missing) : ""))
                    .font(.footnote).foregroundStyle(MosColor.secondary)
            }
        }
    }
    private func line(_ metric: Metric, _ explained: ScoreExplanation, _ symbol: String) -> some View {
        // Edge angle and turn time are no records, they would reward speed and risk.
        let record = recordMetrics.isEmpty || metric == .angle || metric == .duration ? nil : "Best: " + display(metric,recordMetrics)
        let usual = usual?.usual(metric).map { "Usual: " + metric.text($0.value) }
        let beside = [record, usual].compactMap { $0 }
        return row(metric.label, explained.note(.metric(metric)), display(metric,explained.turns), beside.isEmpty ? nil : beside.joined(separator: "\n"), symbol)
    }
    private func row(_ label: String, _ note: String, _ value: String, _ beside: String?, _ symbol: String) -> some View {
        HStack {
            VStack(alignment:.leading,spacing:2) {
                Text(label).font(.subheadline)
                if !note.isEmpty { Text(note).font(.caption2).foregroundStyle(MosColor.secondary) }
            }
            Spacer()
            VStack(alignment:.trailing) {
                Text(value).monospacedDigit()
                if let beside {
                    Text(beside).multilineTextAlignment(.trailing).font(.caption2).foregroundStyle(MosColor.secondary)
                }
            }
            Image(systemName:symbol).font(.system(size:12,weight:.semibold)).frame(width:14)
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func display(_ metric: Metric,_ turns: [TurnMetrics]) -> String {
        metric.text(metric.meanValue(turns))
    }
}
