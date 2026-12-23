import SwiftUI
import MosCoachCore
import MosFusion
import MosStore

struct RiderWall: View {
    let runs: [Run]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("riderSetup") private var complete = false
    @AppStorage("riderLevel") private var level = 0
    @AppStorage("skiStyle") private var ski = 0
    @AppStorage("bootFlex") private var flex = 100
    @State private var edges = [Double]()
    private var ranking: [Int] {
        runs.map(\.summary).filter { $0.rated }.compactMap { $0.moIQ ?? $0.quality?.iq }.sorted(by:>)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Rider data") {
                    Picker("Ability",selection:$level) {
                        Text("Beginner").tag(-2)
                        Text("Intermediate").tag(0)
                        Text("Expert").tag(2)
                    }
                    Picker("Ski",selection:$ski) {
                        Text("All Mountain").tag(0)
                        Text("Carving").tag(1)
                        Text("Freeride").tag(-1)
                    }
                    Stepper("Boot flex \(flex)",value:$flex,in:40...170,step:5)
                }
                Section("Personal bests") {
                    let today = runs.counted.filter { Calendar.current.isDateInToday($0.start) }.reduce(0.0) { $0 + $1.descent }
                    LabeledContent(ScoreName.title,value:ranking.first.map(String.init) ?? "--")
                    LabeledContent("Max edge L / R",value:edges.isEmpty ? "--" : edges.map { "\(Int($0.rounded()))°" }.joined(separator:" / "))
                    LabeledContent("Active Coach streak",value:model.longest > 0 || runs.contains { $0.summary.rated } ? "\(model.longest)" : "--")
                    LabeledContent("Vertical today",value:Show.height(today))
                }
                Section {
                    ForEach(model.awards) { award in
                        VStack(alignment:.leading,spacing:6) {
                            Label(award.title,systemImage:award.unlocked ? "medal.fill" : "lock")
                                .foregroundStyle(award.unlocked ? MosColor.deepTeal : MosColor.secondary)
                            ProgressView(value:award.progress).tint(MosColor.teal)
                            Text("\(award.value) / \(award.goal)").font(.caption.monospacedDigit())
                        }.padding(.vertical,4)
                    }
                } header: { Text("Trophies · \(model.awards.filter(\.unlocked).count) / 19") }
                footer: { Text("First Chair counts a descent before 9 am. All-Weather counts clean turns on groomed, icy, soft and chopped snow. Surface estimates come from the boot sensors.") }
                Section("Season badges") {
                    let now = Date()
                    let year = Calendar.current.component(.year,from:now)
                    let startYear = Calendar.current.component(.month,from:now) >= 7 ? year : year-1
                    let start = Calendar.current.date(from:DateComponents(year:startYear,month:7,day:1)) ?? now
                    let season = runs.counted.filter { $0.start >= start }
                    badge("10,000 vertical metres",season.reduce(0.0) { $0 + $1.descent } >= 10000)
                    badge("\(ScoreName.title) Club, 120",season.contains { $0.summary.rated && ($0.summary.moIQ ?? $0.summary.quality?.iq ?? 0) >= 120 })
                    badge("98 % symmetry",model.symBest >= 98)
                    badge("10 controlled turns in a row, high edge angle",model.angleBest >= 10)
                    badge("30 s Rhythm & Carve",model.bestConsistency > 0)
                }
                Section("Your ten best runs, \(ScoreName.title)") {
                    let top = Array(ranking.prefix(10))
                    ForEach(top.indices,id:\.self) { i in LabeledContent("#\(i+1)",value:String(top[i])) }
                }
            }
            .font(MosFont.of(15)).foregroundStyle(MosColor.text)
            .scrollContentBackground(.hidden).background(MosColor.background)
            .navigationTitle("Rider").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Save") { complete = true; dismiss() } }
            .task {
                var left = 0.0, right = 0.0
                for run in runs where run.summary.rated {
                    for row in run.turns {
                        guard let m = try? JSONDecoder().decode(TurnMetrics.self,from:row.metricsData), m.reliable == true else { continue }
                        left = max(left,m.isRight ? m.maxEdge : m.maxEdgeInside)
                        right = max(right,m.isRight ? m.maxEdgeInside : m.maxEdge)
                    }
                    await Task.yield()
                }
                if max(left,right) > 0 { edges = [left,right] }
            }
        }
    }

    private func badge(_ title:String,_ won:Bool) -> some View {
        Label(title,systemImage:won ? "medal.fill" : "circle")
    }
}
