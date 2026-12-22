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
        runs.compactMap { $0.summary.moIQ ?? $0.summary.quality?.iq }.sorted(by:>)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Fahrerprofil") {
                    Picker("Können",selection:$level) {
                        Text("Einstieg").tag(-2)
                        Text("Fortgeschritten").tag(0)
                        Text("Experte").tag(2)
                    }
                    Picker("Ski",selection:$ski) {
                        Text("All Mountain").tag(0)
                        Text("Carving").tag(1)
                        Text("Freeride").tag(-1)
                    }
                    Stepper("Boot-Flex \(flex)",value:$flex,in:40...170,step:5)
                }
                Section("Personal Bests") {
                    let today = runs.filter { Calendar.current.isDateInToday($0.start) }.reduce(0.0) { $0 + $1.descent }
                    LabeledContent("Ski:IQ",value:ranking.first.map(String.init) ?? "–")
                    LabeledContent("Max Edge L / R",value:edges.isEmpty ? "–" : edges.map { "\(Int($0.rounded()))°" }.joined(separator:" / "))
                    LabeledContent("Active Coach",value:"\(model.longest)")
                    LabeledContent("Heute",value:"\(Int(today)) m")
                }
                Section {
                    ForEach(model.awards) { award in
                        VStack(alignment:.leading,spacing:6) {
                            Label(award.name,systemImage:award.unlocked ? "medal.fill" : "lock")
                                .foregroundStyle(award.unlocked ? Color.mint : Color.secondary)
                            ProgressView(value:award.progress).tint(.mint)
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
                    let season = runs.filter { $0.start >= start }
                    badge("10 000 Höhenmeter",season.reduce(0.0) { $0 + $1.descent } >= 10000)
                    badge("Ski:IQ Club · 120",season.contains { ($0.summary.moIQ ?? $0.summary.quality?.iq ?? 0) >= 120 })
                    badge("98 % Symmetrie",model.symBest >= 98)
                    badge("10 High-Angle Turns",model.angleBest >= 10)
                    badge("30s Rhythm & Carve",model.bestConsistency > 0)
                }
                Section("Ski:IQ · lokale Bestenliste") {
                    let top = Array(ranking.prefix(10))
                    ForEach(top.indices,id:\.self) { i in LabeledContent("#\(i+1)",value:String(top[i])) }
                }
            }
            .navigationTitle("Rider")
            .toolbar { Button("Speichern") { complete = true; dismiss() } }
            .task {
                var left = 0.0, right = 0.0
                for run in runs {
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
