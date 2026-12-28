import CoreMotion
import MosCoachCore
import MosFusion
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// Style segments of all runs with their day, newest first.
struct SeasonIndex {
    struct Entry {
        let day: Date
        let run: PersistentIdentifier
        /// Number of the run on its day.
        let number: Int
        /// Position of the segment in its run.
        let part: Int
        let segment: SkillSegment
        var route: Route { .segment(run, part) }
    }
    var entries: [Entry] = []

    static func start(of year: Int) -> Date { SeasonCalendar.start(of: year) }
    static func year(of date: Date) -> Int { SeasonCalendar.year(of: date) }
    static func name(_ year: Int) -> String { SeasonCalendar.name(year) }

    /// Segments of the given runs in their order, the last segment of a run first.
    @MainActor static func load(_ runs: [Run]) async -> [Entry] {
        await RunDigests.prepare(runs)
        var result = [Entry]()
        // a recording the rider called no ski run is in no best list either
        for run in runs where run.isStored && run.summary.rated && run.summary.countsInTotals {
            if Task.isCancelled { return result }
            let parts = RunDigests.of(run).segments
            for i in parts.indices.reversed() {
                result.append(Entry(day: run.shownStart, run: run.persistentModelID, number: run.number, part: i, segment: parts[i]))
            }
            await Task.yield()
        }
        return result
    }

    func entries(_ year: Int) -> [Entry] { entries.filter { Self.year(of: $0.day) == year } }
    func segments(_ year: Int) -> [SkillSegment] { entries(year).map(\.segment) }
    func best(on day: Date) -> Int? {
        top(on: day)?.segment.iq
    }
    func top(on day: Date) -> Entry? {
        entries.filter { Calendar.current.isDate($0.day, inSameDayAs: day) }.bestLikeNewest(\.segment)
    }
    /// The best of the style skied last. Styles are not ranked against each other.
    var top: Entry? { entries.bestLikeNewest(\.segment) }
    var best: SkillSegment? { top?.segment }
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
    @State private var more = NavigationPath()
    @State private var lesson: SkillRoute?
    /// Counted up to start the community tab at its first screen again.
    @State private var communityRound = 0
    @State private var index = SeasonIndex()
    @State private var showRider = false
    @State private var skiStart = SkiScreen.Start.none
    #if DEBUG
    @State private var seeded = false
    @State private var reviewSheet: ReviewSheet?
    @State private var reviewTimeline: Run?
    @State private var reviewStudio: Run?
    @State private var reviewMotion: Run?
    @State private var reviewVideo: Run?
    #endif

    var body: some View {
        VStack(spacing: 0) {
            switch tab {
            case .home: HomeTab(runs: runs, index: index, path: $path).scoreCurtain(.tab)
            case .coaching:
                if model.usesPhone {
                    NavigationStack {
                        ScrollView {
                            VStack(spacing: 16) {
                                PhoneCoach()
                                Button("OPEN SKI") { tab = .ski }.buttonStyle(MainPillStyle())
                                if !model.hidesScores { PhoneComparison(runs: runs) }
                            }.padding(16).frame(maxWidth: 620)
                        }.navigationTitle("Coach")
                        .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
                    }
                } else {
                    CoachingTab(entries: index.entries(SeasonIndex.year(of: Date())), lesson: $lesson) { tab = .ski }
                }
            case .ski:
                SkiScreen(index: index, start: skiStart) { page in
                    skiStart = .none
                    if let page { more = NavigationPath([page]); tab = .more } else { tab = .home }
                }
            case .community: CommunityTab { tab = .ski }.scoreCurtain(.tab).id(communityRound)
            case .more: MoreTab(runs: runs, path: $more) { tab = .ski }
            }
            if tab != .ski { dock }
        }
        .background(MosColor.background.ignoresSafeArea())
        .font(MosFont.of(15)).foregroundStyle(MosColor.text).tint(MosColor.iceBlue)
        .buttonStyle(.plain)
        .environment(\.openSki) { path = []; more = NavigationPath(); tab = .ski }
        .task(id: RunKey.of(runs)) { await rebuild() }
        .task {
            // from the sessions, not the runs: a day whose last run was deleted may still have to leave Health
            HealthExport.resume((try? model.store.context.fetch(FetchDescriptor<Session>())) ?? [])
        }
        .onChange(of: phase) { _, state in if state == .background { model.assistant.finish(cancel: true) } }
        .onChange(of: model.active) { _, active in if active { tab = .ski } }
        .onChange(of: model.asksForSource) { _, asks in if asks { tab = .ski } }     // START came from Siri
        .onChange(of: model.asksToSecure) { _, asks in if asks != nil { tab = .ski } }
        .onAppear {
            #if DEBUG
            if !seeded { seeded = true; review() }
            #endif
            if !riderSetup && UserDefaults.standard.string(forKey: "review") == nil && !UserDefaults.standard.bool(forKey: "checkMotion") {
                showRider = true
            }
        }
        .modifier(SessionSummary())
        .sheet(isPresented: $showRider) { RiderWall(runs: runs).interactiveDismissDisabled(!riderSetup) }
        // The ski screen shows the report itself.
        .sheet(item: Binding<AppModel.Report?>(get: { showRider ? nil : model.report }, set: { model.report = $0 })) { ReportView(report: $0) }
        #if DEBUG
        // `-end YES` shows long screens from their end. The leading edge keeps horizontal lists at their start.
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "end") ? .bottomLeading : nil)
        .sheet(item: $reviewSheet) { reviewContent($0) }
        .sheet(item: $reviewTimeline) { run in NavigationStack { RevisionView(run: run) } }
        .fullScreenCover(item: $reviewMotion) { run in NavigationStack { MotionView(run: run, turn: RunAnalysis.of(run).rows.count / 2) } }
        .sheet(item: $reviewVideo) { run in VideoView(run: run, track: RunAnalysis.of(run).track) }
        .sheet(item: $reviewStudio) { run in
            let a = RunAnalysis.of(run)
            NavigationStack { AnalysisStudio(markers: a.rows.map { $0.start - run.summary.start }, telemetry: a.technique ? a.track : [], origin: run.summary.start) }
        }
        .overlay {
            if UserDefaults.standard.bool(forKey: "checkMotion") {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(CMMotionActivityManager.authorizationStatus() == .authorized || CMAltimeter.authorizationStatus() == .authorized || CMPedometer.authorizationStatus() == .authorized ? "motion-authorized" : "motion-pending")
                }
            }
        }
        #endif
    }

    private func rebuild() async {
        let result = await SeasonIndex.load(runs)
        if Task.isCancelled { return }
        index.entries = result
        model.rebuildAwards(runs.filter(\.isStored))
    }

    /// Together with the 34 pt of the home indicator this gives the 77 pt of the reference.
    private static let dockHeight: CGFloat = 43

    private var dock: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases, id: \.self) { item in
                let on = tab == item
                Button { choose(item) } label: {
                    VStack(spacing: 2) {
                        icon(item, on).frame(height: 24)
                        Text(item.title).font(MosFont.of(10, on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.top, 4).frame(maxWidth: .infinity).frame(height: Self.dockHeight, alignment: .top)
                    // the touch area goes on below the bar, so that it is higher than 44 pt
                    .padding(.bottom, 14)
                    .foregroundStyle(on ? MosColor.iceBlue : MosColor.secondary)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        // like a tab bar: the labels grow only as far as they fit under the icons
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 6).padding(.bottom, -14)
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background { MosColor.card.ignoresSafeArea(edges: .bottom) }
        // Its own overlay: two views in one background are centred, and the line then crossed the symbols.
        .overlay(alignment: .top) { Rectangle().fill(MosColor.line).frame(height: 1).allowsHitTesting(false) }
        .sensoryFeedback(.selection, trigger: tab)
    }

    @ViewBuilder private func icon(_ item: MainTab, _ on: Bool) -> some View {
        switch item {
        case .home: HouseSymbol().stroke(style: Self.pen(on)).frame(width: 21, height: 21)
        case .coaching: Image(systemName: "scope").font(.system(size: 19, weight: on ? .semibold : .regular))
        case .ski:
            Circle().fill(model.active ? MosColor.recording : Color(hex: 0xB9CAD8)).padding(2.5)
                .overlay(Circle().stroke(model.active ? MosColor.text : MosColor.grey, lineWidth: 1.3)).frame(width: 27, height: 27)
                .background { if model.active { Circle().fill(MosColor.recording.opacity(0.13)).frame(width: 50, height: 50) } }
        case .community: FirSymbol().stroke(style: Self.pen(on)).frame(width: 25, height: 21)
        case .more: Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
        }
    }

    private static func pen(_ on: Bool) -> StrokeStyle { StrokeStyle(lineWidth: on ? 1.9 : 1.3, lineCap: .round, lineJoin: .round) }

    /// A second tap on the open tab goes back to its first screen.
    private func choose(_ item: MainTab) {
        if tab == item {
            path = []; more = NavigationPath(); lesson = nil
            if item == .community { communityRound += 1 }
        } else { tab = item }
    }

    #if DEBUG
    private static let activityProbe = CMMotionActivityManager()
    private static let stepsProbe = CMPedometer()

    private enum ReviewSheet: Int, Identifiable {
        case history, friends, score, turn, gapScore, dayNote, piste
        var id: Int { rawValue }
    }

    @ViewBuilder private func reviewContent(_ sheet: ReviewSheet) -> some View {
        let run = sheet == .gapScore ? reviewRun(.gap) : reviewRun(nil)
        switch sheet {
        case .history: HomeView()
        case .friends: CrewView()
        case .dayNote: DayNoteEditor(date: Date())
        case .piste: ReviewPiste()
        case .score, .turn, .gapScore:
            if let run {
                let a = RunAnalysis.of(run)
                if sheet == .turn, let turn = a.rows.first {
                    IQDetail(title: "Turn 1", quality: turn.quality, rows: [turn], single: true, run: run, turn: 0)
                } else {
                    IQDetail(title: "\(ScoreName.title), run \(run.number)", quality: a.technique ? run.summary.scoredQuality : nil, rows: a.technique ? a.rows : [], run: run,
                             reason: run.summary.unratedReason)
                }
            }
        }
    }

    /// The newest scored run with several segments, or one of the runs with missing data.
    private func reviewRun(_ kind: ReviewSeed.Case?) -> Run? {
        let all = (try? model.store.context.fetch(FetchDescriptor<Run>(sortBy: [SortDescriptor(\.start, order: .reverse)]))) ?? []
        guard let kind else { return all.first { RunAnalysis.of($0).segments.count > 1 } ?? all.first }
        let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(-ReviewSeed.incompleteDay) * 86_400)
        return all.first { $0.number == kind.rawValue && $0.start >= day && $0.start < day.addingTimeInterval(86_400) }
    }

    /// Screens for the simulator views in .github/workflows/ios.yml. Number 9 and up use made-up runs that exist only in debug builds.
    /// 0 to 21 main screens, 22 to 48 more screens and incomplete data, 49 to 54 without any run again,
    /// 55 and 56 the 3D motion with and without usable data, 57 to 63 a staged recording with boot sensors,
    /// 64 the full screen video, 65 to 67 season views, 68 the 3D motion of a run saved without the pose of the boots, 69 the day note,
    /// 70 the lesson of a moguls card,
    /// 71 the map of everything skied, 72 what is new, 73 a friend group, 74 the run list with a bookmark,
    /// 75 to 77 edge build, boot turn angle and distance per turn, 78 to 80 the coaching cards of parallel, short turns and
    /// moguls, 81 and 82 a lesson at its goals, closed and open, 83 Train with its level row before START, 84 several tips,
    /// 85 the last run after STOP, 86 the focus page, 87 the average turn path, 88 a video that shows the 8 scored turns,
    /// 89 the coaching cards of powder, 90 the panel of the ski screen pulled up with several tips,
    /// 91 two questions to the coach with their answers, 92 the own progress on one piste.
    private func review() {
        let d = UserDefaults.standard
        if d.bool(forKey: "checkMotion") {
            let from = Date().addingTimeInterval(-120)
            Self.activityProbe.queryActivityStarting(from: from, to: Date(), to: .main) { _, e in print("Motion query", e?.localizedDescription ?? "done") }
            Self.stepsProbe.queryPedometerData(from: from, to: Date()) { _, e in print("Step query", e?.localizedDescription ?? "done") }
            return
        }
        guard let key = d.string(forKey: "review"), let id = Int(key), (0...93).contains(id) else { return }
        if (49...54).contains(id) { ReviewSeed.clear(model) } else if id >= 9 { ReviewSeed.fill(model.store) }
        if id >= 22 { model.mode = .flow }
        func open(_ kind: ReviewSeed.Case? = nil, _ make: (Run) -> [Route]) { if let run = reviewRun(kind) { path = make(run) } }
        func stage(_ state: AppModel.StagedRecording, _ start: SkiScreen.Start = .none) {
            tab = .ski
            model.prefer(phone: false)
            skiStart = start
            model.stage(state, from: reviewRun(nil))
        }
        func detail(_ kind: ReviewSeed.Case) { open(kind) { [.run($0.persistentModelID)] } }
        switch id {
        case 1: tab = .more; more = NavigationPath([MorePage.lesson])
        case 2: tab = .more
        case 3: tab = .more; more = NavigationPath([MorePage.settings])
        case 4: tab = .coaching
        case 5: tab = .ski; skiStart = .modes
        case 6: tab = .ski
        case 7: tab = .community
        case 8: tab = .more; more = NavigationPath([MorePage.audio])
        case 9: open { [.day($0.shownStart)] }
        case 93: open { [.daySummary($0.shownStart)] }
        case 11: tab = .coaching
        case 12: tab = .coaching; lesson = SkillRoute(card: PathSkill(.grip, .carving))
        case 13: open { [.segment($0.persistentModelID, 0)] }
        case 14: path = [.profile]
        case 15: tab = .ski; skiStart = .coaching
        case 16: open { [.metrics($0.persistentModelID, 0)] }
        case 17: open { [.metric($0.persistentModelID, 0, .parallel)] }
        case 18: tab = .ski; model.mode = .monitor; skiStart = .metrics
        case 19: open { [.run($0.persistentModelID)] }
        case 20: tab = .ski; skiStart = .sensors
        case 21: tab = .ski; model.prefer(phone: true); if !model.active { model.toggleSession() }
        case 22: reviewSheet = .history
        case 23: reviewTimeline = reviewRun(nil)
        case 24: reviewStudio = reviewRun(nil)
        case 25: ReviewSeed.addFriends(model); reviewSheet = .friends
        case 26: showRider = true
        case 27: model.report = ReviewSeed.report(saved: true)
        case 28: model.report = ReviewSeed.report(saved: false)
        case 29: detail(.gap)
        case 30: detail(.phoneOnly)
        case 31: detail(.unconfirmed)
        case 32: detail(.noPosition)
        case 33: detail(.noAltitude)
        case 34: detail(.oneSide)
        case 35: open(.long) { [.metric($0.persistentModelID, nil, .angle)] }
        case 36: open(.gap) { [.day($0.shownStart)] }
        case 37: path = [.style(.carving)]
        case 38: open { [.trace($0.persistentModelID, nil, .altitude)] }
        case 39: reviewSheet = .score
        case 40: reviewSheet = .turn
        case 41: open { [.figure($0.persistentModelID, 0, .pitch)] }
        case 42: tab = .coaching // CoachingTab opens the recent performance
        case 43: ReviewSeed.addFriends(model); tab = .community
        case 44: break // HomeTab shows the season before
        case 45: reviewSheet = .gapScore
        case 46: open(.phoneOnly) { [.figure($0.persistentModelID, nil, .lean)] }
        case 47: open { [.run($0.persistentModelID)] } // RunDetailView shows the 3D track
        case 48: tab = .ski; model.prefer(phone: true); if !model.active { model.toggleSession() }; skiStart = .cockpit
        case 49: path = [.profile]
        case 50: reviewSheet = .history
        case 51: tab = .more; more = NavigationPath([MorePage.video])
        case 52: tab = .more; more = NavigationPath([MorePage.history])
        case 53: showRider = true
        case 54: reviewSheet = .friends
        case 55: reviewMotion = reviewRun(nil)
        case 56: reviewMotion = reviewRun(.gap)
        case 57: model.train(PathSkill(.grip, .carving), level: 5); stage(.measured)
        case 58: stage(.measured, .cockpit)
        case 59: stage(.stale, .cockpit)
        case 60: stage(.crooked)
        case 61: stage(.sensorLost, .cockpit)
        case 62: stage(.noSpeed, .cockpit)
        case 63: stage(.lift)
        case 64: reviewVideo = reviewRun(nil)
        case 65: path = [.recap(SeasonIndex.year(of: Date()))]
        case 66: path = [.trend(SeasonIndex.year(of: Date()), .figure(.iq))]
        case 67: path = [.kind(.season(SeasonIndex.year(of: Date())), .style(.long))]
        case 68: reviewMotion = reviewRun(.long)
        case 69: reviewSheet = .dayNote
        case 70: tab = .coaching; lesson = SkillRoute(card: PathSkill(.absorption, .moguls)) // teaching cards at the end
        case 71: tab = .more; more = NavigationPath([MorePage.skied])
        case 72: tab = .more; more = NavigationPath([MorePage.whatsNew])
        case 73: ReviewSeed.addFriends(model); ReviewSeed.addGroup(model); reviewSheet = .friends
        case 74:
            if let run = reviewRun(nil) { ReviewSeed.bookmark(run) }
            tab = .more; more = NavigationPath([MorePage.history])
        case 75: open { [.figure($0.persistentModelID, 0, .heldEdge)] }
        case 76: open { [.figure($0.persistentModelID, 0, .bootTurn)] }
        case 77: open { [.figure($0.persistentModelID, 0, .distance)] }
        case 78, 79, 80, 89: tab = .coaching // CoachingTab chooses the style
        case 81, 82: tab = .coaching; lesson = SkillRoute(card: PathSkill(.grip, .carving)) // the lesson scrolls to its goals
        case 83: model.train(PathSkill(.grip, .carving), level: 5); tab = .ski; skiStart = .coaching
        case 84, 90: model.reviewTips(); tab = .ski; skiStart = .coaching
        case 85: tab = .ski; model.reviewRecap(from: reviewRun(nil))
        case 86: tab = .ski; skiStart = .focus
        case 87: open { [.metric($0.persistentModelID, 0, .parallel)] } // the metric page scrolls to the path
        case 88: reviewVideo = reviewRun(nil)
        case 91: tab = .coaching // CoachingTab opens the coach, which asks by itself
        case 92: reviewSheet = .piste
        default: break
        }
    }
    #endif
}

/// After STOP, once everything is saved, the day of the recording opens as its summary. The iPhone mode has its report instead,
/// and a recording without a run, or one that is only in the backup so far, has nothing to show here.
private struct SessionSummary: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var day: RouteSheet?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.isSaving) { was, saving in
                guard was, !saving, !model.active, let closed = model.closed else { return }
                Task {
                    // the STOP question has to be gone before a sheet can appear
                    try? await Task.sleep(for: .milliseconds(700))
                    // another recording may have begun and even ended by now
                    guard model.closed == closed, !model.active, !model.isSaving, !model.waitsForDisk, model.report == nil else { return }
                    // read anew: the last run was stored only just now
                    let runs = (try? model.store.context.fetch(FetchDescriptor<Run>())) ?? []
                    guard let last = runs.filter({ $0.mark.id.map(closed.runs.contains) == true && ($0.summary.countsInTotals || $0.summary.needsConfirmation) })
                              .max(by: { $0.start < $1.start }) else { return }
                    let date = Calendar.current.startOfDay(for: last.shownStart)
                    // a run that waits for an answer is asked about on the Runs page
                    let answers = runs.contains { Calendar.current.isDate($0.shownStart, inSameDayAs: date) && $0.summary.needsConfirmation }
                    day = RouteSheet(route: answers ? .day(date) : .daySummary(date))
                }
            }
            // a new recording is never held up by the summary of the one before
            .onChange(of: model.active) { _, active in if active { day = nil } }
            .sheet(item: $day) { RouteSheetView(route: $0.route) }
    }
}

/// When a view has to work out again what it shows about many runs. An answer to "Was this a ski run?" or a new version of a run
/// changes the season without changing the number of runs. `turns` is the stored number: counting them would load every turn of the season.
struct RunKey: Equatable {
    let id: PersistentIdentifier, summary: Data, turns: Int
    /// An import can add a track or turns without any other change.
    let completed: Int
    @MainActor static func of(_ runs: [Run]) -> [RunKey] {
        let completed = CompletedRuns.shared.count
        return runs.map { RunKey(id: $0.persistentModelID, summary: $0.summaryData, turns: $0.turnCount, completed: completed) }
    }
}
