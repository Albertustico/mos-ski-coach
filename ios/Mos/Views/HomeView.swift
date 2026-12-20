import Charts
import MosFusion
import MosCoachCore
import MosStore
import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @State private var detail = false
    @State private var crew = false
    @State private var settings = false

    private struct Point: Identifiable { var id: Int; var msi: Int }
    private var points: [Point] {
        let last: [Int] = runs.compactMap { $0.summary.quality?.iq }.prefix(20).reversed()
        return last.enumerated().map { Point(id: $0.offset, msi: $0.element) }
    }

    var body: some View {
        Screen(title: "Dein Profil") {
            RiderProfileCard()
            HStack {
                Value(title:"Skitage",value:String(Set(runs.map { Calendar.current.startOfDay(for:$0.start) }).count))
                Value(title:"Abfahrten",value:String(runs.count))
                Value(title:"Höhenmeter",value:Show.int(runs.reduce(0.0) { $0 + $1.descent }))
            }.padding(16).instrumentCard()
            Button { detail = true } label: { indexCard(points) }.buttonStyle(.plain)
            Button("Crew · Freunde hinzufügen") { crew = true }.buttonStyle(BigButtonStyle())
            CreditedMap(track: model.track, follow: model.active)
                .frame(height: 340)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            if let problem = model.problem ?? (model.usesPhone ? nil : model.sensorProblem) {
                Card { Text(problem).font(MosFont.of(16, .medium)).foregroundStyle(MosColor.warning) }
            }
            coaching
            Button("Einstellungen und Sensoren") { settings = true }.buttonStyle(BigButtonStyle())
        }
        .sheet(isPresented:$crew) { CrewView().padding(.top,16).background(MosColor.background) }
        .sheet(isPresented:$detail) {
            if let run = runs.first(where:{ $0.summary.quality != nil }) {
                IQDetail(title:"Letzte Wertung", quality:run.summary.quality, rows:run.turns.sorted { $0.start < $1.start }.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) })
            } else {
                IQGuide()
            }
        }
        .sheet(isPresented: $settings) { SettingsView() }
    }

    private func indexCard(_ points: [Point]) -> some View {
        Card {
            Text("Ski:IQ").font(MosFont.of(15, .medium)).foregroundStyle(MosColor.secondary)
            if let last = points.last {
                Text("Ski:IQ \(last.msi)").font(MosFont.number(48)).foregroundStyle(MosColor.iceBlue)
                Chart(points) { p in
                    AreaMark(x: .value("Lauf", p.id), y: .value("Ski:IQ", p.msi))
                        .foregroundStyle(LinearGradient(colors: [MosColor.iceBlue.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Lauf", p.id), y: .value("Ski:IQ", p.msi))
                        .foregroundStyle(MosColor.text)
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: 0...160)
                .frame(height: 110)
                Text("Letzte \(points.count) gewertete Läufe, Skala 0 bis 160").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            } else {
                Text("So funktioniert Ski:IQ").font(MosFont.of(26, .bold))
                Text("Er erscheint nach dem ersten Lauf mit den Sensoren am Schuh und mindestens 8 Schwüngen am Stück. Mit dem iPhone in der Tasche gibt es keinen Index.")
                    .font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
            }
        }
    }

    private var coaching: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Dein Fokus").font(MosFont.of(15, .medium))
            Text(model.shownFocus.title).font(MosFont.of(30, .bold))
            Text(model.usesPhone ? "Gleichmäßige Schwünge links und rechts" : "Ziel Kantenwinkel: \(Show.int(model.memory.targets.edge.value))°").font(MosFont.of(15))
        }
        .foregroundStyle(MosColor.background)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(MosColor.coaching, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
