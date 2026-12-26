import MosCoachCore
import MosFusion
import MosMap
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// What the resort pages show: the bundled piste names and the rider's own runs matched against them.
struct ResortData: Sendable {
    var directory: PisteDirectory
    var progress: [Int: PisteDirectory.Progress] = [:]
    var nearest: (area: Int, distance: Double)?
    /// Day of the last recorded position.
    var lastSeen: Date?
    /// How many runs went along each piste, over all seasons. Rejected, damaged and interrupted runs are not counted.
    var times: [Int: Int] = [:]
    /// Best Alto:IQ of this season per area, and the style it was scored in.
    var best: [Int: (score: Int, style: TurnStyle?)] = [:]

    /// One run without its track.
    private struct Seen: Sendable {
        var start: Date
        /// See `Run.shownStart`.
        var shownStart: Date
        var descent: Double
        var last: TrackPoint?
        /// nil if the run does not count.
        var visit: PisteDirectory.Visit?
        var summary: RunSummary
    }

    static func directory() async -> PisteDirectory? {
        await Task.detached(priority: .userInitiated) {
            (MapPack.file("ski_index_at.json", in: MapStyleLoader.downloads) ?? Bundle.main.resourceURL?.appendingPathComponent("Maps/ski_index_at.json")).flatMap { try? Data(contentsOf: $0) }.flatMap { try? PisteDirectory(json: $0) }
        }.value
    }

    /// nil if the task was cancelled.
    @MainActor static func load(_ runs: [Run], directory: PisteDirectory) async -> ResortData? {
        guard let seen = await RunDigests.map(runs, turns: false, { run -> Seen in
            let track = StoredRun.track(run.trackData) ?? [], summary = run.summary
            return Seen(start: run.start, shownStart: run.shownStart, descent: run.descent, last: track.last(where: \.hasPosition),
                        visit: summary.countsInTotals ? directory.visit(track) : nil, summary: summary)
        }) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            var data = ResortData(directory: directory)
            let ordered = seen.values.sorted { $0.start < $1.start }, last = ordered.last { $0.last != nil }
            data.lastSeen = last?.shownStart
            data.progress = PisteDirectory.progress(ordered.compactMap { run in run.visit.map { (run.shownStart, run.descent, $0) } })
            let whole = ordered.filter { $0.summary.damaged != true && $0.summary.interrupted != true }
            data.times = whole.compactMap(\.visit).flatMap(\.pistes).reduce(into: [:]) { $0[$1, default: 0] += 1 }
            let season = SeasonCalendar.year(of: Date())
            let scored = whole.filter { $0.summary.phone == nil && $0.summary.altoIQ != nil && SeasonCalendar.year(of: $0.shownStart) == season }
            for (area, runs) in Dictionary(grouping: scored.filter { $0.visit?.area != nil }, by: { $0.visit?.area ?? 0 }) {
                let summaries = runs.map(\.summary)        // still in order of time
                if let score = summaries.comparableScores.max() { data.best[area] = (score, summaries.last?.score?.style) }
            }
            data.nearest = last?.last.flatMap { directory.nearestArea(lat: $0.lat, lon: $0.lon) }
            return data
        }.value
    }
}

/// A resort page as a value on the path of More. A run opened from the progress of a piste then lands on top of these
/// pages; a link with its view built in would be thrown off the stack by that, and Back would skip it.
struct ResortPage: Hashable {
    enum Target { case area(Int), map(PisteDirectory.Entry), progress(PisteDirectory.Entry) }
    var data: ResortData
    var target: Target

    private var key: String {
        switch target {
        case .area(let area): "area \(area)"
        case .map(let entry): "map \(entry.id)"
        case .progress(let entry): "progress \(entry.id)"
        }
    }
    static func == (a: ResortPage, b: ResortPage) -> Bool { a.key == b.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

struct ResortScreen: View {
    let page: ResortPage
    var body: some View {
        switch page.target {
        case .area(let area): AreaView(data: page.data, area: area)
        case .map(let entry): PisteMapView(data: page.data, entry: entry)
        case .progress(let entry): PisteProgressView(directory: page.data.directory, entry: entry)
        }
    }
}

private enum PisteLook {
    static func color(_ kind: String?) -> Color {
        switch kind {
        case "novice": return Color(hex: 0x6CB4FF)
        case "easy": return Color(hex: 0x2E7DFF)
        case "intermediate": return Color(hex: 0xFF3B30)
        case "advanced", "expert", "freeride", "extreme": return Color(hex: 0x111111)
        default: return MosColor.grey
        }
    }

    /// "Intermediate", "Chair lift". Empty if the map data says nothing.
    static func label(_ entry: PisteDirectory.Entry) -> String {
        entry.kinds.filter { $0 != "unknown" }
            .map { $0.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized }
            .joined(separator: ", ")
    }
}

private struct PisteRow: View {
    var entry: PisteDirectory.Entry
    var area = ""
    var ridden = false
    /// Runs that went along it.
    var times: Int?
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if entry.isLift {
                    Image(systemName: "cablecar").font(.system(size: 14))
                } else {
                    Circle().fill(PisteLook.color(entry.kinds.first)).frame(width: 12, height: 12)
                }
            }.frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
                Text([PisteLook.label(entry), Show.km(entry.length), area, times.map { $0 == 1 ? "1 run" : "\($0) runs" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
            Spacer(minLength: 6)
            if ridden { Image(systemName: "checkmark").foregroundStyle(MosColor.iceBlue).accessibilityLabel("Skied") }
        }
        .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 56)
        .accessibilityElement(children: .combine)
    }
}

private struct AreaRow: View {
    var name: String
    var detail = ""
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(MosColor.text)
        .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 60).contentShape(Rectangle())
    }
}

private struct MapDataCredit: View {
    var body: some View {
        Text("Austria only. © OpenStreetMap contributors, OpenSkiData (ODbL). Names missing in the map data stay empty.")
            .font(MosFont.of(11)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

private func riddenText(_ ridden: Int, of total: Int) -> String {
    total == 0 ? "No named pistes" : "\(ridden) of \(total) pistes"
}

struct ResortsView: View {
    @Query private var runs: [Run]
    @State private var data: ResortData?
    @State private var failed = false
    @State private var query = ""

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if let data {
                    TextField("Search pistes, lifts, areas", text: $query)
                        .font(MosFont.of(15)).autocorrectionDisabled()
                        .padding(.horizontal, 20).frame(minHeight: 52).instrumentCard(26)
                    if query.trimmingCharacters(in: .whitespaces).isEmpty { overview(data) } else { results(data) }
                    MapDataCredit()
                } else if failed {
                    Text("The piste names could not be read.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                } else {
                    ProgressView().padding(.top, 40)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        .pageTitle("Resorts")
        .task(id: RunKey.of(runs)) {
            var names = data?.directory
            if names == nil { names = await ResortData.directory() }
            guard let names else { failed = true; return }
            if let loaded = await ResortData.load(runs, directory: names) { data = loaded }
        }
    }

    @ViewBuilder private func overview(_ data: ResortData) -> some View {
        let directory = data.directory
        if let near = data.nearest, let seen = data.lastSeen {
            section("Nearest to your last position") {
                link(data, near.area, "\(near.distance < 100 ? "You were there" : Show.km(near.distance) + " away") · \(Show.shortDay(seen))")
            }
        } else {
            Text("No recorded position yet. The nearest resort shows here after your first run with GPS.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(20).instrumentCard()
        }
        let visited = data.progress.keys.sorted { data.progress[$0]?.lastDay ?? .distantPast > data.progress[$1]?.lastDay ?? .distantPast }
        if !visited.isEmpty {
            section("Your resorts") {
                ForEach(visited, id: \.self) { area in
                    let p = data.progress[area] ?? .init()
                    link(data, area, "\(p.days == 1 ? "1 day" : "\(p.days) days") · \(p.runs == 1 ? "1 run" : "\(p.runs) runs") · \(riddenText(p.ridden.count, of: directory.pisteCount(area: area)))")
                }
            }
        }
        Caps("All resorts").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
        ForEach(directory.areas.indices.sorted { directory.areas[$0].name.localizedStandardCompare(directory.areas[$1].name) == .orderedAscending }, id: \.self) { area in
            link(data, area, directory.pisteCount(area: area) == 0 ? "No named pistes assigned" : "").instrumentCard(26)
        }
    }

    @ViewBuilder private func results(_ data: ResortData) -> some View {
        let hits = data.directory.search(query, limit: 80), areas = data.directory.searchAreas(query)
        if hits.isEmpty && areas.isEmpty {
            Text("Nothing found.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }
        ForEach(areas, id: \.self) { area in
            link(data, area, data.directory.pisteCount(area: area) == 0 ? "No named pistes assigned" : "").instrumentCard(26)
        }
        ForEach(hits) { entry in
            let ridden = entry.area.map { data.progress[$0]?.ridden.contains(entry.id) == true } ?? false
            let row = PisteRow(entry: entry, area: entry.area.map { data.directory.areas[$0].name } ?? "", ridden: ridden)
            NavigationLink(value: ResortPage(data: data, target: .map(entry))) { row.instrumentCard(26) }
        }
        if hits.count == 80 { Text("More matches. Type more to narrow them down.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Caps(title).padding(.leading, 20)
            VStack(spacing: 0) { content() }.instrumentCard()
        }
    }

    private func link(_ data: ResortData, _ area: Int, _ detail: String = "") -> some View {
        NavigationLink(value: ResortPage(data: data, target: .area(area))) { AreaRow(name: data.directory.areas[area].name, detail: detail) }
    }
}

struct AreaView: View {
    var data: ResortData
    var area: Int
    @State private var lifts = false

    var body: some View {
        let progress = data.progress[area]
        let entries = data.directory.search("", area: area, lifts: lifts)
        ScrollView {
            LazyVStack(spacing: 12) {
                Text(data.directory.areas[area].name).font(MosFont.of(22, .medium)).multilineTextAlignment(.center).padding(.vertical, 8)
                VStack(spacing: 14) {
                    HStack {
                        Stat(title: "Days", value: progress.map { String($0.days) } ?? "--")
                        Stat(title: "Runs", value: progress.map { String($0.runs) } ?? "--")
                    }
                    let best = data.best[area]
                    Stat(title: "Season best \(ScoreName.title)" + (best?.style.map { ", " + $0.title.lowercased() } ?? ""),
                         value: best.map { String($0.score) } ?? "--")
                    HStack {
                        Stat(title: "Vertical", value: Show.height(progress?.descent ?? 0))
                        Stat(title: "Named pistes skied", value: progress.map { "\($0.ridden.count) of \(data.directory.pisteCount(area: area))" } ?? "--")
                    }
                }.padding(22).instrumentCard()
                Text("A piste is ticked when a recorded run followed it for a good stretch. Where pistes run too close to tell apart, it stays open.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
                Picker("Show", selection: $lifts) {
                    Text("Pistes").tag(false)
                    Text("Lifts").tag(true)
                }.pickerStyle(.segmented)
                if entries.isEmpty {
                    Text(lifts ? "No lift can be clearly assigned to this area." : "No named piste can be clearly assigned to this area. Search finds pistes by name.")
                        .font(MosFont.of(13)).foregroundStyle(MosColor.secondary).padding(.top, 8)
                }
                ForEach(entries) { entry in
                    NavigationLink(value: ResortPage(data: data, target: .map(entry))) {
                        PisteRow(entry: entry, ridden: progress?.ridden.contains(entry.id) == true,
                                 times: lifts ? nil : data.times[entry.id]).instrumentCard(26)
                    }.foregroundStyle(MosColor.text)
                }
                MapDataCredit()
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        .pageTitle("")
    }
}

/// One piste or lift, centred and highlighted on the offline map.
struct PisteMapView: View {
    var data: ResortData
    var entry: PisteDirectory.Entry
    @Environment(AppModel.self) private var model

    var body: some View {
        let directory = data.directory
        return MosMapView(styleVersion: model.maps.version).dayStyle(true).fullPistes().highlight(directory.shape(of: entry.id))
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                VStack(spacing: 6) {
                    if !entry.isLift && entry.isNamed {
                        NavigationLink(value: ResortPage(data: data, target: .progress(entry))) {
                            AreaRow(name: "Your progress on this piste").instrumentCard(26)
                        }
                    }
                    PisteRow(entry: entry, area: entry.area.map { directory.areas[$0].name } ?? "").instrumentCard(26)
                    MapCredit()
                }.padding(.horizontal, 14).padding(.bottom, 8).frame(maxWidth: 620)
            }
            .foregroundStyle(MosColor.text)
            .mapPage()
    }
}
