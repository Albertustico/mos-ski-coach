import CoreMotion
import MosCoachCore
import MosFusion
import MosStore
import SwiftData
import SwiftUI

/// Style segments of all runs with their day, newest first.
struct SeasonIndex {
    struct Entry { let day: Date; let segment: SkillSegment }
    var entries: [Entry] = []

    static func start(of year: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: 7, day: 1)) ?? .distantPast
    }
    /// A season runs from July to June and is named after its first year.
    static func year(of date: Date) -> Int {
        let c = Calendar.current
        return c.component(.year, from: date) - (c.component(.month, from: date) < 7 ? 1 : 0)
    }
    static func name(_ year: Int) -> String { String(format: "Season %02d | %02d", year % 100, (year + 1) % 100) }

    func segments(_ year: Int) -> [SkillSegment] { entries.filter { Self.year(of: $0.day) == year }.map(\.segment) }
    func best(on day: Date) -> Int? {
        entries.filter { Calendar.current.isDate($0.day, inSameDayAs: day) }.map(\.segment.iq).max()
    }
    var best: SkillSegment? { entries.map(\.segment).max { $0.iq < $1.iq } }
}

enum MainTab: Int, CaseIterable {
    case home, coaching, ski, community, more
    var title: String { ["Home", "Coaching", "Ski", "Community", "More"][rawValue] }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @AppStorage("riderSetup") private var riderSetup = false
    @State private var tab = MainTab.home
    @State private var path = [Route]()
    @State private var more = [MorePage]()
    @State private var lesson: SkillRoute?
    @State private var index = SeasonIndex()
    @State private var showRider = false
    @State private var skiStart = SkiScreen.Start.none
    #if DEBUG
    @State private var seeded = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            switch tab {
            case .home: HomeTab(runs: runs, index: index, path: $path)
            case .coaching:
                CoachingTab(segments: index.segments(SeasonIndex.year(of: Date())), lesson: $lesson) { tab = .ski }
            case .ski:
                SkiScreen(index: index, start: skiStart) { page in
                    skiStart = .none
                    if let page { more = [page]; tab = .more } else { tab = .home }
                }
            case .community: CommunityTab { tab = .ski }
            case .more: MoreTab(runs: runs, path: $more) { tab = .ski }
            }
            if tab != .ski { dock }
        }
        .background(MosColor.background.ignoresSafeArea())
        .font(MosFont.of(15)).foregroundStyle(MosColor.text).tint(MosColor.iceBlue)
        .buttonStyle(.plain)
        .task(id: runs.map { RunKey(id: $0.persistentModelID, counts: $0.summary.countsInTotals) }) { await rebuild() }
        .task {
            // from the sessions, not the runs: a day whose last run was deleted may still have to leave Health
            HealthExport.resume((try? model.store.context.fetch(FetchDescriptor<Session>())) ?? [])
        }
        .onChange(of: phase) { _, state in if state == .background { model.assistant.finish(cancel: true) } }
        .onChange(of: model.active) { _, active in if active { tab = .ski } }
        .onAppear {
            #if DEBUG
            if !seeded { seeded = true; review() }
            #endif
            if !riderSetup && UserDefaults.standard.string(forKey: "review") == nil && !UserDefaults.standard.bool(forKey: "checkMotion") {
                showRider = true
            }
        }
        .sheet(isPresented: $showRider) { RiderWall(runs: runs).interactiveDismissDisabled(!riderSetup) }
        // The ski screen shows the report itself.
        .sheet(item: Binding<AppModel.Report?>(get: { showRider ? nil : model.report }, set: { model.report = $0 })) { ReportView(report: $0) }
        #if DEBUG
        .overlay {
            if UserDefaults.standard.bool(forKey: "checkMotion") {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(CMMotionActivityManager.authorizationStatus() == .authorized || CMAltimeter.authorizationStatus() == .authorized || CMPedometer.authorizationStatus() == .authorized ? "motion-authorized" : "motion-pending")
                }
            }
        }
        #endif
    }

    /// An answer to "Was this a ski run?" changes the season without changing the number of runs.
    private struct RunKey: Equatable { let id: PersistentIdentifier; let counts: Bool }

    private func rebuild() async {
        var result = [SeasonIndex.Entry]()
        for run in runs where run.summary.rated {
            if Task.isCancelled { return }
            let turns = run.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.metricsData) }
            for segment in SkillSegment.split(turns.sorted { $0.start < $1.start }).reversed() {
                result.append(.init(day: run.start, segment: segment))
            }
            await Task.yield()
        }
        index.entries = result
        model.rebuildAwards(runs)
    }

    private var dock: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases, id: \.self) { item in
                let on = tab == item
                Button { choose(item) } label: {
                    VStack(spacing: 4) {
                        icon(item, on).frame(height: 24)
                        Text(item.title).font(MosFont.of(10, on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(on ? MosColor.iceBlue : MosColor.secondary)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6).padding(.top, 7)
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(MosColor.card.ignoresSafeArea(edges: .bottom))
        .sensoryFeedback(.selection, trigger: tab)
    }

    @ViewBuilder private func icon(_ item: MainTab, _ on: Bool) -> some View {
        switch item {
        case .home: Image(systemName: "house").font(.system(size: 18, weight: on ? .semibold : .regular))
        case .coaching: Image(systemName: "scope").font(.system(size: 19, weight: on ? .semibold : .regular))
        case .ski:
            Circle().fill(model.active ? MosColor.recording : Color(hex: 0xB9CAD8)).padding(2.5)
                .overlay(Circle().stroke(model.active ? MosColor.recording : MosColor.grey, lineWidth: 1.3)).frame(width: 24, height: 24)
        case .community: Image(systemName: "mountain.2").font(.system(size: 17, weight: on ? .semibold : .regular))
        case .more: Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
        }
    }

    /// A second tap on the open tab goes back to its first screen.
    private func choose(_ item: MainTab) {
        if tab == item {
            path = []; more = []; lesson = nil
        } else { tab = item }
    }

    #if DEBUG
    private static let activityProbe = CMMotionActivityManager()
    private static let stepsProbe = CMPedometer()

    /// Screens for the simulator views in .github/workflows/ios.yml. Number 9 and up use made-up runs that exist only in debug builds.
    private func review() {
        let d = UserDefaults.standard
        if d.bool(forKey: "checkMotion") {
            let from = Date().addingTimeInterval(-120)
            Self.activityProbe.queryActivityStarting(from: from, to: Date(), to: .main) { _, e in print("Motion query", e?.localizedDescription ?? "done") }
            Self.stepsProbe.queryPedometerData(from: from, to: Date()) { _, e in print("Step query", e?.localizedDescription ?? "done") }
            return
        }
        guard let key = d.string(forKey: "review"), let id = Int(key), (0...21).contains(id) else { return }
        if id >= 9 { ReviewSeed.fill(model.store) }
        let all = (try? model.store.context.fetch(FetchDescriptor<Run>(sortBy: [SortDescriptor(\.start, order: .reverse)]))) ?? []
        let run = all.first { RunAnalysis.of($0).segments.count > 1 } ?? all.first
        func open(_ make: (Run) -> [Route]) { if let run { path = make(run) } }
        switch id {
        case 1: tab = .more; more = [.lesson]
        case 2: tab = .more
        case 3: tab = .more; more = [.settings]
        case 4: tab = .coaching
        case 5: tab = .ski; skiStart = .modes
        case 6: tab = .ski
        case 7: tab = .community
        case 8: tab = .more; more = [.audio]
        case 9: open { [.day($0.start)] }
        case 11: tab = .coaching
        case 12: tab = .coaching; lesson = SkillRoute(skill: .grip, discipline: .carving)
        case 13: open { [.segment($0.persistentModelID, 0)] }
        case 14: path = [.profile]
        case 15: tab = .ski; skiStart = .coaching
        case 16: open { [.metrics($0.persistentModelID, 0)] }
        case 17: open { [.metric($0.persistentModelID, 0, .parallel)] }
        case 18: tab = .ski; model.mode = .monitor; skiStart = .metrics
        case 19: open { [.run($0.persistentModelID)] }
        case 20: tab = .ski; skiStart = .sensors
        case 21: tab = .ski; model.prefersPhone = true; if !model.active { model.toggleSession() }
        default: break
        }
    }
    #endif
}
