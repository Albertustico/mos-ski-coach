import SwiftUI
import MosCoachCore
import MosFusion
import MosStore
import SwiftData

struct RiderWall: View {
    let runs: [Run]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("riderSetup") private var complete = false
    @AppStorage("riderLevel") private var level = 0
    @AppStorage("skiStyle") private var ski = 0
    @AppStorage("bootFlex") private var flex = 100
    @State private var edges = [Double]()
    @State private var edgeRun: PersistentIdentifier?
    private struct Ranked: Identifiable { let id: PersistentIdentifier; let score: Int; let day: Date }
    private var ranking: [Ranked] {
        runs.compactMap { run in
            let s = run.summary
            guard let score = s.altoIQ else { return nil }
            return Ranked(id: run.persistentModelID, score: score, day: run.start)
        }.sorted { $0.score > $1.score }
    }
    var body: some View {
        let ranking = ranking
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
                    link("\(ScoreName.title), best run",ranking.first.map { String($0.score) },ranking.first.map { .run($0.id) })
                    link("Max edge L / R",edges.isEmpty ? nil : edges.map { "\(Int($0.rounded()))°" }.joined(separator:" / "),edgeRun.map { .metric($0,nil,.angle) })
                    LabeledContent("Active Coach streak",value:model.longest > 0 || runs.contains { $0.summary.rated } ? "\(model.longest)" : "--")
                    link("Vertical today",today > 0 ? Show.height(today) : nil,.day(Calendar.current.startOfDay(for:Date())))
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
                } header: { Text("Trophies · \(model.awards.filter(\.unlocked).count) / \(model.awards.count)") }
                footer: { Text("First Chair counts a descent before 9 am. All-Weather counts clean turns on groomed, icy, soft and chopped snow. Surface estimates come from the boot sensors.") }
                Section {
                    let marks = model.milestones.unlocked
                    if marks.isEmpty { Text("No mark yet. The first one is \(ScoreName.title) \(MilestoneLedger.goals[0]) in one style.").foregroundStyle(MosColor.secondary) }
                    ForEach(marks.sorted { $0.goal > $1.goal }) { mark in Label(mark.title,systemImage:"medal.fill") }
                } header: { Text("\(ScoreName.title) marks") }
                footer: { Text("Personal marks, not a rank. A mark needs eight turns in a row in one style and stays once unlocked.") }
                Section("Season badges") {
                    let now = Date()
                    let year = Calendar.current.component(.year,from:now)
                    let startYear = Calendar.current.component(.month,from:now) >= 7 ? year : year-1
                    let start = Calendar.current.date(from:DateComponents(year:startYear,month:7,day:1)) ?? now
                    let season = runs.counted.filter { $0.start >= start }
                    badge("10,000 vertical metres",season.reduce(0.0) { $0 + $1.descent } >= 10000)
                    badge("\(ScoreName.title) Club, 120",season.contains { ($0.summary.altoIQ ?? 0) >= 120 })
                    badge("98 % symmetry",model.symBest >= 98)
                    badge("10 controlled turns in a row, high edge angle",model.angleBest >= 10)
                    badge("30 s Rhythm & Carve",model.bestConsistency > 0)
                }
                Section("Your ten best runs, \(ScoreName.title)") {
                    let top = Array(ranking.prefix(10))
                    if top.isEmpty { Text("No scored run yet. A score needs both boot sensors.").foregroundStyle(MosColor.secondary) }
                    ForEach(top.indices,id:\.self) { i in link("#\(i+1), \(Show.shortDay(top[i].day))",String(top[i].score),.run(top[i].id)) }
                }
            }
            .font(MosFont.of(15)).foregroundStyle(MosColor.text)
            .scrollContentBackground(.hidden).background(MosColor.background)
            .pageTitle("Rider", root: true)
            .toolbar { Button("Save") { complete = true; dismiss() } }
            .navigationDestination(for:Route.self) { RouteScreen(route:$0) }
            .task {
                var left = 0.0, right = 0.0
                for run in runs where run.summary.rated {
                    for row in run.turns {
                        guard let m = try? JSONDecoder().decode(TurnMetrics.self,from:row.metricsData), m.reliable == true else { continue }
                        if m.maxEdge > max(left,right) { edgeRun = run.persistentModelID }
                        left = max(left,m.isRight ? m.maxEdge : m.maxEdgeInside)
                        right = max(right,m.isRight ? m.maxEdgeInside : m.maxEdge)
                    }
                    await Task.yield()
                }
                if max(left,right) > 0 { edges = [left,right] }
            }
        }
    }

    /// Row that opens where the value comes from. Without a value there is nothing to open.
    @ViewBuilder private func link(_ title:String,_ value:String?,_ route:Route?) -> some View {
        if let value, let route { NavigationLink(value:route) { LabeledContent(title,value:value) } }
        else { LabeledContent(title,value:value ?? "--") }
    }

    private func badge(_ title:String,_ won:Bool) -> some View {
        Label(title,systemImage:won ? "medal.fill" : "circle")
    }
}
