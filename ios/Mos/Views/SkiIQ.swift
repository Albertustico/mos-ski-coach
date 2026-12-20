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
            Circle().stroke(.white.opacity(0.10), lineWidth: 5)
            Circle().trim(from: 0, to: CGFloat(score ?? 0)/160)
                .stroke(MosColor.iceBlue.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90)).shadow(color: MosColor.iceBlue.opacity(0.45),radius: 7)
                .animation(reduced ? nil : .spring(response: 0.42, dampingFraction: 0.87), value: score)
            VStack(spacing: 0) {
                Text(score.map(String.init) ?? "–").font(MosFont.number(size*0.29)).foregroundStyle(MosColor.iceBlue)
                Text("Ski:IQ").font(.system(size:size*0.14, weight:.semibold)).foregroundStyle(.white)
            }
        }.frame(width:size,height:size).padding(4).accessibilityElement(children:.combine)
    }
}

struct IQDetail: View {
    let title: String
    let quality: TurnQuality?
    let rows: [TurnMetrics]
    var single = false
    @Environment(\.dismiss) private var dismiss
    @Query private var runs: [Run]
    @State private var best: [Double] = []
    @State private var high: Int?
    @State private var previous: [Double] = []
    @State private var recordMetrics: [TurnMetrics] = []
    private func scores(_ q: TurnQuality) -> [Double] { [q.balance,q.edging,q.rotary,q.rhythm] }

    var body: some View {
        Screen(title: title) {
            if let m = rows.first, single {
                HStack {
                    Value(title:"Links",value:"\(Show.int(m.isRight ? m.maxEdge : m.maxEdgeInside))°")
                    Value(title:"Rechts",value:"\(Show.int(m.isRight ? m.maxEdgeInside : m.maxEdge))°")
                    Value(title:"Dauer",value:"\(Show.decimal(m.duration)) s")
                }
                Text(m.isRight ? "Rechtskurve · Spitzenwinkel" : "Linkskurve · Spitzenwinkel")
                    .foregroundStyle(MosColor.secondary)
            }
            if let quality {
                Card {
                    HStack(spacing:20) {
                        IQDial(score:quality.iq,size:115)
                        VStack(alignment:.leading,spacing:6) {
                            Text("PRIMARY FOCUS").font(.caption.bold()).tracking(1)
                            Text(Metric.pillars[quality.focusIndex]).font(.title2.bold())
                            Text("Bestwert \(high.map(String.init) ?? "–") / 160").font(.subheadline)
                        }
                    }
                    Text(quality.focusAdvice)
                }.background(MosColor.iceBlue.opacity(0.12), in:RoundedRectangle(cornerRadius:26))
            } else {
                Text("Keine belastbare Ski:IQ-Wertung für diese Messung.")
            }
            ForEach(Metric.groups.indices,id:\.self) { i in
                pillar(i)
            }
            Text("Lokale Schätzung aus Bewegungsdaten. Vergleich je Zeile mit dem persönlichen Ski:IQ-Rekord derselben Art. Druckanteil aus Beschleunigung, Turn Shape aus der Kantenbewegung. Separation misst die relative Drehänderung mit befestigtem Brust-iPhone. Fehlende Messwerte bleiben leer.")
                .font(.footnote).foregroundStyle(MosColor.secondary)
        }.padding(.top,22).background(MosColor.background)
        .safeAreaInset(edge:.bottom) {
            Button("Fertig"){ dismiss() }.buttonStyle(BigButtonStyle(filled:true)).padding()
        }
        .task {
            let decoder = JSONDecoder()
            var maxima = Array(repeating:0.0,count:4)
            var top: Int?
            var winning: [TurnMetrics] = []
            for run in runs where run.summary.phone == nil && run.summary.hasGap != true {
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
    }

    private func pillar(_ i: Int) -> some View {
        let v = quality.map { scores($0)[i] }
        return Card {
            HStack {
                Text(Metric.pillars[i]).font(.title3.bold())
                Spacer()
                if let v {
                    Text("\(Show.int(v)) / 100").font(MosFont.number(16))
                    if best.indices.contains(i) {
                        Text(v >= best[i] ? "★" : "↓ \(Show.int(best[i]-v))").font(.caption)
                    }
                }
            }
            ProgressView(value: v ?? 0,total:100).tint(MosColor.iceBlue)
            ForEach(Metric.groups[i],id:\.self) { metric in
                HStack {
                    Text(metric.rawValue).font(.subheadline)
                    Spacer()
                    VStack(alignment:.trailing) {
                        Text(display(metric,rows)).monospacedDigit()
                        if !recordMetrics.isEmpty {
                            Text("Rekord · "+display(metric,recordMetrics)).font(.caption2).foregroundStyle(MosColor.secondary)
                        }
                    }
                }.frame(minHeight:40)
            }
        }
    }
    private func display(_ metric: Metric,_ turns: [TurnMetrics]) -> String {
        guard let x = metric.meanValue(turns) else { return "–" }
        return (metric == .transition ? Show.int(x) : Show.decimal(x))+" "+metric.unit
    }
}
