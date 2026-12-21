import MosCoachCore
import MosFusion
import SwiftUI

/// Live screen: dark, large numbers, usable with gloves.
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
                        CreditedMap(track:model.track,fit:true)
                            .frame(height:210)
                            .overlay(alignment:.topLeading) {
                                Button { overview = true } label: { RiderPortrait(size:52) }
                                    .padding(12).accessibilityLabel("Profil und Saison")
                            }
                            .clipShape(RoundedRectangle(cornerRadius:26,style:.continuous))
                        source
                    } else if model.usesPhone { phoneNumbers } else { numbers }
                    if let p = model.live.prediction, !model.usesPhone {
                        HStack {
                            Value(title: "Schwung · Konfidenz",value: "\(p.kind.rawValue) · \(p.confidence) %",size: 17)
                            if let snow = p.surface, let confidence = p.surfaceConfidence {
                                Value(title: "Schnee",value: "\(p.terrainLabel ?? snow.rawValue) · \(confidence) %",size: 17)
                            }
                        }
                    }
                    coachCard
                    if !model.assistant.message.isEmpty || !model.lastCue.isEmpty {
                        Text(model.assistant.message.isEmpty ? model.lastCue : model.assistant.message)
                            .font(MosFont.of(16,.medium)).frame(maxWidth: .infinity,alignment: .leading)
                    }
                    if !model.active {
                        VStack(alignment: .leading,spacing: 8) {
                            Label("Coach fragen", systemImage: "waveform").font(MosFont.of(18,.semibold))
                            Text("Tippe auf das Mikrofon und frage „Wie war mein letzter Run?“")
                                .font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
                        }.frame(maxWidth: .infinity,alignment: .leading).padding(14)
                    } else {
                        ZStack {
                            CurveTrail(rolls: model.rolls)
                            SkierFigure(roll: model.live.roll, left: model.usesPhone ? model.live.roll : model.live.signedLeft,
                                        right: model.usesPhone ? model.live.roll : model.live.signedRight)
                                .frame(width: 290,height: 160)
                        }.instrumentCard()
                    }
                }
            }
            HStack(spacing: 10) {
                Button { model.listen() } label: {
                    Image(systemName: model.assistant.listening ? "waveform" : "mic.fill")
                        .font(.system(size: 29,weight: .semibold)).frame(width: 82,height: 76)
                        .foregroundStyle(model.assistant.listening ? MosColor.background : MosColor.text)
                        .background(model.assistant.listening ? MosColor.text : MosColor.card,
                                    in: RoundedRectangle(cornerRadius: 24))
                }.accessibilityLabel(model.assistant.listening ? "Frage abschließen" : "Coach fragen")
                startButton(compact: true)
            }
        }
        .frame(maxWidth:760)
        .padding(.horizontal,16).padding(.bottom,8)
        .foregroundStyle(MosColor.text)
        .onDisappear { model.assistant.finish(cancel: true) }
        .onChange(of: model.usesPhone) { _, phone in if phone && model.mode == .challenge { model.mode = .flow } }
        .sheet(isPresented:$inspect) {
            IQDetail(title:"Letzter Schwung",quality:model.latestTurn?.quality,rows:model.latestTurn.map { [$0] } ?? [],single:true)
        }
        .sheet(isPresented: $overview) { HomeView().padding(.top,16).background(MosColor.background) }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: $options) { coachOptions.presentationDetents([.large]).presentationDragIndicator(.visible).presentationCornerRadius(30) }
        .confirmationDialog("Aufzeichnung beenden?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Beenden", role: .destructive) { model.toggleSession() }
            Button("Weiterfahren", role: .cancel) {}
        }
        .sheet(item: Binding(get: { model.report }, set: { model.report = $0 })) { ReportView(report: $0) }
    }

    private var header: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.active ? model.live.state.rawValue : "Bereit").font(MosFont.of(24, .bold))
                Text(status).font(MosFont.of(13)).foregroundStyle(ready ? MosColor.secondary : MosColor.warning)
            }
            Spacer()
            Button { overview = true } label: {
                Image(systemName: "map.fill").font(.title2).frame(width: 50,height: 60)
            }.accessibilityLabel("Live-Karte und Verlauf")
            Button { settings = true } label: {
                Image(systemName: "gearshape.fill").font(.title2).frame(width: 56,height: 60)
            }.accessibilityLabel("Einstellungen")
            Button { model.muted.toggle() } label: {
                Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(model.muted ? MosColor.warning : MosColor.text)
                    .frame(width: 60, height: 60)
                    .background(MosColor.card, in: Circle())
            }
            .accessibilityLabel(model.muted ? "Coach einschalten" : "Coach stumm schalten")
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
                Value(title: "km/h", value: Show.int(l.speed * 3.6), size: 36)
                Button { inspect = true } label: { IQDial(score:model.latestTurn?.quality?.iq,size:86) }
                    .buttonStyle(.plain).accessibilityLabel("Ski:IQ aufschlüsseln")
                Value(title: "GPS", value: model.gpsOK ? "OK" : "–", size: 22)
            }
            if model.active {
                HStack {
                    Value(title: "Wechsel", value: l.motion.transitionMS.map { "\($0) ms" } ?? "–", size: 17)
                    Value(title: "Symmetrie", value: l.motion.symmetry.map { "\($0) %" } ?? "–", size: 17)
                    Value(title: "Hang ≈", value: l.prediction?.grade.map { Show.int($0) + "°" } ?? "–", size: 17)
                }
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Value(title: "Zeit", value: Show.time(model.started.map { c.date.timeIntervalSince($0) } ?? 0), size: 20)
                }
                .frame(height: 44)
                Value(title: "Turns", value: "\(l.turnsTotal)", size: 20)
                Value(title: "Höhenm.", value: Show.int(l.descent), size: 20)
                Value(title: "Distanz", value: Show.km(l.distance), size: 20)
            }
        }
    }

    private var phoneNumbers: some View {
        let l = model.live
        return VStack(spacing: 12) {
            HStack {
                Value(title: "≈ Schräglage", value: model.active ? "\(Show.int(abs(l.roll)))°" : "–", size: 44, color: MosColor.text)
                Value(title: "km/h", value: Show.int(l.speed * 3.6), size: 44)
                Value(title: "Turns", value: "\(l.turnsTotal)", size: 44)
            }
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Value(title: "Zeit", value: Show.time(model.started.map { c.date.timeIntervalSince($0) } ?? 0), size: 20)
                }
                .frame(height: 44)
                Value(title: "G", value: model.active ? Show.decimal(l.g) : "–", size: 20)
                Value(title: "Höhenm.", value: Show.int(l.descent), size: 20)
                Value(title: "Distanz", value: Show.km(l.distance), size: 20)
            }
        }
    }

    private var source: some View {
        HStack(spacing: 8) {
            ForEach([true,false],id: \.self) { phone in
                Button(phone ? "iPhone" : "Skischuhe") { model.prefersPhone = phone }
                    .buttonStyle(BigButtonStyle(filled: model.prefersPhone == phone))
            }
        }
    }

    private var coachCard: some View {
        VStack(alignment: .leading,spacing: 8) {
            if model.mode == .pro { LevelProgress(window:model.window) }
            Button { options = true } label: {
                HStack {
                    VStack(alignment: .leading,spacing: 3) {
                        Text(model.mode.rawValue).font(MosFont.of(20,.bold))
                        Text(model.mode == .track ? "Stumm" : model.usesPhone ? "iPhone · Rhythmus" : model.liveAudio ? "Übung · Live" : "Nur Lift")
                            .font(MosFont.of(15)).foregroundStyle(MosColor.text)
                    }
                    Spacer()
                    Image(systemName: "slider.horizontal.3").font(.title2)
                }.frame(minHeight: 60).contentShape(Rectangle())
            }
            if !model.usesPhone {
                if let skew = model.skew, skew > 0.03 { Text("Zeitversatz über 30 ms · Coach pausiert").foregroundStyle(MosColor.warning) }
                Text(model.programDetail).font(MosFont.of(15))
            }
        }.padding(16).instrumentCard()
    }

    private var coachOptions: some View {
        VStack {
            Button("Fertig") { options = false }.buttonStyle(BigButtonStyle()).padding(.horizontal,16)
            ProgramView()
        }.padding(.top,18).background(MosColor.background)
    }

    private func gauge(_ side: Side, _ degrees: Double) -> some View {
        let sensor = model.sensors[side]
        let online = sensor?.connected == true
        let valid = online && model.active && model.live.t > 0 && sensor?.imuError == false
            && model.sensorProblem == nil && degrees.isFinite
        return EdgeGauge(name: side == .left ? "Links" : "Rechts",
                         angle: valid ? degrees : nil, battery: online ? sensor?.battery : nil,
                         temperature: online ? sensor?.temperature : nil,
                         source: sensor?.firmware == "2.2" ? "ESP32" : "IMU")
    }

    private var connected: Int { Side.allCases.filter { model.sensors[$0]?.connected == true }.count }
    private var ready: Bool { model.problem == nil && (model.usesPhone ? model.prefersPhone || model.active : connected == 2 && model.sensorProblem == nil) }
    private var status: String {
        if let p = model.problem { return p }
        if model.sensors.values.contains(where:{ $0.connected && $0.imuError }) { return "Sensorfehler · Zuordnung und Firmware prüfen" }
        if model.usesPhone {
            if model.active { return "iPhone misst. Bildschirm sperren und einstecken." }
            return model.prefersPhone ? "iPhone in die Oberschenkeltasche, START drücken" : "Kein Sensor verbunden, das iPhone misst"
        }
        if let p = model.sensorProblem { return p }
        guard connected == 2 else { return "\(connected) von 2 Sensoren verbunden" }
        guard model.active else { return "Beide Sensoren verbunden" }
        guard let slow = model.live.calibration.values.min(by: { $0.progress < $1.progress }), slow.progress < 1 else {
            return "Kalibriert"
        }
        return "\(slow.text) \(Show.int(slow.progress * 100)) %"
    }

    private func startButton(compact: Bool) -> some View {
        Button {
            if model.active { confirmStop = true } else { model.toggleSession() }
        } label: {
            Text(model.active ? "STOP" : "START")
                .font(MosFont.of(26, .bold))
                .foregroundStyle(MosColor.background)
                .frame(maxWidth: compact ? .infinity : 120, minHeight: compact ? 76 : 120)
                .background(model.active ? MosColor.warning : MosColor.text, in: RoundedRectangle(cornerRadius: compact ? 28 : 60, style: .continuous))
        }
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
                Gradient(colors: [MosColor.iceBlue, MosColor.frost.opacity(0)]),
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

/// Own simple figure made of rounded bars, seen from behind. Positive roll leans to the right.
struct SkierFigure: View {
    var roll: Double
    var left: Double
    var right: Double

    private static func limb(_ c: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ width: CGFloat, _ color: Color) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    var body: some View {
        Canvas { ctx, size in
            // drawn 150 wide in the middle, the rest is room for leaning to the side
            let w: CGFloat = 150, h = size.height
            var ctx = ctx
            ctx.translateBy(x: (size.width - w) / 2, y: 0)
            let lean = max(min(roll, 55), -55)
            var body = ctx
            body.translateBy(x: w / 2, y: h * 0.92)
            body.rotate(by: .degrees(lean))
            body.translateBy(x: -w / 2, y: -h * 0.92)
            let hip = CGPoint(x: w * 0.5, y: h * 0.52)
            let chest = CGPoint(x: w * 0.5, y: h * 0.28)
            for isRight in [false, true] {
                let sign: CGFloat = isRight ? 1 : -1
                let foot = CGPoint(x: w * (0.5 + 0.1 * sign), y: h * 0.86)
                let hand = CGPoint(x: w * (0.5 + 0.28 * sign), y: h * 0.44)
                Self.limb(body, hip, foot, 13, MosColor.text)
                Self.limb(body, chest, hand, 9, MosColor.text)
                var ski = body
                ski.translateBy(x: foot.x, y: foot.y + 8)
                ski.rotate(by: .degrees((isRight ? right : left) - lean))
                Self.limb(ski, CGPoint(x: -13, y: 0), CGPoint(x: 13, y: 0), 6, MosColor.iceBlue)
            }
            Self.limb(body, hip, chest, 24, MosColor.text)
            let head = CGRect(x: w * 0.5 - 14, y: h * 0.06, width: 28, height: 30)
            body.fill(Path(ellipseIn: head), with: .color(MosColor.glacier))
        }
        .accessibilityHidden(true)
    }
}

extension AppModel {
    var programDetail: String {
        switch mode {
        case .track: return "Stumme Aufzeichnung"
        case .active:
            guard let target = flowCoach.target else { return "Basis \(flowCoach.count) / 10" }
            return "\(flowCoach.axis?.rawValue ?? "") ≥ \(Int(target)) · Serie \(flowCoach.streak)"
        case .flow: return "Erste gültige Abfahrt als Baseline · ein Tipp im Lift"
        case .restart: return "Vertraute Piste · Mitte und Parallelität"
        case .monitor:
            if monitorIQ { return "Turn Ski:IQ" }
            if targetStyle == .monitor { return metric.rawValue }
            let value = targetStyle == .fixed ? fixedGoal : focusTarget.target
            return metric.rawValue + " · " + (value.map { Show.int($0)+metric.unit } ?? "Calibrating") + " · ×\(focusTarget.streak)"
        case .pro:
            if let skill { return "\(skill.rawValue) · Level \(skillLevel) · \(skillHits.filter { $0 }.count)/20" }
            return "\(exercise.rawValue) · Stufe \(window.level)/20 · \(window.hits) Treffer in \(window.window.count) Kurven"
        case .beat: return beat.period.map { String(format:"Takt %.2f s",$0) } ?? "Fünf gleichmäßige Kurven zum Einstieg"
        case .challenge:
            if countdown > 0 && challenge.start != nil { return "Start in \(countdown)" }
            if legacyGoal == "Fast Turns" { return "30 s · \(challenge.turnCount) turns · Best \(fastBest)" }
            if legacyGoal == "Edge Angle" { return "30 s · \(Show.int(challenge.peakAngle))° · Best \(Show.int(peakBest))°" }
            if let result = challenge.score { return "Gleichmäßigkeit \(result) % · Bestwert \(bestConsistency) %" }
            return "30 Sekunden · Bestwert \(bestConsistency) % gleichmäßig"
        }
    }
}

struct ProgramView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Screen(title:"Coach") {
            Card { Text(model.mode.rawValue).font(.headline); Text(model.programDetail).foregroundStyle(MosColor.secondary) }
            if model.usesPhone { Text("Für die Technikprogramme beide Skischuhsensoren verbinden und Skischuhe wählen. Das iPhone allein zeichnet den Lauf auf.") }
            ForEach(SkiMode.primary,id:\.self) { mode in
                Button {
                    model.mode = mode
                } label: {
                    ModeTile(mode: mode, selected: mode == model.mode)
                }.buttonStyle(.plain)
                .accessibilityAddTraits(mode == model.mode ? .isSelected : [])
                if model.mode == mode {
                    if mode == .flow { Toggle("Regelmäßige Hinweise",isOn:$model.liveAudio) }
                    if mode == .active {
                        Picker("Fokus",selection:$model.axis) {
                            Text("Automatisch").tag(nil as SkillAxis?)
                            ForEach(SkillAxis.allCases,id:\.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                        }
                    }
                    if mode == .monitor {
                        Toggle("Turn Ski:IQ", isOn:$model.monitorIQ)
                        ForEach(Metric.allCases,id:\.self) { metric in
                            Button(metric.rawValue) { model.monitorIQ = false; model.targetStyle = .monitor; model.metric = metric }.buttonStyle(BigButtonStyle(filled:!model.monitorIQ && model.metric == metric))
                        }.padding(.leading,16)
                    }
                    if mode == .pro {
                        LevelProgress(window:model.window)
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:5)) {
                            ForEach(1...20,id:\.self) { n in
                                Button { model.selectLevel(n) } label: {
                                    Text(String(n)).font(MosFont.number(17)).frame(maxWidth:.infinity,minHeight:48)
                                        .foregroundStyle(n == model.window.level ? MosColor.background : MosColor.text)
                                        .background(n == model.window.level ? MosColor.text : MosColor.card,in:Capsule())
                                }
                            }
                        }
                        ForEach(Exercise.allCases,id:\.self) { item in
                            Button(item.rawValue) { model.skill = nil; model.exercise = item }.buttonStyle(BigButtonStyle(filled:model.exercise == item))
                        }.padding(.leading,16)
                        Text(model.exercise.instruction)
                        if let drill = model.progress {
                            Text("Lernprofil · \(drill.drill.rawValue) · \(drill.hits) Treffer in \(drill.attempts) von 8")
                        }
                        Text("16 Treffer in 20 gültigen Kurven für die nächste Stufe.")
                    }
                    if mode != .track && mode != .flow && mode != .restart {
                        Toggle("Live-Audio zur Übung",isOn:$model.liveAudio).frame(minHeight:48)
                    }
                }
            }
            DisclosureGroup("Custom feedback") {
                Toggle("Ski:IQ only",isOn:$model.scoreOnly)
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
                Text("98 % Symmetrie · Bestwert \(model.symBest) %")
                Text("10 High-Angle Turns · Serie \(model.angleChain) · Bestwert \(model.angleBest)")
                Text("30s Rhythm & Carve · Rekord \(model.bestConsistency) %")
            }
            Picker("Musik",selection:$model.music) {
                Text("Extern").tag(0)
                Text("Glide").tag(1)
                Text("Pulse").tag(2)
                Text("Summit").tag(3)
            }
            Picker("JARVIS",selection:Binding(get:{ model.muted ? 2 : model.liveAudio ? 1 : 0 },set:{ n in
                model.muted = n == 2
                if n == 1 && (model.mode == .track || model.mode == .restart) { model.mode = .monitor }
                model.liveAudio = n == 1
            })) {
                Text("Nur Lift").tag(0)
                Text("Live").tag(1)
                Text("Stumm").tag(2)
            }.pickerStyle(.segmented)
            Button("Musikabsenkung testen") { model.testVoice() }.buttonStyle(BigButtonStyle()).disabled(model.muted)
            Toggle("Stumm",isOn:$model.muted).frame(minHeight:48)
            Text("Ski:IQ ist experimentell. Alle Winkel sind Schätzungen aus der Schuhbewegung. Kein Drucksensor.")
            Button("Letzte Fahrt zusammenfassen") { model.respond(to:.lastRun) }.buttonStyle(BigButtonStyle())
        }.tint(MosColor.text)
    }
}

struct LevelProgress: View {
    let window: LevelWindow
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("Level \(window.level)").font(.headline)
                Spacer()
                Text("\(window.hits) / 20 · Ziel 16").monospacedDigit()
            }
            HStack(spacing:3) {
                ForEach(0..<20,id:\.self) { i in
                    Capsule().fill(i < window.window.count ? (window.window[i] ? Color.white : MosColor.warning) : Color.white.opacity(0.13))
                        .frame(height:i == 15 ? 18 : 12)
                }
            }.animation(.spring(response:0.3,dampingFraction:0.9),value:window.window)
        }.padding(.vertical,6)
    }
}
