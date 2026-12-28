import MosBLE
import MosCoachCore
import MosFusion
import MosMap
import SwiftUI

/// Map with floating controls. Ready state and recording share the same layout.
struct SkiScreen: View {
    enum Start { case none, modes, focus, coaching, metrics, sensors, cockpit }
    private enum Sheet: String, Identifiable {
        case modes, focus, metric, cockpit, programs, layers, studio
        var id: String { rawValue }
    }
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("lightMap") private var light = true
    @AppStorage("speedPath") private var speed = false
    let index: SeasonIndex
    let start: Start
    /// Back to Home, or to a page under More.
    let leave: (MorePage?) -> Void
    @State private var sheet: Sheet?
    @State private var section = SkiPanel.Section.activity
    @State private var tall = false
    @State private var expanded = false
    @State private var tilted = false
    @State private var recenter = 0
    @State private var stop = false
    @State private var camera = false
    @GestureState private var pull: CGFloat = 0

    /// Height of the closed panel above the home indicator, so that it starts at y 447 on the iPhone 13 mini.
    private static let closed: CGFloat = 331

    var body: some View {
        GeometryReader { geo in screen(geo.size.height) }
            .foregroundStyle(MosColor.text)
            .onAppear {
                switch start {
                case .modes: sheet = .modes
                case .focus: sheet = .focus
                case .coaching: section = .coaching
                case .metrics: sheet = .metric
                case .sensors: model.asksForSource = true
                case .cockpit: sheet = .cockpit
                case .none: if model.mode == .pro { section = .coaching }
                }
                #if DEBUG
                if UserDefaults.standard.string(forKey: "review") == "90" { tall = true }
                #endif
            }
            .fullScreenCover(isPresented: page(.modes)) {
                if model.usesPhone { PhoneOptions() }
                else { ModePicker(report: SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline)) }
            }
            .fullScreenCover(isPresented: page(.focus)) { FocusPicker(index: index) }
            .sheet(item: Binding(get: { sheet == .modes || sheet == .focus ? nil : sheet }, set: { sheet = $0 })) { item in
                switch item {
                case .modes, .focus: EmptyView()
                case .metric: MetricPicker(report: SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline))
                case .cockpit: SkiView()
                case .programs: ProgramView().padding(.top, 16).background(MosColor.background).presentationDragIndicator(.visible)
                case .layers: NavigationStack { MapPage().environment(\.pageRoot, true).toolbar { Button("Done") { sheet = nil } } }.presentationDetents([.medium, .large])
                case .studio: NavigationStack { AnalysisStudio().pageTitle("", root: true).toolbar { Button("Done") { sheet = nil } } }
                }
            }
            .fullScreenCover(isPresented: $camera) { TelemetryCamera() }
            .confirmationDialog("End recording?", isPresented: $stop, titleVisibility: .visible) {
                Button("Stop", role: .destructive) { if model.active { model.toggleSession() } }
            }
            .sensoryFeedback(.impact, trigger: model.active)
    }

    private func page(_ item: Sheet) -> Binding<Bool> {
        Binding(get: { sheet == item }, set: { if !$0 && sheet == item { sheet = nil } })
    }

    private func screen(_ height: CGFloat) -> some View {
        let low = min(Self.closed, height * 0.7)
        let panelHeight = min(height, max(low * 0.75, (tall ? height : low) - pull))
        return ZStack(alignment: .bottom) {
            MosMapView(track: model.track, tilted: tilted, follow: model.active, styleVersion: model.maps.version)
                .dayStyle(light).colour(speed || model.usesPhone ? .speed : .edge).id("\(light)-\(recenter)").ignoresSafeArea()
            VStack(spacing: 0) {
                if expanded {
                    HStack { round("chevron.left", "Back") { withAnimation(.spring(duration: 0.35)) { expanded = false } }; Spacer() }.padding(.horizontal, 15)
                } else { header.padding(.horizontal, 15) }
                Spacer(minLength: 0)
                mapButtons
                if expanded { HStack { MapCredit(); Spacer(minLength: 0); if model.track.count > 1 { MapLegend(speed: speed || model.usesPhone) } } } else { Color.clear.frame(height: low) }
            }.frame(maxWidth: 620)
            if !expanded {
                Color.black.opacity(0.4 * Double(max(0, panelHeight - low) / max(1, height - low))).ignoresSafeArea()
                    .allowsHitTesting(tall).onTapGesture { withAnimation(.spring(duration: 0.4)) { tall = false } }.accessibilityHidden(true)
                panel(panelHeight).frame(maxWidth: 620)
            }
            if model.asksForSource && sheet != .cockpit { SensorsMissing { leave(.diagnostics) }.transition(.opacity) }
            if model.asksToSecure != nil && sheet != .cockpit { DatabaseMissing().transition(.opacity) }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 26) {
            HStack(spacing: 2) {
                Button { leave(nil) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28)
                        .background(MosColor.background, in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Back to Home")
                if model.active { Circle().fill(model.paused ? MosColor.grey : MosColor.recording).frame(width: 9, height: 9).padding(.leading, 6) }
                Text(model.paused ? "Paused" : model.active ? "Recording" : "Ski").font(MosFont.of(19.5, .medium)).padding(.leading, 8)
                Spacer(minLength: 0)
                Button { if model.active { camera = true } else { sheet = .studio } } label: { Image(systemName: "video").font(.system(size: 17)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(model.active ? "Film with live values" : "Video studio")
                Menu {
                    Button("Live cockpit", systemImage: "gauge.with.needle") { sheet = .cockpit }
                    Button(model.usesPhone ? "Timing exercises" : "Training and challenges", systemImage: "medal") { sheet = model.usesPhone ? .modes : .programs }
                    Button("Audio coaching", systemImage: "waveform") { leave(.audio) }
                    Button(model.muted ? "Unmute coach" : "Mute coach", systemImage: model.muted ? "speaker.wave.2" : "speaker.slash") { model.muted.toggle() }
                    FocusModeButton()
                    Button("Map style", systemImage: "map") { sheet = .layers }
                    Button("Calibration and diagnostics", systemImage: "gyroscope") { leave(.diagnostics) }
                } label: { Image(systemName: "gearshape").font(.system(size: 18)).frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Settings")
                Button { leave(.hardware) } label: { equipment }.accessibilityLabel("Equipment, " + SensorPair.status(model))
            }
            HStack(spacing: 8) {
                if model.usesPhone {
                    pill(model.mode == .track ? "Track · iPhone" : model.phoneExercise.title) { sheet = .modes }
                } else {
                pill(model.mode.menuTitle, mode: model.mode) { sheet = .modes }
                if model.mode == .pro { pill(model.discipline.rawValue, discipline: model.discipline) { sheet = .focus }.frame(width: 125) }
                if model.mode == .active { pill(model.axis?.rawValue.capitalized ?? "Recommended") { sheet = .metric }.frame(width: 125) }
                if model.mode == .monitor { pill(model.monitorIQ ? ScoreName.title : model.metric.label) { sheet = .metric }.frame(width: 125) }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 21).padding(.bottom, 20)
        .floatingGlass(RoundedRectangle(cornerRadius: 43, style: .continuous))
        .padding(.top, 11)
        // a bar over the map: the largest sizes would leave no map on a small iPhone
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var equipment: some View {
        let count = SensorPair.connected(model)
        // the weaker of the current values, old ones do not stand here
        let readings = model.sensors.values.map { $0.batteryReading(at: MosClock.now) }
        let battery = readings.compactMap(\.currentPercent).min()
        return HStack(spacing: 8) {
            if model.usesPhone {
                Image(systemName: "iphone").font(.system(size: 20))
            } else {
                SensorPair().overlay(alignment: .topTrailing) {
                    Image(systemName: count == 2 ? "checkmark.circle.fill" : "exclamationmark.circle.fill").font(.system(size: 12))
                        .foregroundStyle(.white, count == 2 ? Color(hex: 0x1E9E5A) : MosColor.warning).offset(x: 5, y: -5)
                }
                if let battery {
                    Image(systemName: "battery.\(min(4, max(0, (battery + 12) / 25)) * 25)percent").font(.system(size: 18))
                        .foregroundStyle(readings.contains(where: \.warns) ? MosColor.warning : Color(hex: 0x1E9E5A))
                }
            }
        }.frame(minWidth: 48, minHeight: 44).contentShape(Rectangle())
    }

    private func pill(_ text: String, mode: SkiMode? = nil, discipline: Discipline? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let discipline { DisciplineIcon(discipline: discipline, size: 24) } else if let mode { ModeIcon(mode: mode, size: 20) }
                Text(text).font(MosFont.of(13, .medium)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 13))
            }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 40).background(MosColor.background, in: Capsule()).padding(.vertical, 2).contentShape(Rectangle())
        }.disabled(model.active && model.mode == .challenge && model.challenge.start != nil)
    }

    /// The focus of the current mode, as in its header pill. Modes without a focus have none.
    private var focus: (text: String, sheet: Sheet)? {
        if model.usesPhone { return nil }
        switch model.mode {
        case .pro: return (model.discipline.rawValue, .focus)
        case .active: return (model.focusMetric?.label ?? model.axis?.rawValue.capitalized ?? "Recommended", .metric)
        case .monitor: return (model.monitorIQ ? ScoreName.title : model.metric.label, .metric)
        default: return nil
        }
    }

    /// Sound of the coach and focus value while recording, one tap each. With large type they stand below each other.
    private var quickControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { soundSwitch; focusRow }
            VStack(spacing: 8) { soundSwitch; focusRow }
        }
    }
    private var soundSwitch: some View {
        Button { model.muted.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: model.muted ? "speaker.slash" : "speaker.wave.2").font(.system(size: 15))
                Text(model.muted ? "Audio off" : "Audio on").font(MosFont.of(13, .medium)).lineLimit(1)
            }.padding(.horizontal, 17).frame(maxWidth: .infinity, minHeight: 48).background(MosColor.tile, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel("Coach audio").accessibilityValue(model.muted ? "Off" : "On")
    }
    @ViewBuilder private var focusRow: some View {
        if let focus {
            Button { sheet = focus.sheet } label: {
                HStack(spacing: 8) {
                    Caps("Focus", size: 9)
                    Text(focus.text).font(MosFont.of(13, .medium)).lineLimit(typeSize >= .xLarge ? nil : 1).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12))
                }.padding(.horizontal, 17).frame(maxWidth: .infinity, minHeight: 48).background(MosColor.tile, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel("Focus, " + focus.text)
        }
    }

    // MARK: Map controls

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 17)).frame(width: 44, height: 44).floatingGlass(Circle()) }
            .accessibilityLabel(label)
    }
    private var mapButtons: some View {
        HStack {
            Spacer()
            VStack(spacing: 10) {
                if expanded {
                    round("square.3.layers.3d", "Map style") { sheet = .layers }
                    round(tilted ? "view.2d" : "view.3d", tilted ? "Flat map" : "Tilted map") { tilted.toggle() }
                }
                round("location", "Centre map") { recenter += 1 }
                if !expanded { round("viewfinder", "Expand map") { withAnimation(.spring(duration: 0.35)) { expanded = true } } }
            }
        }.padding(.horizontal, 15).padding(.bottom, 12)
    }

    // MARK: Sheet

    private func panel(_ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            // looks 26 pt high as before, answers to 44 pt
            Capsule().fill(MosColor.grey).frame(width: 42, height: 4).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                .padding(.vertical, -9).zIndex(1)
                .gesture(DragGesture().updating($pull) { drag, state, _ in state = drag.translation.height }
                    .onEnded { drag in
                        withAnimation(.spring(duration: 0.4)) {
                            if drag.predictedEndTranslation.height < -60 { tall = true }
                            if drag.predictedEndTranslation.height > 60 { tall = false }
                        }
                    })
                .onTapGesture { withAnimation(.spring(duration: 0.4)) { tall.toggle() } }
                .accessibilityLabel(tall ? "Collapse panel" : "Expand panel").accessibilityAddTraits(.isButton)
            ScrollView {
                VStack(spacing: 13) {
                    if model.paused { PauseNotice() }
                    if !model.active && !model.usesPhone && SensorPair.connected(model) > 0,
                       let hint = BatteryPreflight(model.sensors, at: MosClock.now).hint {
                        Text(hint).font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if model.offersSensors { sensorsReady }
                    if model.active { LiveNumbers() }
                    // Track records without coaching, so there is nothing to switch.
                    if model.active && model.mode != .track { quickControls }
                    if let recap = model.recap { LastRunCard(recap: recap) }
                    if model.active && !model.usesPhone { DoubtNotice() }
                    if model.active && !model.paused && !model.usesPhone { CalibrationNotice() }
                    if let problem = model.problem ?? (model.usesPhone ? nil : model.sensorProblem ?? (model.active ? model.batteryNotice : nil)) {
                        Text(problem).font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if model.active && !model.paused && model.usesPhone && !model.gpsOK {
                        Text("Waiting for precise GPS. Live timing is paused.").font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning)
                    }
                    if model.active && !model.paused && model.usesPhone && model.live.stale {
                        Text("No motion data from the iPhone. Turns are not detected.").font(MosFont.of(13, .medium)).foregroundStyle(MosColor.warning).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    SkiPanel(index: index, section: $section)
                }.padding(.horizontal, 15).padding(.bottom, 14)
            }
            .scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(MosColor.line).frame(height: 1)
            Group {
                if model.active {
                    HStack(spacing: 10) {
                        Button { withAnimation(.spring(duration: 0.3)) { model.togglePause() } } label: {
                            Label(model.paused ? "RESUME" : "PAUSE", systemImage: model.paused ? "play.circle" : "pause.circle")
                        }.buttonStyle(MainPillStyle(outlined: !model.paused))
                        Button { stop = true } label: { Label("STOP", systemImage: "stop.circle") }.buttonStyle(MainPillStyle(outlined: true)).tint(MosColor.recording)
                    }
                } else {
                    // why START waits: the last day is being saved, or a recording still needs "Save anyway" or "Discard"
                    if let waits = model.startWaits {
                        Text(waits).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                    }
                    Button { begin() } label: {
                        HStack(spacing: 10) {
                            Circle().fill(.white.opacity(0.45)).frame(width: 17, height: 17).padding(3).overlay(Circle().stroke(.white, lineWidth: 1.5))
                            Text(RawDataCleaner.shared.working ? "DELETING RAW DATA" : model.isSaving ? "SAVING" : "START")
                        }
                    }.buttonStyle(MainPillStyle()).disabled(startBlocked).opacity(startBlocked ? 0.5 : 1)
                }
            }.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
        }
        .frame(height: height)
        .background(MosColor.card.shadow(.drop(color: .black.opacity(0.1), radius: 12, y: -3)),
                    in: UnevenRoundedRectangle(topLeadingRadius: 38, topTrailingRadius: 38, style: .continuous))
        .background(alignment: .bottom) { MosColor.card.frame(height: 40).offset(y: 40).ignoresSafeArea() }
        .overlay(alignment: .topLeading) { MapCredit().offset(y: -26).opacity(tall ? 0 : 1) }
    }

    private var startBlocked: Bool { RawDataCleaner.shared.working || model.startWaits != nil }

    private func begin() {
        guard !startBlocked else { return }
        withAnimation(.spring(duration: 0.35)) { model.toggleSession() }
    }

    /// The iPhone stays chosen until the rider taps. That also corrects a choice from an earlier day.
    private var sensorsReady: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Both boot sensors are connected", systemImage: "sensor").font(MosFont.of(16, .medium))
            Text("Alto is set to record with the iPhone, without edge angles and \(ScoreName.title).").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            Button("USE BOOT SENSORS") { withAnimation { _ = model.prefer(phone: false) } }.buttonStyle(MainPillStyle(outlined: true))
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

// `model.live` changes ten times a second. Only these small views read it, so that the map and the panel are not built anew each time.

private struct LiveNumbers: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                Stat(title: "Time", value: Show.time(model.recordingTime(at: clock.date)))
            }
            Stat(title: "Turns", value: String(model.live.turnsTotal))
            Stat(title: "Vert", value: Show.height(model.live.descent))
            Stat(title: "Speed", value: (model.paused || model.usesPhone && !model.gpsOK ? nil : model.live.knownSpeed).map { Show.speed($0) } ?? "--")
        }.padding(.horizontal, 20).frame(minHeight: 62).background(MosColor.tile, in: Capsule())
    }
}
private struct FocusModeButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button(model.focusOnly ? "End focus mode" : "Focus mode, hide scores", systemImage: model.focusOnly ? "eye" : "eye.slash") { model.setFocusOnly(!model.focusOnly) }
            .disabled(!model.canSwitchFocusOnly)
    }
}
private struct DoubtNotice: View {
    @Environment(AppModel.self) private var model
    var body: some View { if model.live.mountDoubt { MountDoubt() } }
}
private struct CalibrationNotice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        // a doubt about the mounting and missing data have their own notices
        let lines = model.live.mountDoubt || model.live.stale ? [] : CalibrationHint.lines(model.live.calibration,
            connected: Set(model.sensors.filter { $0.value.connected }.keys))
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { Text($0).font(MosFont.of(13, .medium)) }
                Text("Turns are scored once both boots are calibrated.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
        }
    }
}

/// The last run at a stop, on the lift and after STOP: score, why it changed, and what to do next. It goes when the next run begins.
struct LastRunCard: View {
    @Environment(AppModel.self) private var model
    let recap: RunRecap
    /// The exercise whose demonstration is open. Looking at it changes nothing.
    @State private var shown: Exercise?
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Caps("Last run · \(recap.run)", size: 11, color: MosColor.text)
                    if let best = recap.best { Label(best, systemImage: "medal").font(MosFont.of(13, .medium)).foregroundStyle(MosColor.deepTeal) }
                }
                Spacer(minLength: 0)
                if let iq = recap.iq { ScoreText(score: iq, size: 26, label: ScoreName.title) }
            }
            if let change = recap.change { Text(change).font(MosFont.of(13, .medium)).lineSpacing(3) }
            if let practice = recap.practice { Text(practice).font(MosFont.of(13, .medium)).lineSpacing(3) }
            if let text = recap.text { Text(text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).lineSpacing(3) }
            if let drill = recap.drill, model.mode != .restart, model.mode != .pro || model.card != nil || model.exercise != drill {
                Button("TRY \(drill.rawValue.uppercased())") { model.acceptDrill(drill) }.buttonStyle(MainPillStyle(outlined: true))
                    .accessibilityHint(drill.instruction)
            }
            if let drill = recap.drill, model.mode != .restart {
                Text("\(drill.rawValue): \(drill.instruction)").font(MosFont.of(13)).lineSpacing(3)
                Button { shown = drill } label: {
                    Label("How do I do it?", systemImage: "play.circle").font(MosFont.of(15, .medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .sheet(isPresented: Binding(get: { shown != nil }, set: { if !$0 { shown = nil } })) {
            if let shown { DrillDetail(exercise: shown) }
        }
    }
}

/// START with boot sensors that are not both connected. Nothing is recorded until the rider has chosen.
struct SensorsMissing: View {
    @Environment(AppModel.self) private var model
    let connect: () -> Void
    private func close() { withAnimation { model.asksForSource = false } }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 17) {
                SensorPair(size: 2)
                Text("Sensors not connected").font(MosFont.of(20, .medium))
                Text("\(SensorPair.connected(model)) of 2 found. Without both sensors there is no \(ScoreName.title) and no technique value.")
                    .font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                Button("CONNECT SENSORS") { close(); connect() }.buttonStyle(MainPillStyle())
                Button("RECORD WITH THE IPHONE") { model.recordOnceWithPhone() }.buttonStyle(MainPillStyle(outlined: true)).disabled(RawDataCleaner.shared.working || model.startWaits != nil)
                Text("The iPhone then measures this recording only. Next time Alto uses the boot sensors again.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                Button(action: close) {
                    Text("Cancel").font(MosFont.of(15, .medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(26).frame(maxWidth: 405).instrumentCard(38).padding(.horizontal, 15).frame(maxHeight: .infinity)
        }
    }
}

/// START without the database. Nothing is recorded until the rider has chosen.
struct DatabaseMissing: View {
    @Environment(AppModel.self) private var model
    private func close() { withAnimation { model.asksToSecure = nil } }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea().onTapGesture(perform: close)
            VStack(spacing: 17) {
                Text("Your runs cannot be opened").font(MosFont.of(20, .medium))
                Text("Alto can still record into its backup. These runs are only secured for now: no best values, levels or trophies until Alto has added them to your runs.")
                    .font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                Button("RECORD TO THE BACKUP") { withAnimation { model.recordSecured() } }.buttonStyle(MainPillStyle()).disabled(RawDataCleaner.shared.working)
                Text("Alto adds them by itself as soon as the database opens again. Your earlier runs are not deleted.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                Button(action: close) {
                    Text("Cancel").font(MosFont.of(15, .medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.padding(26).frame(maxWidth: 405).instrumentCard(38).padding(.horizontal, 15).frame(maxHeight: .infinity)
        }
    }
}

/// The boots read differently in turns to both sides, so a sensor has moved. Turns do not count until it is calibrated again.
struct MountDoubt: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let standing = model.live.state == .pause
        VStack(alignment: .leading, spacing: 13) {
            Label("Calibrate the sensors again", systemImage: "exclamationmark.triangle").font(MosFont.of(16, .medium)).foregroundStyle(MosColor.warning)
            Text("A sensor may have moved on the boot. Your turns are not scored until you calibrate. Stop at the edge of the slope and stand still.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            Button("CALIBRATE NOW") { model.recalibrate() }.buttonStyle(MainPillStyle(outlined: true)).disabled(!standing).opacity(standing ? 1 : 0.45)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
