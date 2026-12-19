import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @Environment(AppModel.self) private var ski
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        @Bindable var router = router
        Group { if width == .regular { pad } else { phone } }
            .background(MosColor.background.ignoresSafeArea())
            .sheet(isPresented: $router.jarvis) { JarvisView().presentationDetents([.medium, .large]) }
            .sheet(isPresented: $router.switcher) { SwitcherView() }
            #if DEBUG
            .onAppear {
                // launch arguments of .github/workflows/simulator.yml and of the UI tests
                let d = UserDefaults.standard
                if let t = d.string(forKey: "startTheme").flatMap(ThemeMode.init) { ThemeStore.shared.mode = t }
                if let m = d.string(forKey: "startModule").flatMap(Module.init) { router.open(m) }
                if let f = d.string(forKey: "startFeature") { router.open(f) }
                if d.bool(forKey: "startJarvis") { router.jarvis = true }
                if d.bool(forKey: "startSession"), !ski.active { ski.toggleSession() }
            }
            #endif
    }

    // MARK: iPhone

    // a stack and not safeAreaInset: that inset does not reach the screens inside the NavigationStack
    private var phone: some View {
        VStack(spacing: 0) {
            AreaStack(area: router.area)
                .id(router.area)
                .overlay(alignment: .bottomTrailing) { jarvis.padding(.trailing, 16).padding(.bottom, 12) }
            RunningBar()
            HStack(spacing: 0) { ForEach(Area.allCases) { tab($0) } }
                .padding(.horizontal, 4)
                .background(MosColor.card.ignoresSafeArea(edges: .bottom))
        }
    }

    private var onSki: Bool { router.paths[router.area]?.last == .feature("ski") }
    /// Not on the ski screen: the big stop button needs the space there.
    @ViewBuilder private var jarvis: some View { if !onSki { JarvisButton() } }

    private func tab(_ a: Area) -> some View {
        let on = router.area == a
        return Button {
            Haptic.tap()
            // a second tap goes back to the start of the area
            if on { router.paths[a] = [] } else { router.area = a }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: a.icon).font(.system(size: 20, weight: .semibold))
                Text(a.title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(on ? MosColor.mint : MosColor.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(a.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .simultaneousGesture(LongPressGesture().onEnded { _ in router.switcher = true })
    }

    // MARK: iPad

    private var pad: some View {
        VStack(spacing: 0) {
            split.overlay(alignment: .bottomTrailing) { jarvis.padding(24) }
            RunningBar()
        }
    }

    private var split: some View {
        NavigationSplitView {
            List {
                Section {
                    side("Home", "house.fill", MosColor.mint, on: router.area == .home) { router.area = .home }
                    side("JARVIS", "sparkles", MosColor.mint, on: false) { router.jarvis = true }
                    side("Suche", "magnifyingglass", MosColor.mint, on: false) { router.switcher = true }
                }
                ForEach(Area.allCases.filter { $0 != .home }) { a in
                    Section(a.title) {
                        ForEach(a.modules) { m in
                            side(m.title, m.icon, m.tint, on: router.area == a && (a.modules.count == 1 || router.paths[a]?.first == .module(m))) { router.open(m) }
                        }
                    }
                }
                Section { side("Einstellungen", "gearshape.fill", MosColor.secondary, on: false) { router.open("settings") } }
            }
            .scrollContentBackground(.hidden)
            .background(MosColor.card)
            .navigationTitle("MO'S")
        } detail: {
            AreaStack(area: router.area).id(router.area)
        }
    }

    private func side(_ title: String, _ icon: String, _ tint: Color, on: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Label { Text(title).font(MosFont.of(17, on ? .semibold : .regular)).foregroundStyle(MosColor.text) } icon: { Image(systemName: icon).foregroundStyle(tint) }
                .frame(minHeight: 36)
        }
        .listRowBackground(on ? MosColor.elevated : Color.clear)
    }
}

struct AreaStack: View {
    @Environment(Router.self) private var router
    var area: Area
    var body: some View {
        NavigationStack(path: router.path(area)) {
            root
                .navigationDestination(for: Route.self) { r in
                    RouteView(route: r).navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(MosColor.background, for: .navigationBar)
                }
        }
    }
    @ViewBuilder private var root: some View {
        switch area {
        case .home: HomeView()
        case .explore: ModuleView(module: .explore)
        default: AreaView(area: area)
        }
    }
}

/// Start page of an area with several sub-apps.
struct AreaView: View {
    @Environment(Router.self) private var router
    var area: Area
    var body: some View {
        Screen(title: area.title) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                ForEach(area.modules) { m in
                    Button { router.show(.module(m)) } label: {
                        Card {
                            Row(icon: m.icon, title: m.title, detail: m.summary, tint: m.tint) { Image(systemName: "chevron.right").foregroundStyle(MosColor.secondary) }
                            ModuleLine(module: m)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("module-\(m.rawValue)")
                }
            }
            if area == .control {
                Button { router.show(.feature("settings")) } label: { Card { Row(icon: "gearshape.fill", title: "Einstellungen", detail: "Design, Stimme, Speicher, Quellen") } }.buttonStyle(.plain)
                Button { router.show(.feature("automation")) } label: { Card { Row(icon: "gearshape.2.fill", title: "Autopilot", detail: "Regeln, Profile und Protokoll") } }.buttonStyle(.plain)
            }
        }
    }
}

struct JarvisButton: View {
    @Environment(Suite.self) private var suite
    var body: some View {
        Button { Haptic.tap(); suite.router.jarvis = true } label: {
            Image(systemName: suite.listener.listening ? "waveform" : "sparkles")
                .font(.system(size: 24, weight: .bold)).foregroundStyle(MosColor.background)
                .frame(width: 58, height: 58).background(MosColor.coaching, in: Circle())
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
        .accessibilityLabel("JARVIS öffnen")
        .accessibilityIdentifier("jarvis")
    }
}

/// Shows everything that is running in the background, with one tap to it. Nothing runs unseen.
struct RunningBar: View {
    @Environment(Suite.self) private var suite
    var body: some View {
        VStack(spacing: 0) {
            if suite.transit.active {
                bar("bus.fill", suite.transit.ringing ? "Aussteigen: \(suite.transit.stop_?.name ?? "")" : "Wecker: \(suite.transit.stop_?.name ?? "")",
                    suite.transit.distance.map(Show.metres) ?? "Suche GPS", suite.transit.ringing ? MosColor.warning : Module.explore.tint) { suite.router.open("transit") }
            }
            if suite.tracker.active {
                bar("figure.run", suite.tracker.paused ? "Pausiert" : suite.tracker.mode.title, Show.metres(suite.tracker.stats.distance), Module.athlete.tint) {
                    suite.router.open(suite.tracker.mode == .run ? "run" : suite.tracker.mode == .hud ? "hud" : "maps")
                }
            }
            if suite.ski.active, suite.router.paths[suite.router.area]?.last != .feature("ski") { bar("figure.skiing.downhill", "Skiaufzeichnung läuft", Show.speed(suite.ski.live.speed), Module.alpine.tint) { suite.router.open("ski") } }
            if let d = suite.reader.doc {
                HStack(spacing: 4) {
                    bar("headphones", d.title, suite.reader.sentences.isEmpty ? "" : "\(suite.reader.index + 1)/\(suite.reader.sentences.count)", Module.academy.tint) { suite.router.open("reader") }
                    Button { suite.reader.playing ? suite.reader.pause() : suite.reader.play() } label: {
                        Image(systemName: suite.reader.playing ? "pause.fill" : "play.fill").frame(width: 48, height: 48)
                    }
                    .accessibilityLabel(suite.reader.playing ? "Vorlesen pausieren" : "Vorlesen fortsetzen")
                }
                .background(MosColor.elevated)
            }
        }
        .foregroundStyle(MosColor.text)
    }
    private func bar(_ icon: String, _ title: String, _ value: String, _ tint: Color, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).font(MosFont.of(15, .medium)).lineLimit(1)
                Spacer()
                Text(value).font(MosFont.number(15))
            }
            .padding(.horizontal, 16).frame(minHeight: 46).background(MosColor.elevated)
        }
        .buttonStyle(.plain)
    }
}

/// App switcher and search over functions and own data.
struct SwitcherView: View {
    @Environment(Suite.self) private var suite
    @Environment(Router.self) private var router
    @State private var text = ""

    var body: some View {
        Screen(title: "Alles in MO'S") {
            Field("Funktion oder Eintrag suchen", text: $text)
            if text.isEmpty {
                if !router.recents.isEmpty { SectionTitle("Zuletzt"); grid(router.recents.compactMap(Feature.find)) }
                SectionTitle("Favoriten")
                grid(router.favorites.compactMap(Feature.find))
                SectionTitle("Sub-Apps")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))], spacing: 12) {
                    ForEach(Module.allCases) { m in
                        Button { router.open(m) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: m.icon).font(.system(size: 26)).foregroundStyle(m.tint)
                                Text(m.title).font(MosFont.of(14, .medium)).foregroundStyle(MosColor.text).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, minHeight: 88)
                            .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                let f = Feature.search(text), h = suite.find(text)
                if !f.isEmpty { SectionTitle("Funktionen"); grid(Array(f.prefix(12))) }
                if !h.isEmpty {
                    SectionTitle("Deine Daten")
                    ForEach(h.prefix(30)) { x in
                        Button {
                            if let id = x.feature { router.open(id) } else if let r = x.route { router.switcher = false; router.show(r) }
                        } label: { Card { Row(icon: x.icon, title: x.title, detail: x.detail) } }.buttonStyle(.plain)
                    }
                }
                if f.isEmpty && h.isEmpty { EmptyNote(icon: "magnifyingglass", title: "Nichts gefunden", text: "Der Tresor wird aus Sicherheitsgründen nicht durchsucht.") }
            }
        }
        .padding(.top, 20)
        .background(MosColor.background)
    }

    private func grid(_ f: [Feature]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280))], spacing: 10) {
            ForEach(f) { x in FeatureRow(feature: x) { router.open(x.id) } }
        }
    }
}

struct FeatureRow: View {
    @Environment(Router.self) private var router
    var feature: Feature
    var open: () -> Void
    var body: some View {
        Button(action: open) {
            Row(icon: feature.icon, title: feature.title, detail: feature.detail, tint: feature.module.tint) {
                Button { Haptic.tap(); router.toggleFavorite(feature.id) } label: {
                    Image(systemName: router.favorites.contains(feature.id) ? "star.fill" : "star").foregroundStyle(MosColor.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(router.favorites.contains(feature.id) ? "Aus Favoriten entfernen" : "Als Favorit merken")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("feature-\(feature.id)")
    }
}

struct RouteView: View {
    @Environment(Router.self) private var router
    var route: Route
    var body: some View {
        switch route {
        case .module(let m): ModuleView(module: m)
        case .feature(let id): FeatureView(id: id).onAppear { router.visited(id) }
        case .doc(let id): DocView(id: id)
        case .activity(let id): ActivityDetail(id: id)
        }
    }
}

/// The one list that connects the catalogue with the screens. A unit test checks that every entry has one.
struct FeatureView: View {
    var id: String
    static let known: Set<String> = [
        "ski", "skiday", "skihistory", "skicompare", "skicoach", "skicrew", "skisetup",
        "run", "runplan", "strength", "reps", "pose", "jump", "sportarchive",
        "lab", "monitor", "studio", "memos", "translate", "music",
        "homework", "timetable", "exams", "grades", "reader", "documents", "pdf", "cards", "rhetoric", "notes",
        "bookings", "import", "report", "goals", "accounts", "recurring", "markets", "paper", "deals",
        "transit", "maps", "compass", "flights", "hud", "sensors", "vision", "measure",
        "planner", "tasks", "routines", "products", "meals", "wardrobe", "outfits", "care", "posture", "balance",
        "browser", "vault", "alarm", "privacy", "backup", "contacts",
        "reaction", "aim", "memory", "attention", "periphery", "math", "rhythm", "reading", "shorttraining",
        "terms", "deadlines", "duties", "questions", "talks", "knowledge",
        "ideas", "projects", "bridge", "settings", "jarvis", "automation",
    ]

    var body: some View {
        switch Feature.find(id)?.module {
        case .alpine: alpine
        case .athlete: athlete
        case .audio: audio
        case .academy: academy
        case .finance: finance
        case .explore: explore
        case .life: life
        case .shield: shield
        case .cognitive: CognitiveScreen(id: id)
        case .legal: legal
        case .operations: operations
        default: central
        }
    }

    @ViewBuilder private var alpine: some View {
        switch id {
        case "ski": SkiView()
        case "skiday": SkiDayView()
        case "skihistory": ActivityView()
        case "skicompare": SkiCompareView()
        case "skicoach": CoachView()
        case "skicrew": CrewView()
        default: SkiSetupView()
        }
    }
    @ViewBuilder private var athlete: some View {
        switch id {
        case "run": RunView()
        case "runplan": RunPlanView()
        case "strength": StrengthView()
        case "reps": RepsView()
        case "pose": PoseView()
        case "jump": VideoLabView()
        default: SportArchiveView()
        }
    }
    @ViewBuilder private var audio: some View {
        switch id {
        case "lab": AudioLabView()
        case "monitor": MonitorView()
        case "studio": StudioView()
        case "memos": MemosView()
        case "translate": TranslateView()
        default: MusicView()
        }
    }
    @ViewBuilder private var academy: some View {
        switch id {
        case "homework": HomeworkView()
        case "timetable": TimetableView()
        case "exams": ItemList(form: .exam)
        case "grades": GradesView()
        case "reader": ReaderView()
        case "documents": DocumentsView()
        case "pdf": PDFPickView()
        case "cards": CardsView()
        case "rhetoric": RhetoricView()
        default: ItemList(form: .note)
        }
    }
    @ViewBuilder private var finance: some View {
        switch id {
        case "bookings": BookingsView()
        case "import": BankImportView()
        case "report": FinanceReportView()
        case "goals": GoalsView()
        case "accounts": ItemList(form: .account)
        case "recurring": RecurringView()
        case "markets": MarketsView()
        case "paper": PaperView()
        default: DealsView()
        }
    }
    @ViewBuilder private var explore: some View {
        switch id {
        case "transit": TransitView()
        case "maps": MapsView()
        case "compass": CompassView()
        case "flights": FlightsView()
        case "hud": HUDView()
        case "sensors": SensorLabView()
        case "vision": VisionLabView()
        default: MeasureView()
        }
    }
    @ViewBuilder private var life: some View {
        switch id {
        case "planner": PlannerView()
        case "tasks": ItemList(form: .task)
        case "routines": RoutinesView()
        case "products": ProductsView()
        case "meals": ItemList(form: .meal)
        case "wardrobe": ItemList(form: .clothing)
        case "outfits": OutfitsView()
        case "care": ItemList(form: .care)
        case "posture": PostureView()
        default: BalanceView()
        }
    }
    @ViewBuilder private var shield: some View {
        switch id {
        case "browser": BrowserView()
        case "vault": VaultView()
        case "alarm": AlarmView()
        case "privacy": PrivacyView()
        case "backup": BackupView()
        default: ContactsView()
        }
    }
    @ViewBuilder private var legal: some View {
        switch id {
        case "terms": TermsView()
        case "deadlines": ItemList(form: .deadline)
        case "duties": ItemList(form: .duty)
        case "questions": ItemList(form: .question)
        case "talks": ItemList(form: .talk)
        default: KnowledgeView()
        }
    }
    @ViewBuilder private var operations: some View {
        switch id {
        case "ideas": IdeasView()
        case "projects": ProjectsView()
        default: BridgeView()
        }
    }
    @ViewBuilder private var central: some View {
        switch id {
        case "settings": AppSettingsView()
        case "automation": AutomationView()
        case "jarvis": JarvisView(embedded: true)
        default: EmptyNote(icon: "questionmark.folder", title: "Nicht gefunden", text: "Diese Funktion gibt es nicht mehr. Gehe zurück und wähle eine andere.")
        }
    }
}
