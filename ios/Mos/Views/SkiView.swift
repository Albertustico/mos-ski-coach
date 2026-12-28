import MosCoach
import MosCoachCore
import MosBLE
import MosFusion
import MosMap
import SwiftUI

/// Live screen: large numbers, usable with gloves.
struct SkiView: View {
    @Environment(AppModel.self) private var model
    @State private var inspect = false
    @State private var confirmStop = false

    @State private var settings = false
    @State private var options = false
    @State private var overview = false

    var body: some View {
        VStack(spacing: 8) {
            header
            ScrollView {
                VStack(spacing: 14) {
                    if !model.active {
                        CreditedMap(track:model.track,fit:true,colour:model.usesPhone ? .speed : .edge)
                            .frame(height:210)
                            .overlay(alignment:.topLeading) {
                                Button { overview = true } label: { RiderPortrait(size:52) }
                                    .padding(12).accessibilityLabel("Score history")
                            }
                            .clipShape(RoundedRectangle(cornerRadius:26,style:.continuous))
                        source
                    } else if model.usesPhone { phoneNumbers } else { numbers }
                    if model.paused { PauseNotice() }
                    if model.active && !model.usesPhone && model.live.mountDoubt { MountDoubt() }
                    if let p = model.live.prediction, !model.usesPhone, !model.live.stale {
                        HStack {
                            Value(title: "Turn",value: p.style?.title ?? "--",size: 17)
                            if let snow = p.terrainLabel {
                                Value(title: "Snow",value: snow,size: 17)
                            }
                        }
                    }
                    if model.usesPhone { PhoneCoach() } else { coachCard }
                    if !model.assistant.message.isEmpty || !model.lastCue.isEmpty {
                        Text(model.assistant.message.isEmpty ? model.lastCue : model.assistant.message)
                            .font(MosFont.of(16,.medium)).frame(maxWidth: .infinity,alignment: .leading)
                    }
                    if !model.active {
                        VStack(alignment: .leading,spacing: 8) {
                            Label("Ask the coach", systemImage: "waveform").font(MosFont.of(18,.semibold))
                            Text(MosVoice.language == .german ? "Tap the microphone and ask in German, for example “Wie war meine letzte Abfahrt?” or “Warum war sie niedriger?”"
                                 : "Tap the microphone and ask in English, for example “How was my last run?” or “Why was it lower?”")
                                .font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                        }.frame(maxWidth: .infinity,alignment: .leading).padding(14)
                    } else {
                        if model.usesPhone {
                            VStack(spacing: 0) {
                                ZStack {
                                    if model.phoneLeanAvailable { CurveTrail(rolls: model.rolls) }
                                    SkierFigure(left: nil, right: nil).frame(width: 290,height: 160)
                                }
                                Text("The line is your estimated lean. Skis and body are not measured with the iPhone.")
                                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                                    .padding(.horizontal, 18).padding(.vertical, 12)
                            }.frame(maxWidth: .infinity).instrumentCard()
                        } else {
                            MotionLiveCard(live: model.live, phone: false, problem: motionProblem)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button { model.listen() } label: {
                    Image(systemName: model.assistant.listening ? "waveform" : "mic.fill")
                        .font(.system(size: 29,weight: .semibold)).frame(width: 82,height: 76)
                        .foregroundStyle(model.assistant.listening ? Color.white : MosColor.text)
                        .background(model.assistant.listening ? MosColor.iceBlue : MosColor.card,
                                    in: RoundedRectangle(cornerRadius: 24))
                }.accessibilityLabel(model.assistant.listening ? "Finish question" : "Ask the coach")
                if model.active {
                    Button { model.togglePause() } label: {
                        Image(systemName: model.paused ? "play.fill" : "pause.fill").font(.system(size: 28, weight: .semibold)).frame(width: 82, height: 76)
                            .foregroundStyle(model.paused ? Color.white : MosColor.text)
                            .background(model.paused ? MosColor.navy : MosColor.card, in: RoundedRectangle(cornerRadius: 24))
                    }.accessibilityLabel(model.paused ? "Resume recording" : "Pause recording")
                }
                startButton(compact: true)
            }
        }
        .frame(maxWidth:760)
        .padding(.horizontal,16).padding(.top,18).padding(.bottom,8)
        .frame(maxWidth:.infinity).background(MosColor.background)
        .foregroundStyle(MosColor.text).presentationDragIndicator(.visible)
        .onDisappear { model.assistant.finish(cancel: true) }
        .onChange(of: model.usesPhone) { _, phone in if phone && model.mode == .challenge { model.mode = .flow } }
        .sheet(isPresented:$inspect) {
            IQDetail(title:"Last turn",quality:model.latestTurn?.quality,rows:model.latestTurn.map { [$0] } ?? [],single:true)
        }
        .overlay { if model.asksForSource { SensorsMissing { settings = true } } else if model.asksToSecure != nil { DatabaseMissing() } }
        .sheet(isPresented: $overview) { HomeView() }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: $options) { coachOptions.presentationDetents([.large]).presentationDragIndicator(.visible).presentationCornerRadius(30) }
        .confirmationDialog("End recording?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop", role: .destructive) { model.toggleSession() }
            Button("Keep skiing", role: .cancel) {}
        }
        .sheet(item: Binding(get: { model.report }, set: { model.report = $0 })) { ReportView(report: $0) }
    }

    private var header: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.paused ? "Paused" : model.active ? model.live.state.title : "Ready").font(MosFont.of(24, .bold))
                Text(status).font(MosFont.of(13)).foregroundStyle(ready ? MosColor.secondary : MosColor.warning)
            }
            Spacer()
            Button { overview = true } label: {
                Image(systemName: "chart.bar").font(.title2).frame(width: 50,height: 60)
            }.accessibilityLabel("Score history")
            Button { settings = true } label: {
                Image(systemName: "gearshape").font(.title2).frame(width: 56,height: 60)
            }.accessibilityLabel("Settings")
            Button { model.muted.toggle() } label: {
                Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(model.muted ? MosColor.warning : MosColor.text)
                    .frame(width: 60, height: 60)
                    .background(MosColor.card, in: Circle())
            }
            .accessibilityLabel(model.muted ? "Unmute coach" : "Mute coach")
        }
    }

    private var numbers: some View {
        let l = model.live
        return VStack(spacing: 12) {
            HStack {
                gauge(.left, l.signedLeft)
                Divider()
                gauge(.right, l.signedRight)
            }.padding(16).instrumentCard()
            HStack {
                Value(title: "km/h", value: l.knownSpeed.map { Show.int($0 * 3.6) } ?? "--", size: 36)
                if !model.hidesScores { Button { inspect = true } label: {
                    VStack(spacing: 2) {
                        IQDial(score:l.score?.value,size:86)
                        // the score of a run needs 8 reliable turns in a row
                        if l.score == nil && !model.usesPhone { Text("\(l.scoreTurns) of 8 turns").font(MosFont.of(10)).foregroundStyle(MosColor.secondary) }
                    }
                }
                    .buttonStyle(.plain).accessibilityLabel("Open score details") }
                Value(title: "GPS", value: model.gpsOK ? "OK" : "--", size: 22)
            }
            if model.active {
                HStack {
                    Value(title: "Transition", value: l.motion.transitionMS.map { "\($0) ms" } ?? "--", size: 17)
                    Value(title: "Symmetry", value: l.motion.symmetry.map { "\($0) %" } ?? "--", size: 17)
                    Value(title: "Pitch (est.)", value: l.prediction?.grade.map { Show.int($0) + "°" } ?? "--", size: 17)
                }
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Value(title: "Time", value: Show.time(model.recordingTime(at: c.date)), size: 20)
                }
                .frame(height: 44)
                Value(title: "Turns", value: "\(l.turnsTotal)", size: 20)
                Value(title: "Vert", value: Show.height(l.descent), size: 20)
                Value(title: "Distance", value: Show.distance(l.distance), size: 20)
            }
        }
    }

    private var phoneNumbers: some View {
        let l = model.live
        return VStack(spacing: 12) {
            HStack {
                Value(title: "Lean (est.)", value: model.phoneLeanAvailable ? "\(Show.int(abs(l.roll)))°" : "--", size: 44, color: MosColor.text)
                Value(title: "km/h", value: (model.phoneSpeedAvailable ? l.knownSpeed : nil).map { Show.int($0 * 3.6) } ?? "--", size: 44)
                Value(title: "Turns", value: "\(l.turnsTotal)", size: 44)
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Value(title: "Time", value: Show.time(model.recordingTime(at: c.date)), size: 20)
                }
                .frame(height: 44)
                Value(title: "G", value: model.active && !model.paused && !l.stale ? Show.decimal(l.g) : "--", size: 20)
                Value(title: "Vert", value: Show.height(l.descent), size: 20)
                Value(title: "Distance", value: Show.distance(l.distance), size: 20)
            }
        }
    }

    private var source: some View {
        HStack(spacing: 8) {
            ForEach([true,false],id: \.self) { phone in
                Button(phone ? "iPhone" : "Boot sensors") { model.prefer(phone: phone) }
                    .buttonStyle(BigButtonStyle(filled: model.prefersPhone == phone))
            }
        }
    }

    private var coachCard: some View {
        VStack(alignment: .leading,spacing: 8) {
            Button { options = true } label: { VStack(spacing: 8) {
                if model.mode == .pro { LevelProgress() }
                HStack {
                    VStack(alignment: .leading,spacing: 3) {
                        Text(model.mode.menuTitle).font(MosFont.of(20,.semibold))
                        Text(model.mode == .track ? "No audio" : model.usesPhone ? "iPhone, rhythm only" : model.liveAudio ? "Audio while skiing" : "Audio on the lift")
                            .font(MosFont.of(15)).foregroundStyle(MosColor.text)
                    }
                    Spacer()
                    Image(systemName: "slider.horizontal.3").font(.title2)
                }.frame(minHeight: 60).contentShape(Rectangle())
            }.contentShape(Rectangle()) }
            if !model.usesPhone {
                if let skew = model.skew, skew > 0.03 { Text("Sensors are more than 30 ms apart. The coach is paused.").foregroundStyle(MosColor.warning) }
                Text(model.programDetail).font(MosFont.of(15))
            }
        }.padding(16).instrumentCard()
    }

    private var coachOptions: some View {
        VStack {
            Button("Done") { options = false }.buttonStyle(BigButtonStyle()).padding(.horizontal,16)
            ProgramView()
        }.padding(.top,18).background(MosColor.background)
    }

    /// The edge angle of a boot, nil unless its sensor is measuring right now.
    private func measured(_ side: Side, _ degrees: Double) -> Double? {
        let sensor = model.sensors[side]
        let valid = !model.usesPhone && sensor?.connected == true && model.active && !model.paused && model.live.t > 0 && !model.live.stale
            && sensor?.imuError == false && model.sensorProblem == nil && degrees.isFinite
        return valid ? degrees : nil
    }

    private func gauge(_ side: Side, _ degrees: Double) -> some View {
        let sensor = model.sensors[side]
        let online = sensor?.connected == true
        return EdgeGauge(name: side == .left ? "Left" : "Right",
                         angle: measured(side, degrees), battery: sensor?.batteryReading(at: MosClock.now).currentPercent,
                         temperature: online ? sensor?.temperature : nil,
                         source: sensor?.firmware == "2.2" ? "ESP32" : "IMU")
    }

    /// Reason why the live picture shows no angles.
    private var motionProblem: String? {
        if model.paused { return "Recording paused" }
        if let p = model.sensorProblem { return p }
        if model.sensors.values.contains(where: { $0.connected && $0.imuError }) { return "Sensor error. Check sides and firmware." }
        return connected == 2 ? nil : "\(connected) of 2 sensors connected"
    }

    private var connected: Int { Side.allCases.filter { model.sensors[$0]?.connected == true }.count }
    private var ready: Bool { model.problem == nil && (model.usesPhone || connected == 2 && model.sensorProblem == nil) }
    private var status: String {
        if let p = model.problem { return p }
        if model.paused { return "Nothing is recorded" }
        if model.sensors.values.contains(where:{ $0.connected && $0.imuError }) { return "Sensor error. Check sides and firmware." }
        if model.usesPhone {
            if model.active && model.live.stale { return "No motion data from the iPhone. Turns are not detected." }
            if model.active { return "The iPhone is recording. Lock the screen and put it away." }
            return model.offersSensors ? "The iPhone records. Both boot sensors are connected too." : "Press START, then put the iPhone in your thigh pocket"
        }
        if let p = model.sensorProblem { return p }
        guard connected == 2 else { return "\(connected) of 2 sensors connected" }
        guard model.active else { return "Both sensors connected" }
        if model.live.stale { return "No current sensor data" }
        if model.live.mountDoubt { return "Calibrate again. Turns are not scored." }
        guard let slow = model.live.calibration.values.min(by: { $0.progress < $1.progress }), slow.progress < 1 else {
            return "Calibrated"
        }
        // measured, but a remembered mounting still has to be confirmed: that asks for something, a percentage does not
        if slow.progress >= 0.95 { return slow.text }
        return "Calibrating \(Show.int(slow.progress * 100)) %"
    }

    private func startButton(compact: Bool) -> some View {
        Button {
            if model.active { confirmStop = true } else if !RawDataCleaner.shared.working, model.startWaits == nil { model.toggleSession() }
        } label: {
            Text(model.active ? "STOP" : model.isSaving ? "SAVING" : RawDataCleaner.shared.working || model.startWaits != nil ? "WAIT" : "START")
                .font(MosFont.of(26, .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: compact ? .infinity : 120, minHeight: compact ? 76 : 120)
                .background(model.active ? MosColor.recording : MosColor.iceBlue, in: RoundedRectangle(cornerRadius: compact ? 28 : 60, style: .continuous))
                .opacity(!model.active && model.startWaits != nil ? 0.5 : 1)
        }
        .disabled(!model.active && model.startWaits != nil)
        .accessibilityHint(model.active ? "" : model.startWaits ?? "")
    }
}

/// Glowing line of the last seconds, newest at the skier, older ones move up.
struct CurveTrail: View {
    var rolls: [Double]

    var body: some View {
        Canvas { ctx, size in
            guard rolls.count > 1 else { return }
            let bottom = size.height * 0.75
            let step = bottom / 120
            var path = Path()
            for (i, r) in rolls.reversed().enumerated() {
                let side = CGFloat(max(min(r, 70), -70) / 70)
                let p = CGPoint(x: size.width / 2 + side * size.width * 0.4, y: bottom - CGFloat(i) * step)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            let shade = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [MosColor.teal, MosColor.glacier.opacity(0)]),
                startPoint: CGPoint(x: 0, y: bottom), endPoint: .zero)
            ctx.drawLayer { glow in
                glow.addFilter(.blur(radius: 12))
                glow.stroke(path, with: shade, style: StrokeStyle(lineWidth: 16, lineCap: .round, lineJoin: .round))
            }
            ctx.stroke(path, with: shade, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Own simple figure made of rounded bars, seen from behind. Only the skis move, because only the boots are measured.
/// A ski without a measurement lies flat and grey.
struct SkierFigure: View {
    var left: Double?
    var right: Double?

    private static func limb(_ c: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ width: CGFloat, _ color: Color) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    var body: some View {
        Canvas { ctx, size in
            // drawn 150 wide in the middle
            let w: CGFloat = 150, h = size.height
            var ctx = ctx
            ctx.translateBy(x: (size.width - w) / 2, y: 0)
            let hip = CGPoint(x: w * 0.5, y: h * 0.52)
            let chest = CGPoint(x: w * 0.5, y: h * 0.28)
            for isRight in [false, true] {
                let sign: CGFloat = isRight ? 1 : -1
                let foot = CGPoint(x: w * (0.5 + 0.1 * sign), y: h * 0.86)
                let hand = CGPoint(x: w * (0.5 + 0.28 * sign), y: h * 0.44)
                Self.limb(ctx, hip, foot, 13, MosColor.grey)
                Self.limb(ctx, chest, hand, 9, MosColor.grey)
                let angle = isRight ? right : left
                var ski = ctx
                ski.translateBy(x: foot.x, y: foot.y + 8)
                ski.rotate(by: .degrees(max(-90, min(90, angle ?? 0))))
                Self.limb(ski, CGPoint(x: -13, y: 0), CGPoint(x: 13, y: 0), 6, angle == nil ? MosColor.line : MosColor.iceBlue)
            }
            Self.limb(ctx, hip, chest, 24, MosColor.grey)
            let head = CGRect(x: w * 0.5 - 14, y: h * 0.06, width: 28, height: 30)
            ctx.fill(Path(ellipseIn: head), with: .color(MosColor.grey))
        }
        .accessibilityHidden(true)
    }
}

extension AppModel {
    var programDetail: String {
        switch mode {
        case .track: return "Recording without audio"
        case .active:
            guard let target = flowCoach.targetText else { return "Baseline \(flowCoach.count) of 10 turns" }
            return (flowCoach.focusName ?? "") + " \(target), streak \(streak.count)"
        case .flow: return "The first valid run sets your baseline. Then one tip on the lift."
        case .restart: return "Choose a familiar slope. Balance and parallel skis."
        case .monitor:
            if monitorIQ { return hidesScores ? "Silent in focus mode" : "\(ScoreName.title) of each turn" }
            if targetStyle == .monitor { return metric.label }
            let value = targetStyle == .fixed ? fixedGoal : focusTarget.target
            return metric.label + ", " + (value.map { "target " + metric.text($0) } ?? "calibrating") + ", streak \(streak.count)"
        case .pro:
            if card != nil { return "Skill level \(training.level) of 30: \(training.hitCount) hits in \(training.hits.count) turns, 16 of 20 needed" + (training.lastSkip.map { ". Last turn not counted: \($0.text)." } ?? "") }
            return "\(exercise.rawValue), drill level \(window.level) of 20: \(window.hits) hits in \(window.window.count) turns"
        case .beat: return beat.period.map { String(format:"Beat %.2f s",$0) } ?? "Five even turns to start"
        case .challenge:
            if countdown > 0 && challenge.start != nil { return "Starts in \(countdown)" }
            if challenge.isOver, challenge.score == nil { return "Fewer than 5 turns in 30 s, not rated" }
            if legacyGoal == "Even Edges" { return "30 s, edges " + (challenge.edgeMatch.map { "\($0) % alike" } ?? "--") }
            if let result = challenge.score { return "\(result) % even" + (hidesScores ? "" : ", best \(bestConsistency) %") }
            return hidesScores ? "30 seconds" : "30 seconds, best \(bestConsistency) % even"
        }
    }
}

struct ProgramView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Screen(title:"Training") {
            Card { Text(model.mode.menuTitle).font(MosFont.of(17,.medium)); Text(model.programDetail).foregroundStyle(MosColor.secondary) }
            if model.usesPhone { Text("Technique programs need both boot sensors. The iPhone alone only records the run.") }
            ForEach(SkiMode.primary,id:\.self) { mode in
                Button {
                    model.mode = mode
                } label: {
                    ModeTile(mode: mode, selected: mode == model.mode)
                }.buttonStyle(.plain)
                .accessibilityAddTraits(mode == model.mode ? .isSelected : [])
                if model.mode == mode {
                    if mode == .flow { Toggle("Regular tips",isOn:$model.liveAudio) }
                    if mode == .active {
                        Picker("Focus",selection:$model.axis) {
                            Text("Recommended").tag(nil as SkillAxis?)
                            ForEach(SkillAxis.allCases,id:\.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                        }
                    }
                    if mode == .monitor {
                        Toggle("\(ScoreName.title) of each turn", isOn:$model.monitorIQ)
                        ForEach(Metric.allCases,id:\.self) { metric in
                            Button(metric.label) { model.monitorIQ = false; model.targetStyle = .monitor; model.metric = metric }.buttonStyle(BigButtonStyle(filled:!model.monitorIQ && model.metric == metric))
                        }.padding(.leading,16)
                    }
                    if mode == .pro {
                        LevelProgress()
                        if model.card == nil { LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:5)) {
                            ForEach(1...20,id:\.self) { n in
                                Button { model.selectLevel(n) } label: {
                                    Text(String(n)).font(MosFont.number(17)).frame(maxWidth:.infinity,minHeight:48)
                                        .foregroundStyle(n == model.window.level ? Color.white : MosColor.text)
                                        .background(n == model.window.level ? MosColor.iceBlue : MosColor.card,in:Capsule())
                                }
                            }
                        } }
                        ForEach(Exercise.allCases,id:\.self) { item in
                            Button(item.rawValue) { model.card = nil; model.exercise = item }.buttonStyle(BigButtonStyle(filled:model.card == nil && model.exercise == item))
                        }.padding(.leading,16)
                        if let card = model.card { Text(card.tip); Text(card.basis) } else { ForEach(model.exercise.steps,id:\.self) { Text($0) } }
                        Text("16 hits in 20 valid turns unlock the next level.")
                    }
                    if mode != .track && mode != .flow && mode != .restart {
                        Toggle("Audio during turns",isOn:$model.liveAudio).frame(minHeight:48)
                    }
                }
            }
            DisclosureGroup("Custom feedback") {
                Toggle("\(ScoreName.title) only",isOn:$model.scoreOnly)
                Toggle("Lifts only",isOn:$model.liftOnly)
                Toggle("Peak edge angles",isOn:$model.reportAngles)
                Toggle("Max speed",isOn:$model.reportSpeed)
            }
            DisclosureGroup("Legacy Mode") {
                ForEach([SkiMode.beat,.challenge,.restart],id:\.self) { item in
                    Button(item.rawValue) { model.mode = item; if item == .beat { model.rhythmIntro() } }
                        .buttonStyle(BigButtonStyle(filled:model.mode == item))
                }
                Text(model.programDetail)
                if !model.hidesScores {
                    Text("98 % symmetry, best \(model.symBest) %")
                    Text("10 controlled turns with even edges, streak \(model.evenChain), best \(model.evenBest)")
                    Text("30 s Rhythm & Carve, best \(model.bestConsistency) %")
                }
            }
            Picker("Music",selection:$model.music) {
                Text("Other app").tag(0)
                ForEach(BeatTrack.allCases,id:\.self) { Text($0.title).tag($0.rawValue) }
            }
            Picker("Coach audio",selection:Binding(get:{ model.muted ? 2 : model.liveAudio ? 1 : 0 },set:{ n in
                model.muted = n == 2
                if n == 1 && (model.mode == .track || model.mode == .restart) { model.mode = .monitor }
                model.liveAudio = n == 1
            })) {
                Text("Lift only").tag(0)
                Text("Live").tag(1)
                Text("Off").tag(2)
            }.pickerStyle(.segmented)
            Button("Test voice and music ducking") { model.testVoice() }.buttonStyle(BigButtonStyle()).disabled(model.voiceTestBlock != nil)
            if let block = model.voiceTestBlock { Text(block).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            Toggle("Mute",isOn:$model.muted).frame(minHeight:48)
            Text("\(ScoreName.title) is experimental. All angles are estimates from boot motion. There is no pressure sensor.")
            Button("Hear a summary of the last run") { model.respond(to:.lastRun) }.buttonStyle(BigButtonStyle())
        }.tint(MosColor.iceBlue).foregroundStyle(MosColor.text)
    }
}

/// Level and window of what is practised now: the chosen card, or the exercise.
struct LevelProgress: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let hits = model.card == nil ? model.window.window : model.training.hits
        VStack(alignment:.leading,spacing:9) {
            HStack {
                VStack(alignment:.leading,spacing:2) {
                    Text(model.practice.title).font(.headline)
                    Text(model.card == nil ? "Drill level \(model.window.level) of 20" : "Skill level \(model.training.level) of 30").font(.subheadline)
                }
                Spacer()
                Text("\(hits.filter { $0 }.count) of 20, target 16").monospacedDigit()
            }
            HStack(spacing:3) {
                ForEach(0..<20,id:\.self) { i in
                    Capsule().fill(i < hits.count ? (hits[i] ? MosColor.teal : MosColor.warning) : MosColor.tile)
                        .frame(height:i == 15 ? 18 : 12)
                }
            }.animation(.spring(response:0.3,dampingFraction:0.9),value:hits)
        }.padding(.vertical,6)
    }
}
