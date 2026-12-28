import MosBLE
import MosCoachCore
import MosFusion
import SwiftUI

extension SkiMode {
    var menuTitle: String {
        switch self {
        case .track: return "Track"
        case .flow: return "Learn"
        case .pro: return "Train"
        case .monitor: return "Monitor"
        default: return rawValue
        }
    }
    var symbol: String {
        switch self {
        case .track: return "circle.dotted"
        case .flow: return "lightbulb"
        case .pro: return "target"
        case .active: return "scope"
        case .monitor: return "waveform.path.ecg"
        case .beat: return "metronome"
        case .challenge: return "timer"
        case .restart: return "arrow.counterclockwise"
        }
    }
}

/// The three main modes share a ring that gains one part per step. The other modes use system symbols.
struct ModeIcon: View {
    let mode: SkiMode
    var size: CGFloat = 22
    var body: some View {
        switch mode {
        case .track, .flow, .pro: rings.frame(width: size, height: size).accessibilityHidden(true)
        default: Image(systemName: mode.symbol).font(.system(size: size * 0.82)).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
    private var rings: some View {
        Canvas { context, area in
            let s = area.width, c = CGPoint(x: s / 2, y: s / 2)
            let pen = StrokeStyle(lineWidth: s * 0.075, lineCap: .round, lineJoin: .round)
            func arc(_ radius: CGFloat, _ from: Double, _ to: Double) {
                var p = Path()
                p.addArc(center: c, radius: radius * s, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                context.stroke(p, with: .foreground, style: pen)
            }
            arc(0.43, -15, 285)
            if mode == .track { return }
            arc(0.23, mode == .flow ? 20 : -5, mode == .flow ? 250 : 275)
            if mode == .flow { return }
            var arrow = Path()
            arrow.move(to: c)
            arrow.addLine(to: CGPoint(x: s * 0.78, y: s * 0.22))
            arrow.addLines([CGPoint(x: s * 0.74, y: s * 0.10), CGPoint(x: s * 0.74, y: s * 0.26), CGPoint(x: s * 0.90, y: s * 0.26)])
            context.stroke(arrow, with: .foreground, style: pen)
        }
    }
}

/// Content of the sheet on the ski screen.
struct SkiPanel: View {
    enum Section: String, CaseIterable { case activity = "Activity", coaching = "Coaching", friends = "Friends" }
    @Environment(AppModel.self) private var model
    let index: SeasonIndex
    @Binding var section: Section
    @State private var crew = false
    @State private var skills = false
    @State private var detail: RouteSheet?
    @State private var lesson = false
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 13) {
            HStack(spacing: 0) {
                ForEach(Section.allCases, id: \.self) { item in
                    Button { withAnimation(.spring(duration: 0.3)) { section = item } } label: {
                        Caps(item.rawValue, size: 11, color: section == item ? .white : MosColor.secondary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background {
                                if section == item { Capsule().fill(MosColor.iceBlue).matchedGeometryEffect(id: "tab", in: selection) }
                            }.padding(.vertical, 4).contentShape(Rectangle())
                    }.accessibilityAddTraits(section == item ? .isSelected : [])
                }
            }.background { Capsule().fill(MosColor.background).padding(.vertical, 4) }.sensoryFeedback(.selection, trigger: section)
            switch section {
            case .activity: if model.usesPhone { PhoneProgress() } else if model.hidesScores { FocusNote() } else { activity }
            case .coaching: if model.usesPhone { PhoneCoach() } else { coaching }
            case .friends: if model.hidesScores { FocusNote() } else { friends }
            }
        }
        .sheet(isPresented: $crew) { CrewView() }
        .fullScreenCover(isPresented: $skills) { SkillPicker() }
        .sheet(item: $detail) { RouteSheetView(route: $0.route) }
        .sheet(isPresented: $lesson) {
            if let card = model.card {
                let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline)
                NavigationStack {
                    SkillLesson(route: SkillRoute(card: card), report: report) { lesson = false }
                        .environment(\.pageRoot, true)
                        .toolbar { Button("Done") { lesson = false } }
                }.buttonStyle(.plain)
            }
        }
    }

    private var activity: some View {
        HStack(spacing: 10) {
            tile("Most recent", index.entries.first, "No segment yet")
            tile("Day best", index.top(on: Date()), "No segment today")
        }
    }
    private func tile(_ title: String, _ entry: SeasonIndex.Entry?, _ empty: String) -> some View {
        Button { detail = entry.map { RouteSheet(route: $0.route) } } label: {
            VStack(spacing: 13) {
                ScoreText(score: entry?.segment.iq, size: 26, label: "Segment")
                Caps(title, size: 11, color: MosColor.text)
                if let entry {
                    Text("\(entry.segment.discipline.rawValue), " + (Calendar.current.isDateInToday(entry.day) ? "run \(entry.number)" : Show.shortDay(entry.day)))
                        .font(MosFont.of(11)).foregroundStyle(MosColor.secondary).lineLimit(1).minimumScaleFactor(0.8)
                } else { Text(empty).font(MosFont.of(11)).foregroundStyle(MosColor.secondary) }
            }.frame(maxWidth: .infinity, minHeight: 140).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        }.disabled(entry == nil).accessibilityHint(entry == nil ? "" : "Opens the segment")
    }

    /// Train shows its skill, every other mode the tips of the day.
    @ViewBuilder private var coaching: some View {
        VStack(spacing: 12) {
            if model.mode == .pro {
                training
                if model.usesPhone { note("Technique coaching needs both boot sensors.") }
            } else if [SkiMode.beat, .challenge, .restart].contains(model.mode) {
                note(model.programDetail)
            }
            if model.mode != .pro || model.tips.contains(where: { Calendar.current.isDateInToday($0.time) }) {
                VStack(alignment: .leading, spacing: 13) {
                    Caps("Today's tips", size: 12, color: MosColor.text).padding(.leading, 12)
                    TipList()
                }.padding(14).padding(.top, 10).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
            }
        }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private var training: some View {
        let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline)
        let card = model.card
        let earned = card.flatMap { model.levels.earned($0) }
        let best = earned ?? card.flatMap { model.levels.estimate($0, report) }
        return VStack(spacing: 14) {
            Button { skills = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Caps(card.map { c in "Skill \((model.discipline.cards.firstIndex(of: c) ?? 0) + 1)" + (report.recommendedCard == c ? " (recommended)" : "") } ?? "Drill level \(model.window.level) of 20", size: 9)
                        Text(model.practice.title).font(MosFont.of(13, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
                }.padding(.horizontal, 20).frame(minHeight: 53).background(MosColor.card, in: Capsule())
            }
            if card != nil {
                Button { lesson = true } label: {
                    HStack(spacing: 0) {
                        VStack(spacing: 11) {
                            ShieldBand(level: model.active ? model.training.level : nil)
                            Caps(model.active ? "Training" : "Start skiing", size: 9)
                        }.frame(maxWidth: .infinity)
                        Rectangle().fill(MosColor.line).frame(width: 1, height: 66)
                        HStack(spacing: 14) {
                            VStack(spacing: 11) {
                                LevelBadge(level: best, width: 48).frame(height: 40)
                                Caps(best != nil && earned == nil ? "Estimate" : "Earned", size: 9)
                            }
                            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                        }.padding(.leading, 18).padding(.trailing, 6)
                    }.contentShape(Rectangle())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Training level \(model.training.level). " + (best.map { (earned == nil ? "Estimated level " : "Earned level ") + String($0) } ?? "No level yet"))
                .accessibilityAddTraits(.isButton).accessibilityHint("Opens the lesson of this skill")
                if model.active { HitDots(hits: model.training.hits) }
            }
            if card == nil {
                note(model.exercise.instruction)
                if model.active { HitDots(hits: model.window.window) }
            }
            if model.active { note(model.programDetail) }
        }.padding(14).padding(.bottom, 2).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
    }

    private var friends: some View {
        let list = model.crewRanking
        let others = (list.ranked + list.others).filter { !model.isMe($0) }
        return VStack(spacing: 9) {
            if others.isEmpty { Text("No friends added yet.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary).frame(minHeight: 70) }
            ForEach(others.prefix(4)) { friend in
                Button { crew = true } label: {
                    HStack {
                        Text(friend.name).font(MosFont.of(15, .medium))
                        Spacer()
                        ScoreText(score: friend.msi > 0 ? friend.msi : nil, size: 18)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    }.padding(.horizontal, 22).frame(minHeight: 60).background(MosColor.tile, in: Capsule())
                }.accessibilityHint("Compares your scores")
            }
            Button("MANAGE FRIENDS") { crew = true }.buttonStyle(MainPillStyle(outlined: true))
        }
    }
}

/// Shield of the level in training between small empty ones. The outer ones are cut off by the edge of the band.
private struct ShieldBand: View {
    let level: Int?
    var body: some View {
        Color.clear.frame(height: 40).overlay {
            HStack(spacing: 11) {
                small; small; small
                LevelBadge(level: level, reached: false, width: 46)
                small; small; small
            }.fixedSize()
        }.clipped()
    }
    private var small: some View {
        ZStack {
            LevelShield().fill(MosColor.background)
            LevelShield().stroke(MosColor.grey.opacity(0.6), lineWidth: 1)
        }.frame(width: 22, height: 18)
    }
}

/// Last 20 judged turns of the current exercise.
struct HitDots: View {
    let hits: [Bool]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<20, id: \.self) { i in
                Capsule().fill(i < hits.count ? (hits[i] ? MosColor.teal : MosColor.warning.opacity(0.7)) : MosColor.background).frame(height: 9)
            }
        }
        .padding(.horizontal, 10).animation(.spring(duration: 0.3), value: hits)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(hits.filter { $0 }.count) hits in \(hits.count) turns, 16 of 20 needed")
    }
}

/// White or pale card of the pickers.
private struct PickCard<Icon: View>: View {
    var title: String
    var text = ""
    var on = false
    var pale = false
    var height: CGFloat = 68
    var size: CGFloat = 16
    @ViewBuilder var icon: Icon
    var body: some View {
        HStack(alignment: text.isEmpty ? .center : .top, spacing: 13) {
            icon.frame(minWidth: 23)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(MosFont.of(size, .medium)).multilineTextAlignment(.leading)
                if !text.isEmpty { Text(text).font(MosFont.of(13.5)).foregroundStyle(MosColor.secondary).lineSpacing(2).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 4)
            if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .medium)).frame(maxHeight: .infinity) }
        }
        .padding(.horizontal, 24).padding(.vertical, text.isEmpty ? 10 : 17).frame(minHeight: height)
        .fixedSize(horizontal: false, vertical: true)
        .background(pale ? MosColor.tile : MosColor.card, in: RoundedRectangle(cornerRadius: 37, style: .continuous))
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Full screen above the blurred ski screen. A tap next to the cards closes it without a choice.
private struct PickPage<Content: View>: View {
    let title: String
    /// Distance from the title to the first card. The styles start low, where the thumb is.
    var gap: CGFloat = 14
    var spacing: CGFloat = 15
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: spacing) {
                    Text(title).font(MosFont.of(13.5, .medium)).frame(height: 20).padding(.bottom, gap - spacing).accessibilityAddTraits(.isHeader)
                    content
                    if typeSize.isAccessibilitySize {
                        Button { dismiss() } label: { PickCard(title: "Close", pale: true) { Image(systemName: "xmark") } }
                    }
                }
                .padding(.horizontal, 17).padding(.bottom, 14).frame(maxWidth: 620)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                .background { Color.clear.contentShape(Rectangle()).onTapGesture { dismiss() } }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .presentationBackground(.ultraThinMaterial)
        .accessibilityAction(.escape) { dismiss() }
    }
}

struct ModePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let report: SkillReport
    @State private var legacy = false

    var body: some View {
        PickPage(title: legacy ? "Legacy Mode" : "Select Mode") { if legacy { old } else { modes } }
    }

    @ViewBuilder private var modes: some View {
        row(.track, "No audio. Your \(ScoreName.title) after each run, with both sensors.")
        row(.flow, "Also get tips on your \(ScoreName.title) at stops and on the lift.")
        row(.pro, "Also get skill coaching to beat your best level.")
        Spacer().frame(height: 53)
        row(.active, "", pale: true)
        row(.monitor, "", pale: true)
        Button { withAnimation(.spring(duration: 0.3)) { legacy = true } } label: { PickCard(title: "Legacy Mode", pale: true) { Image(systemName: "stopwatch").font(.system(size: 19)) } }
    }

    private func row(_ mode: SkiMode, _ text: String, pale: Bool = false) -> some View {
        Button { select(mode) } label: { PickCard(title: mode.menuTitle, text: text, on: model.mode == mode, pale: pale, height: pale ? 68 : 106) { ModeIcon(mode: mode) } }
    }

    private func select(_ mode: SkiMode) {
        model.mode = mode
        if mode == .monitor { model.targetStyle = .monitor }
        model.liveAudio = mode != .flow && mode != .track
        model.scoreOnly = false
        if mode == .pro, let suggested = report.recommendedCard {
            model.train(suggested, level: model.levels.next(suggested, report) ?? 1)
        }
        dismiss()
    }

    @ViewBuilder private var old: some View {
        Button { withAnimation(.spring(duration: 0.3)) { legacy = false } } label: { Label("All modes", systemImage: "chevron.left").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
        Caps("Training").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
        start("Carving Training", "Build grip early in the turn.", "figure.skiing.downhill") { let card = PathSkill(.grip, .carving)
            model.train(card, level: model.levels.next(card, report) ?? 1) }
        start("Skiing to the Beat", "Match the rhythm of your last five turns.", "metronome") { model.mode = .beat; model.rhythmIntro() }
        start("Season Restart", "Balance and parallel skis on an easy slope.", "snowflake") { model.mode = .restart }
        Caps("Challenges, 30 seconds each, on an easy open slope").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
        ForEach(["Rhythm", "Even Edges"], id: \.self) { goal in
            start(goal, best(goal), "timer") {
                model.mode = .challenge
                model.legacyGoal = goal
                model.challenge = Consistency()
                model.countdown = -1
            }
        }
    }
    /// Both ask for evenness. A challenge for edge angle or fast turns would push for more speed.
    private func best(_ goal: String) -> String {
        switch goal {
        case "Even Edges": return "Tip both boots by the same amount, at your own pace."
        default: return "Keep every turn the same length." + (model.bestConsistency > 0 && !model.hidesScores ? " Best: \(model.bestConsistency) % even" : "")
        }
    }
    private func start(_ title: String, _ text: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            model.liveAudio = true
            dismiss()
        } label: { PickCard(title: title, text: text) { Image(systemName: symbol).font(.system(size: 19)) } }
    }
}

struct FocusPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let index: SeasonIndex
    var body: some View {
        PickPage(title: "Select Focus", gap: 129) {
            ForEach([Discipline.short, .moguls, .powder, .carving, .parallel], id: \.self) { d in
                Button {
                    let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: d)
                    if let card = report.recommendedCard ?? d.cards.first(where: \.leveled) {
                        model.train(card, level: model.levels.next(card, report) ?? 1)
                    }
                    dismiss()
                } label: { PickCard(title: d.rawValue, on: model.discipline == d, height: 74, size: 14.5) { DisciplineIcon(discipline: d, size: 28) } }
            }
        }.padding(.top, 22)
    }
}

/// Skill of the chosen style for Train.
struct SkillPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        PickPage(title: "Select Skill") {
            ForEach(model.discipline.cards) { card in
                let level = model.levels.earned(card)
                Button {
                    model.train(card, level: min(30, (level ?? 0) + 1))
                    dismiss()
                } label: {
                    PickCard(title: card.title, text: card.leveled ? level.map { "Earned level \($0)" } ?? "No earned level yet" : "Drill without a level", on: model.card == card) { ModeIcon(mode: .pro) }
                }
            }
        }
    }
}

/// Focus of Active Coach (four areas) or Monitor (single metrics).
struct MetricPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let report: SkillReport
    /// Monitor follows one value. A recommendation exists only if the lowest level of the style is measured with exactly such a value.
    private var recommended: Metric? {
        report.recommendedCard?.skill.flatMap { skill in Metric.allCases.first { $0.skill == skill } }
    }
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Select focus metric").font(MosFont.of(15, .semibold))
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 48, height: 48) }.accessibilityLabel("Close")
                }
            }.padding(.horizontal, 8).padding(.vertical, 6).background(MosColor.card)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if model.mode == .active {
                        if let name = model.flowCoach.focusName, let target = model.flowCoach.targetText {
                            Text("Now: \(name), \(target)").font(MosFont.of(13)).foregroundStyle(MosColor.secondary).padding(.leading, 6)
                        }
                        group("", [option("Recommended", "Alto picks the area with the most room to improve.", model.axis == nil && model.focusMetric == nil) {
                            model.focusMetric = nil; model.axis = nil
                        }])
                        group("I'll choose an area", SkillAxis.allCases.map { axis in
                            option(axis.rawValue.capitalized, "", model.focusMetric == nil && model.axis == axis) { model.focusMetric = nil; model.axis = axis }
                        })
                        // one group per area: edge angle, G-force and turn time are left out on purpose
                        ForEach(Metric.focusGroups, id: \.axis) { area in
                            group("One value: \(area.axis.rawValue)", area.metrics.map { metric in
                                option(metric.label, "", model.focusMetric == metric) { model.axis = nil; model.focusMetric = metric }
                            })
                        }
                    } else {
                        Text("I'll choose").font(MosFont.of(17, .bold)).padding(.leading, 6)
                        // one card, as in the reference; without a measured lowest level there is nothing to recommend
                        group("", (recommended.map { metric in [Option(id: "Recommended", text: "\(metric.label): your lowest level in \(model.discipline.rawValue).", on: false) {
                                model.monitorIQ = false
                                model.targetStyle = .monitor
                                model.metric = metric
                            }] } ?? []) + [option(ScoreName.title, "Hear the score of each turn.", model.monitorIQ) { model.monitorIQ = true }])
                        ForEach([2, 1, 0, 3], id: \.self) { i in group(Metric.pillars[i], Metric.groups[i].map(single)) }
                        group("Boots", [single(.sync), single(.rotation)])
                    }
                }.padding(14).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .background(Color(hex: 0xF7F7F9)).foregroundStyle(MosColor.text).buttonStyle(.plain)
        .presentationDragIndicator(.hidden)
    }
    private struct Option: Identifiable { let id, text: String; let on: Bool; let action: () -> Void }
    private func option(_ title: String, _ text: String, _ on: Bool, _ action: @escaping () -> Void) -> Option { Option(id: title, text: text, on: on, action: action) }
    private func single(_ metric: Metric) -> Option {
        option(metric.label, "", !model.monitorIQ && model.metric == metric) {
            model.monitorIQ = false
            model.targetStyle = .monitor
            model.metric = metric
        }
    }
    private func group(_ title: String, _ items: [Option]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if !title.isEmpty { Caps(title, size: 11).padding(.leading, 6).padding(.top, 8) }
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button { item.action(); dismiss() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.id).font(MosFont.of(15, .medium)).foregroundStyle(item.on ? MosColor.iceBlue : MosColor.text)
                                if !item.text.isEmpty { Text(item.text).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
                            }
                            Spacer()
                            if item.on { Image(systemName: "checkmark").foregroundStyle(MosColor.iceBlue) }
                        }.padding(.horizontal, 17).frame(minHeight: 64).contentShape(Rectangle())
                    }.accessibilityAddTraits(item.on ? .isSelected : [])
                    if item.id != items.last?.id { Rectangle().fill(MosColor.line).frame(height: 1).padding(.horizontal, 17) }
                }
            }.background(Color(hex: 0xFEFEFE), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

struct FeedbackOptions: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var settings = model
        VStack(alignment:.leading,spacing:16) {
            if model.mode == .active {
                Picker("Focus metric",selection:$settings.axis) {
                    Text("Recommended").tag(nil as SkillAxis?)
                    ForEach(SkillAxis.allCases,id:\.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                }
            }
            if model.mode == .monitor {
                Toggle("\(ScoreName.title) of each turn",isOn:$settings.monitorIQ)
                if !model.monitorIQ {
                    Picker("Target type",selection:$settings.targetStyle) {
                        ForEach(TargetStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    .onChange(of:model.targetStyle) { _, style in
                        if style != .monitor && !Metric.targets.contains(model.metric) { model.metric = Metric.targets[0] }
                    }
                    Picker("Focus metric",selection:$settings.metric) {
                        ForEach(model.targetStyle == .monitor ? Metric.allCases : Metric.targets,id:\.self) { Text($0.label).tag($0) }
                    }
                }
            }
            if model.mode == .monitor && !model.monitorIQ && model.targetStyle == .fixed {
                LabeledContent("Fixed target",value:Show.int(model.fixedGoal)+model.metric.unit)
                Slider(value:$settings.fixedGoal,in:1...100,step:1)
                    .accessibilityLabel("Fixed target")
            }
            if model.mode == .active || (model.mode == .monitor && !model.monitorIQ && model.targetStyle != .monitor) {
                Toggle("Streak announcement",isOn:$settings.streakSpeech)
                Toggle("Sound FX",isOn:$settings.rewardSounds)
            }
            if model.mode != .track {
                Toggle("Hey Coach · offline",isOn:$settings.wakeEnabled)
                if model.wakeEnabled {
                    Text(model.assistant.armed ? "Microphone active · say Hey Coach" : "Listening pauses at speed or in sustained noise. Needs offline speech recognition on this iPhone.").font(.caption)
                }
                Toggle("During turns",isOn:$settings.liveAudio)
                Text("When you stop").font(MosFont.of(17, .semibold))
                Toggle("Chairlift only",isOn:$settings.liftOnly)
                if !model.scoreOnly { Toggle(ScoreName.title,isOn:$settings.reportIQ) }
                Toggle("Focus metric score",isOn:$settings.reportFocus)
                Toggle("Achievements",isOn:$settings.reportAchievements)
                Toggle("Terrain and style",isOn:$settings.reportTerrain)
                Toggle("Edge angles",isOn:$settings.reportAngles)
                Toggle("Max speed",isOn:$settings.reportSpeed)
            }
        }.padding(20).font(MosFont.of(15)).instrumentCard()
    }
}
