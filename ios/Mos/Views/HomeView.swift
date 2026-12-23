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
    /// Under the finger, nil after lifting it.
    @State private var touch: Int?
    @State private var pick: Int?
    @State private var detail: Run?

    private struct Point: Identifiable { var id: Int; var score: Int; var run: Run }
    private var points: [Point] {
        // one line only compares runs of the same group as the latest scored run
        let group = runs.filter { $0.summary.altoIQ != nil }.max { $0.start < $1.start }?.summary.scoreGroup
        let scored = runs.filter { $0.summary.altoIQ != nil && $0.summary.scoreGroup == group }.sorted { $0.start > $1.start }.prefix(20).reversed()
        return scored.enumerated().compactMap { i, run in run.summary.altoIQ.map { Point(id: i, score: $0, run: run) } }
    }
    private var season: [Run] { runs.filter { SeasonIndex.year(of: $0.start) == SeasonIndex.year(of: Date()) }.counted }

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
            .pageTitle("Score history", root: true)
            .toolbar { Button("Done") { dismiss() } }
            .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
        }
        .sheet(item: $detail) { run in IQDetail(title: "Run \(run.number), \(Show.shortDay(run.start))", quality: run.summary.scoredQuality, rows: RunAnalysis.of(run).rows, run: run) }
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
                .chartXSelection(value: $touch).chartXAxis(.hidden).chartYScale(domain: 0...160)
                .chartYAxis { AxisMarks(position: .leading, values: [0, 40, 80, 120, 160]) { _ in AxisGridLine().foregroundStyle(MosColor.line); AxisValueLabel().font(MosFont.of(10)) } }
                .frame(height: 165).sensoryFeedback(.selection, trigger: pick)
                .onChange(of: touch) { _, now in if let now { pick = min(points.count - 1, max(0, now)) } }
                Text("Last \(points.count) scored runs, scale 0 to 160").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else {
                Text("No scored run yet").font(MosFont.of(18, .medium))
                Text("Your \(ScoreName.title) appears after the first run with both boot sensors.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                OpenSkiButton()
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
    }

    private var totals: some View {
        let year = SeasonIndex.year(of: Date())
        return VStack(alignment: .leading, spacing: 17) {
            Caps(SeasonIndex.name(year), size: 12, color: MosColor.text)
            HStack {
                StatLink(title: "Days", value: String(Set(season.map { Calendar.current.startOfDay(for: $0.start) }).count), route: .season(year, .runs))
                StatLink(title: "Runs", value: String(season.count), route: .season(year, .runs))
                StatLink(title: "Turns", value: Show.turns(season.reduce(0) { $0 + $1.turnCount }), route: .season(year, .turns))
            }
            HStack {
                StatLink(title: "Segments", value: String(season.reduce(0) { $0 + RunAnalysis.of($1).segments.count }), route: .season(year, .segments))
                StatLink(title: "Vertical", value: Show.height(season.reduce(0.0) { $0 + $1.descent }), route: .season(year, .vertical))
                StatLink(title: "Distance", value: Show.distance(season.reduce(0.0) { $0 + $1.distance }), route: .season(year, .distance))
            }
        }.padding(22).instrumentCard()
    }

    @ViewBuilder private var leaders: some View {
        let scored = season.filter { $0.summary.rated && value($0) != nil }
        if !scored.isEmpty {
            RowGroup(title: "Best run by estimated surface") {
                ForEach([false, true], id: \.self) { rough in
                    if let best = scored.filter({ $0.rough == rough }).max(by: { (value($0) ?? 0) < (value($1) ?? 0) }) {
                        Button { detail = best } label: { RowLabel(title: rough ? "Rough" : "Smooth", symbol: rough ? "water.waves" : "minus", value: value(best).map(String.init) ?? "--") }
                    }
                }
            }
        }
    }
    private func value(_ run: Run) -> Int? { run.summary.altoIQ }
}
