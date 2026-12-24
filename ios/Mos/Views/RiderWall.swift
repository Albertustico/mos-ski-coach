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
    private struct Ranked: Identifiable { let id: PersistentIdentifier; let score: Int; let day: Date }
    /// Only runs scored like the most recent one: same style, same way of computing it.
    private var ranking: [Ranked] {
        let group = runs.filter { $0.summary.altoIQ != nil }.max { $0.start < $1.start }?.summary.scoreGroup
        return runs.compactMap { run in
            let s = run.summary
            guard let score = s.altoIQ, s.scoreGroup == group else { return nil }
            return Ranked(id: run.persistentModelID, score: score, day: run.shownStart)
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
                Section("Personal bests, all seasons") {
                    let evenest = runs.filter { $0.turnCount >= 8 && $0.summary.rated }.max { $0.summary.edgeSimilarity < $1.summary.edgeSimilarity }
                    let today = runs.counted.filter { Calendar.current.isDateInToday($0.shownStart) }.reduce(0.0) { $0 + $1.descent }
                    link("\(ScoreName.title), best run",ranking.first.map { String($0.score) },ranking.first.map { .run($0.id) })
                    link("Edge similarity, best run",evenest.map { Show.int($0.summary.edgeSimilarity) + " %" },evenest.map { .metric($0.persistentModelID,nil,.similarity) })
                    LabeledContent("Active Coach streak",value:model.longest > 0 || runs.contains { $0.summary.rated } ? "\(model.longest)" : "--")
                    if model.symBest > 0 { LabeledContent("Symmetry of one turn",value:"\(model.symBest) %") }
                    if model.evenBest > 0 { LabeledContent("Controlled turns in a row",value:"\(model.evenBest)") }
                    if model.bestConsistency > 0 { LabeledContent("30 s Rhythm & Carve",value:"\(model.bestConsistency) %") }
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
                Section {
                    let season = SeasonIndex.year(of: Date())
                    ForEach(SeasonBadge.allCases,id:\.self) { badge in row(badge,day:model.badges.day(badge,season:season)) }
                    ForEach(model.badges.earlier(than:season),id:\.self) { year in
                        LabeledContent(SeasonIndex.name(year),value:"\(model.badges.count(season:year)) of \(SeasonBadge.allCases.count)")
                    }
                } header: { Text("Season badges · \(SeasonIndex.name(SeasonIndex.year(of: Date())))") }
                footer: { Text("Every season begins without badges. Those of earlier seasons stay.") }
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
        }
        .scoreCurtain(.sheet)
    }

    /// Row that opens where the value comes from. Without a value there is nothing to open.
    @ViewBuilder private func link(_ title:String,_ value:String?,_ route:Route?) -> some View {
        if let value, let route { NavigationLink(value:route) { LabeledContent(title,value:value) } }
        else { LabeledContent(title,value:value ?? "--") }
    }

    private func row(_ badge:SeasonBadge,day:Date?) -> some View {
        let earned:String? = day.map { Show.shortDay($0) }
        let symbol = day == nil ? "circle" : "medal.fill"
        let state = earned.map { "earned on " + $0 } ?? "not earned this season"
        return LabeledContent { Text(earned ?? "") } label: { Label(badge.title,systemImage:symbol) }
            .accessibilityElement(children:.ignore)
            .accessibilityLabel("\(badge.title), \(state)")
    }
}
