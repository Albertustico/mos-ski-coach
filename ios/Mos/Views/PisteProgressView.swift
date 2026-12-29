import MosCoachCore
import MosFusion
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// The rider's own runs as `PisteProgress` reads them, and the answer to a typed question about them.
enum PisteRuns {
    static func id(_ run: Run) -> String {
        StoredRun.runID(run.summaryData)?.uuidString ?? String(run.start.timeIntervalSince1970)
    }

    /// Read run by run beside the screen. nil if the task was cancelled.
    @MainActor static func matches(_ runs: [Run], directory: PisteDirectory, model: AppModel) async -> [PisteProgress.Match]? {
        let snow = Dictionary(runs.map { ($0.persistentModelID, model.dayNote(on: $0.shownStart).snow) }, uniquingKeysWith: { a, _ in a })
        return await RunDigests.map(runs, turns: false) { run -> PisteProgress.Match? in
            let summary = run.summary
            // turns are only read for runs that can count
            return PisteProgress.Match(PisteRunInput(id: id(run), start: run.shownStart, summary: summary,
                                                     turns: summary.altoIQ == nil ? [] : run.turns.map(\.metricsData),
                                                     track: run.phoneRevision == nil ? run.trackData : StoredRun.data(run.track), notedSnow: snow[run.persistentModelID] ?? []), directory: directory)
        }.map { $0.values.compactMap { $0 } }
    }

    @MainActor static func answer(_ question: PisteQuestion, _ text: String, runs: [Run], model: AppModel) async -> String {
        guard let directory = await ResortData.directory() else { return "The piste names could not be read." }
        let matches = await matches(runs, directory: directory, model: model) ?? []
        return question.answer(text, histories: PisteProgress.histories(matches), directory: directory)
    }
}

/// How the rider's scored runs on one piste went, group by group. Looks back only.
struct PisteProgressView: View {
    var directory: PisteDirectory
    var entry: PisteDirectory.Entry
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start) private var runs: [Run]
    @State private var history: PisteHistory?
    @State private var loaded = false
    @State private var season: PisteSeason?
    @State private var metric = PisteMetric.iq

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                Text(entry.title).font(MosFont.of(22, .medium)).multilineTextAlignment(.center).padding(.vertical, 8)
                if let season, !season.runs.isEmpty { seasonCard(season) }
                if let history, !history.groups.isEmpty || !history.excluded.isEmpty {
                    Picker("Value", selection: $metric) {
                        ForEach(PisteMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.menu)
                    ForEach(history.groups, id: \.context) { card($0) }
                    if let text = history.notEnough(metric) { note(text) }
                    else {
                        ForEach(PisteExclusion.allCases, id: \.self) { reason in
                            if let count = history.excluded[reason] { note("Not counted. " + reason.text(count)) }
                        }
                    }
                } else if loaded {
                    if season?.runs.isEmpty != false { note("No recorded run has clearly followed this piste yet.") }
                } else {
                    ProgressView().padding(.top, 40)
                }
                note("Only your own runs whose scored 8 turns lay on this piste from start to end, compared within the same style, snow and score version. All values are estimates from boot motion. This looks back and says nothing about conditions today.")
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        .pageTitle("Your progress")
        .task(id: Revision(runs: RunKey.of(runs), notes: model.dayBook.revision)) {
            guard let matches = await PisteRuns.matches(runs, directory: directory, model: model), !Task.isCancelled else { return }
            history = PisteProgress.histories(matches, only: entry.id)[entry.id]
            season = PisteSeason(matches, piste: entry.id, season: SeasonCalendar.year(of: Date()))
            loaded = true
        }
        .scoreCurtain(.page)
    }

    /// The snow comes from the notes of the day, which can change without a run changing.
    private struct Revision: Equatable { let runs: [RunKey], notes: UUID }

    private func note(_ text: String) -> some View {
        Text(text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }

    private func seasonCard(_ season: PisteSeason) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Caps("This season", size: 10)
            HStack {
                Stat(title: "Best \(ScoreName.title)" + (season.style.map { ", " + $0.title.lowercased() } ?? ""),
                     value: season.best.map(String.init) ?? "--")
                Stat(title: "Runs along it", value: String(season.runs.count))
            }
            ForEach(season.runs) { visit in row(visit.id, visit.start, visit.score) }
        }
        .padding(20).instrumentCard()
    }

    private func card(_ group: PisteGroup) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(group.context.title).font(MosFont.of(15, .medium))
            if let comparison = group.comparison(metric) {
                HStack {
                    Stat(title: "First \(comparison.earlier.runs.count), median", value: String(comparison.earlier.median))
                    Stat(title: "Latest \(comparison.latest.runs.count), median", value: String(comparison.latest.median))
                    Stat(title: "Difference", value: comparison.change > 0 ? "+\(comparison.change)" : String(comparison.change))
                }
                Caps("First runs", size: 10)
                ForEach(comparison.earlier.runs) { row($0.id, $0.start, $0.values[metric]) }
                Caps("Latest runs", size: 10)
                ForEach(comparison.latest.runs) { row($0.id, $0.start, $0.values[metric]) }
            } else {
                note("\(group.count(metric)) of \(PisteGroup.runsNeeded) comparable runs. Not enough data to compare.")
                ForEach(group.samples) { row($0.id, $0.start, $0.values[metric]) }
            }
        }
        .padding(20).instrumentCard()
    }

    @ViewBuilder private func row(_ id: String, _ start: Date, _ value: Int?) -> some View {
        if let run = runs.first(where: { PisteRuns.id($0) == id }) {
            NavigationLink(value: Route.run(run.persistentModelID)) {
                HStack {
                    Text("\(Show.shortDay(start)), \(Show.clock(start))").font(MosFont.of(14))
                    Spacer()
                    Text(value.map(String.init) ?? "--").font(MosFont.of(15, .medium)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

/// First against second half of one segment, by time.
struct SegmentHalvesCard: View {
    var turns: [TurnMetrics]

    var body: some View {
        let halves = SegmentHalves.metrics.compactMap { SegmentHalves(turns, metric: $0) }
        VStack(alignment: .leading, spacing: 10) {
            Caps("First and second half", size: 10)
            if let any = halves.first {
                Text("\(any.firstTurns) turns, then \(any.secondTurns), split by time. Medians.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                ForEach(halves, id: \.metric) { half in
                    HStack {
                        Text(half.metric.label).font(MosFont.of(14))
                        Spacer()
                        Text("\(half.metric.text(half.first)) → \(half.metric.text(half.second))").font(MosFont.of(14, .medium)).monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(half.metric.label), first half \(half.metric.text(half.first)), second half \(half.metric.text(half.second))")
                }
                Text("Boot estimates. This describes what was recorded. It is no score and names no cause.")
                    .font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
            } else {
                Text("Not enough data. Each half needs \(SegmentHalves.turnsPerHalf) turns with a value in one unbroken segment.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20).instrumentCard()
    }
}
