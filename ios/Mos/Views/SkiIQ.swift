import SwiftUI
import SwiftData
import MosFusion
import MosStore
import MosCoachCore

struct IQDial: View {
    let score: Int?
    var size: CGFloat = 94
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
                Text(ScoreName.title).font(MosFont.of(size*0.115)).foregroundStyle(MosColor.secondary)
            }
        }.frame(width:size,height:size).padding(4).accessibilityElement(children:.combine)
    }
}

struct IQDetail: View {
    let title: String
    let quality: TurnQuality?
    let rows: [TurnMetrics]
    var single = false
    /// Saved run behind the values. Each line opens its chart then. Without it a line shows what the value means.
    var run: Run? = nil
    var turn: Int? = nil
    /// Why there is no score.
    var reason: String? = nil
    @State private var open: Metric?
    @Environment(\.dismiss) private var dismiss
    @Query private var runs: [Run]
    @State private var best: [Double] = []
    @State private var high: Int?
    @State private var recordMetrics: [TurnMetrics] = []
    private static let advice = ["Stay centred over your feet and keep your shins in contact with the boot.", "Build your edge angle earlier and more evenly.",
                                 "Keep both skis parallel when you change direction.", "Make the next turns the same length."]
    private func scores(_ q: TurnQuality) -> [Double] { [q.balance,q.edging,q.rotary,q.rhythm] }

    var body: some View {
        NavigationStack {
            content.toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .task { await compare() }
    }

    private var content: some View {
        Screen(title: title) {
            if let m = rows.first, single {
                HStack {
                    Value(title:"Left boot",value:m.reliable == true ? "\(Show.int(m.isRight ? m.maxEdge : m.maxEdgeInside))°" : "--")
                    Value(title:"Right boot",value:m.reliable == true ? "\(Show.int(m.isRight ? m.maxEdgeInside : m.maxEdge))°" : "--")
                    Value(title:"Duration",value:"\(Show.decimal(m.duration)) s")
                }
                Text(m.isRight ? "Right turn, peak angles" : "Left turn, peak angles")
                    .foregroundStyle(MosColor.secondary)
            }
            if let quality {
                Card {
                    HStack(spacing:20) {
                        IQDial(score:quality.iq,size:115)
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
                    Text(reason ?? "There is no reliable \(ScoreName.title) for this measurement.")
                }
            }
            ForEach(Metric.groups.indices,id:\.self) { i in
                pillar(i)
            }
            Text("Local estimate from motion data. Each line is compared with your best measurement of the same kind. Load share comes from acceleration, turn shape from edge movement. Separation needs the iPhone fixed to your chest. Missing values show --.")
                .font(.footnote).foregroundStyle(MosColor.secondary)
        }.padding(.top,22).background(MosColor.background)
        .safeAreaInset(edge:.bottom) {
            Button("Done"){ dismiss() }.buttonStyle(BigButtonStyle(filled:true)).padding()
        }
    }

    /// Best values of all rated runs. Not needed if nothing can be compared with them.
    private func compare() async {
        guard quality != nil else { return }
        let decoder = JSONDecoder()
        var maxima = Array(repeating:0.0,count:4)
        var top: Int?
        var winning: [TurnMetrics] = []
        for run in runs where run.summary.rated {
            if single {
                for r in run.turns {
                    guard let t = try? decoder.decode(TurnMetrics.self,from:r.metricsData),
                          t.reliable == true, let q = t.quality else { continue }
                    maxima = zip(maxima,scores(q)).map { max($0.0,$0.1) }
                    if q.iq > (top ?? -1) { top=q.iq; winning=[t] }
                }
            } else if let q = run.summary.quality {
                maxima = zip(maxima,scores(q)).map { max($0.0,$0.1) }
                if q.iq > (top ?? -1) {
                    top=q.iq
                    winning=run.turns.compactMap { try? decoder.decode(TurnMetrics.self,from:$0.metricsData) }
                }
            }
            await Task.yield()
            if Task.isCancelled { return }
        }
        high=top; best=top == nil ? [] : maxima; recordMetrics=winning
    }

    private func pillar(_ i: Int) -> some View {
        let v = quality.map { scores($0)[i] }
        return Card {
            if let id = run?.persistentModelID {
                NavigationLink(value: Route.figure(id, nil, .pillar(i), turn: turn)) { head(i, v, arrow: true) }.accessibilityHint("Opens the chart")
            } else { head(i, v, arrow: false) }
            ForEach(Metric.groups[i],id:\.self) { metric in
                if let id = run?.persistentModelID {
                    NavigationLink(value: Route.metric(id, nil, metric, turn: turn)) { line(metric, "chevron.right") }.accessibilityHint("Opens the chart")
                } else {
                    Button { withAnimation(.spring(duration: 0.3)) { open = open == metric ? nil : metric } } label: {
                        line(metric, open == metric ? "chevron.up" : "chevron.down")
                    }.accessibilityHint("Shows what the value means")
                    if open == metric {
                        Text(metric.definition + (metric.meanValue(rows) == nil ? " " + (reason ?? metric.missing) : ""))
                            .font(.footnote).foregroundStyle(MosColor.secondary)
                    }
                }
            }
        }
    }
    /// Without a value there is no bar, because an empty one looks like 0.
    private func head(_ i: Int, _ v: Double?, arrow: Bool) -> some View {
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
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func line(_ metric: Metric,_ symbol: String) -> some View {
        HStack {
            Text(metric.label).font(.subheadline)
            Spacer()
            VStack(alignment:.trailing) {
                Text(display(metric,rows)).monospacedDigit()
                if !recordMetrics.isEmpty {
                    Text("Best: "+display(metric,recordMetrics)).font(.caption2).foregroundStyle(MosColor.secondary)
                }
            }
            Image(systemName:symbol).font(.system(size:12,weight:.semibold)).frame(width:14)
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func display(_ metric: Metric,_ turns: [TurnMetrics]) -> String {
        metric.text(metric.meanValue(turns))
    }
}
