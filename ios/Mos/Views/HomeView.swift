import Charts
import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Score history with the season totals.
struct HomeView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @State private var pick: Int?
    @State private var detail: Run?

    private struct Point: Identifiable { var id: Int; var score: Int; var run: Run }
    private var points: [Point] {
        let scored = runs.filter { $0.summary.hasGap != true && $0.summary.phone == nil && $0.summary.quality != nil }.prefix(20).reversed()
        return scored.enumerated().compactMap { i, run in run.summary.quality.map { Point(id: i, score: $0.iq, run: run) } }
    }
    private var season: [Run] { runs.filter { SeasonIndex.year(of: $0.start) == SeasonIndex.year(of: Date()) } }

    var body: some View {
        let points = points
        NavigationStack {
            ScrollView {
                VStack(spacing: 15) {
                    history(points)
                    totals
                    leaders
                    NavigationLink { LessonPage() } label: { RowLabel(title: "How \(ScoreName.title) works", symbol: "questionmark.circle").instrumentCard() }
                }.padding(14).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .background(MosColor.background).foregroundStyle(MosColor.text).buttonStyle(.plain)
            .navigationTitle("Score history").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .sheet(item: $detail) { run in IQDetail(title: "Run \(run.number), \(Show.shortDay(run.start))", quality: run.summary.quality, rows: RunAnalysis.of(run).rows) }
    }

    private func history(_ points: [Point]) -> some View {
        let chosen = pick.flatMap { i in points.first { $0.id == i } } ?? points.last
        return VStack(alignment: .leading, spacing: 17) {
            if let chosen {
                HStack {
                    ScoreText(score: chosen.score, size: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Run \(chosen.run.number)").font(MosFont.of(15, .medium))
                        Text("\(Show.shortDay(chosen.run.start)), \(Show.clock(chosen.run.start))").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    }.padding(.leading, 12)
                    Spacer()
                    Button { detail = chosen.run } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }.accessibilityLabel("Open score details")
                }
                Chart(points) { p in
                    LineMark(x: .value("Run", p.id), y: .value(ScoreName.title, p.score)).foregroundStyle(MosColor.teal).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    PointMark(x: .value("Run", p.id), y: .value(ScoreName.title, p.score))
                        .foregroundStyle(p.id == chosen.id ? MosColor.navy : MosColor.teal).symbolSize(p.id == chosen.id ? 110 : 42)
                }
                .chartXSelection(value: $pick).chartXAxis(.hidden).chartYScale(domain: 0...160)
                .chartYAxis { AxisMarks(position: .leading, values: [0, 40, 80, 120, 160]) { _ in AxisGridLine().foregroundStyle(MosColor.line); AxisValueLabel().font(MosFont.of(10)) } }
                .frame(height: 165).sensoryFeedback(.selection, trigger: pick)
                Text("Last \(points.count) scored runs, scale 0 to 160").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else {
                Text("No scored run yet").font(MosFont.of(18, .medium))
                Text("Your \(ScoreName.title) appears after the first run with both boot sensors.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 17) {
            Caps(SeasonIndex.name(SeasonIndex.year(of: Date())), size: 12, color: MosColor.text)
            HStack {
                Stat(title: "Days", value: String(Set(season.map { Calendar.current.startOfDay(for: $0.start) }).count))
                Stat(title: "Runs", value: String(season.count))
                Stat(title: "Turns", value: Show.grouped(Double(season.reduce(0) { $0 + $1.turnCount })))
            }
            HStack {
                Stat(title: "Segments", value: String(season.reduce(0) { $0 + RunAnalysis.of($1).segments.count }))
                Stat(title: "Vertical", value: Show.grouped(season.reduce(0.0) { $0 + $1.descent }) + " m")
                Stat(title: "Distance", value: Show.km(season.reduce(0.0) { $0 + $1.distance }))
            }
        }.padding(22).instrumentCard()
    }

    @ViewBuilder private var leaders: some View {
        let scored = season.filter { $0.summary.phone == nil && $0.summary.hasGap != true && value($0) != nil }
        if !scored.isEmpty {
            RowGroup(title: "Best by estimated surface") {
                ForEach([false, true], id: \.self) { rough in
                    if let best = scored.filter({ $0.rough == rough }).max(by: { (value($0) ?? 0) < (value($1) ?? 0) }) {
                        Button { detail = best } label: { RowLabel(title: rough ? "Rough" : "Smooth", symbol: rough ? "water.waves" : "minus", value: value(best).map(String.init) ?? "--") }
                    }
                }
            }
        }
    }
    private func value(_ run: Run) -> Int? { run.summary.moIQ ?? run.summary.quality?.iq }
}
