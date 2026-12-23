import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Best runs of the season by snow, once as the rider noted it and once as estimated. Only runs scored in the same way
/// and with the same kind of turn as the latest one are compared.
struct SnowBestCard: View {
    @Environment(AppModel.self) private var model
    let runs: [Run]

    var body: some View {
        let scored = runs.counted.filter { $0.summary.altoIQ != nil }
        let latest = scored.max { $0.start < $1.start }?.summary
        let items: [SnowBest.Run<PersistentIdentifier>] = scored.filter { $0.summary.scoreGroup == latest?.scoreGroup }.compactMap { run in
            guard let score = run.summary.altoIQ else { return nil }
            let labels = RunAnalysis.of(run).rows.filter { $0.reliable == true }.compactMap { $0.prediction?.terrainLabel }
            return SnowBest.Run(score: score, noted: model.dayNote(on: run.start).snow, estimated: SnowBest.estimate(labels), key: run.persistentModelID)
        }
        let noted = SnowBest.noted(items), estimated = SnowBest.estimated(items)
        VStack(alignment: .leading, spacing: 12) {
            Caps("Best by snow", size: 12, color: MosColor.text)
            if let style = latest?.score?.style {
                Text("\(ScoreName.title), \(style.title.lowercased())").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
            if noted.isEmpty && estimated.isEmpty {
                Text("No scored run with a known snow yet. Note the snow on a ski day.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            }
            if !noted.isEmpty {
                Text("As you saw it").font(MosFont.of(13, .medium))
                ForEach(noted, id: \.snow) { row($0.snow.title, $0.score, $0.key) }
            }
            if !estimated.isEmpty {
                Text("Estimated by Alto, days without your note").font(MosFont.of(13, .medium))
                ForEach(estimated, id: \.snow) { row($0.snow, $0.score, $0.key) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
    }

    private func row(_ snow: String, _ score: Int, _ id: PersistentIdentifier) -> some View {
        NavigationLink(value: Route.run(id)) {
            HStack {
                Text(snow).font(MosFont.of(14))
                Spacer()
                ScoreText(score: score, size: 18)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
