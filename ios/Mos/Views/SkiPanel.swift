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

/// Content of the sheet on the ski screen.
struct SkiPanel: View {
    enum Section: String, CaseIterable { case activity = "Activity", coaching = "Coaching", friends = "Friends" }
    @Environment(AppModel.self) private var model
    let index: SeasonIndex
    @Binding var section: Section
    let openPrograms: () -> Void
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
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if section == item { Capsule().fill(MosColor.iceBlue).matchedGeometryEffect(id: "tab", in: selection) }
                            }.contentShape(Capsule())
                    }.accessibilityAddTraits(section == item ? .isSelected : [])
                }
            }.background(MosColor.background, in: Capsule()).sensoryFeedback(.selection, trigger: section)
            switch section {
            case .activity: activity
            case .coaching: coaching
            case .friends: friends
            }
        }
        .sheet(isPresented: $crew) { CrewView() }
        .sheet(isPresented: $skills) { SkillPicker() }
        .sheet(item: $detail) { RouteSheetView(route: $0.route) }
        .sheet(isPresented: $lesson) {
            if let skill = model.skill {
                let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline)
                NavigationStack {
                    SkillLesson(route: SkillRoute(skill: skill, discipline: model.discipline), average: report.averages[skill]) { lesson = false }
                        .environment(\.pageRoot, true)
                        .toolbar { Button("Done") { lesson = false } }
                }.buttonStyle(.plain)
            }
        }
    }

    private var activity: some View {
        VStack(spacing: 11) {
            HStack(spacing: 9) {
                tile("Most recent", index.entries.first, "No segment yet")
                tile("Day best", index.top(on: Date()), "No segment today")
            }
            VStack(alignment: .leading, spacing: 11) {
                Caps("Today's tips", size: 12, color: MosColor.text)
                TipList()
            }.padding(20).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 37, style: .continuous))
        }
    }
    private func tile(_ title: String, _ entry: SeasonIndex.Entry?, _ empty: String) -> some View {
        Button { detail = entry.map { RouteSheet(route: $0.route) } } label: {
            VStack(spacing: 13) {
                ScoreText(score: entry?.segment.iq, size: 26)
                Caps(title, size: 11, color: MosColor.text)
                if entry == nil { Text(empty).font(MosFont.of(11)).foregroundStyle(MosColor.secondary) }
            }.frame(maxWidth: .infinity, minHeight: 136).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        }.disabled(entry == nil).accessibilityHint(entry == nil ? "" : "Opens the segment")
    }

    private var coaching: some View {
        let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: model.discipline)
        let skill = model.skill
        let best = skill.flatMap { model.earnedLevel($0, discipline: model.discipline, average: report.averages[$0]) }
        return VStack(spacing: 11) {
            VStack(spacing: 16) {
                Button { skills = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Caps(skill.map { s in "Skill \((model.discipline.skills.firstIndex(of: s) ?? 0) + 1)" + (report.recommended == s ? " (recommended)" : "") } ?? model.mode.menuTitle, size: 10)
                            Text(skill?.rawValue ?? "Choose a skill to train").font(MosFont.of(14, .medium)).multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 14))
                    }.padding(.horizontal, 20).frame(minHeight: 58).background(MosColor.card, in: Capsule())
                }
                if skill != nil {
                    Button { lesson = true } label: {
                        VStack(spacing: 16) {
                            HStack(alignment: .top) {
                                VStack(spacing: 9) {
                                    LevelBadge(level: model.skillLevel, reached: false, width: 52)
                                    Caps("Training", size: 10)
                                }.frame(maxWidth: .infinity)
                                VStack(spacing: 9) {
                                    LevelBadge(level: best, width: 52)
                                    Caps("Best ever", size: 10)
                                }.frame(maxWidth: .infinity)
                            }
                            HitDots(hits: model.skillHits)
                        }.contentShape(Rectangle())
                    }.accessibilityHint("Opens the lesson of this skill")
                }
                Text(model.programDetail).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
            }.padding(13).padding(.bottom, 5).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 37, style: .continuous))
            if model.usesPhone {
                Text("Technique coaching needs both boot sensors.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Button(action: openPrograms) { RowLabel(title: "Training and challenges", symbol: "medal").background(MosColor.tile, in: Capsule()) }
        }
    }

    private var friends: some View {
        let others = model.crew.filter { !model.isMe($0) }.sorted { $0.msi > $1.msi }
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
private struct PickCard: View {
    var title: String
    var text = ""
    var symbol = ""
    var discipline: Discipline?
    var on = false
    var pale = false
    var body: some View {
        HStack(alignment: text.isEmpty ? .center : .top, spacing: 15) {
            if let discipline { DisciplineIcon(discipline: discipline, size: 28) }
            else { Image(systemName: symbol).font(.system(size: 20)).frame(width: 25) }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(MosFont.of(17, .medium))
                if !text.isEmpty { Text(text).font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 4)
            if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .medium)).frame(maxHeight: .infinity) }
        }
        .padding(.horizontal, 25).padding(.vertical, 18).frame(minHeight: 64)
        .fixedSize(horizontal: false, vertical: true)
        .background(pale ? MosColor.tile : MosColor.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ModePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let report: SkillReport
    @State private var legacy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(legacy ? "Legacy Mode" : "Select Mode").font(MosFont.of(15, .medium)).frame(minHeight: 48)
                if legacy { old } else { modes }
            }.padding(.horizontal, 15).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .presentationBackground(.thinMaterial).presentationDragIndicator(.visible)
    }

    @ViewBuilder private var modes: some View {
        row(.track, "Record all of your skiing without audio. With both boot sensors you see your \(ScoreName.title) after each run.")
        row(.flow, "Also get tips to improve your \(ScoreName.title) when you stop or ride the lift.")
        row(.pro, "Also get skill coaching to beat your best level.")
        Spacer().frame(height: 26)
        row(.active, "", pale: true)
        row(.monitor, "", pale: true)
        Button { withAnimation(.spring(duration: 0.3)) { legacy = true } } label: { PickCard(title: "Legacy Mode", symbol: "stopwatch", pale: true) }
    }

    private func row(_ mode: SkiMode, _ text: String, pale: Bool = false) -> some View {
        Button { select(mode) } label: { PickCard(title: mode.menuTitle, text: text, symbol: mode.symbol, on: model.mode == mode, pale: pale) }
    }

    private func select(_ mode: SkiMode) {
        model.mode = mode
        if mode == .monitor { model.targetStyle = .monitor }
        model.muted = false
        model.liveAudio = mode != .flow && mode != .track
        model.scoreOnly = false
        if mode == .pro, let suggested = report.recommended {
            let level = model.earnedLevel(suggested, discipline: model.discipline, average: report.averages[suggested]) ?? 0
            model.train(suggested, discipline: model.discipline, level: min(30, level + 1))
        }
        dismiss()
    }

    @ViewBuilder private var old: some View {
        Button { withAnimation(.spring(duration: 0.3)) { legacy = false } } label: { Label("All modes", systemImage: "chevron.left").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
        Caps("Training").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
        start("Carving Training", "Build grip early in the turn.", "figure.skiing.downhill") { model.train(.grip, discipline: .carving, level: 1) }
        start("Skiing to the Beat", "Match the rhythm of your last five turns.", "metronome") { model.mode = .beat; model.rhythmIntro() }
        start("Season Restart", "Balance and parallel skis on an easy slope.", "snowflake") { model.mode = .restart }
        Caps("Challenges, 30 seconds each, on an easy open slope").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
        ForEach(["Edge Angle", "Fast Turns", "Rhythm"], id: \.self) { goal in
            start(goal, best(goal), "timer") {
                model.mode = .challenge
                model.legacyGoal = goal
                model.challenge = Consistency()
                model.countdown = -1
            }
        }
    }
    private func best(_ goal: String) -> String {
        switch goal {
        case "Edge Angle": return "Clean, even edges at your own pace." + (model.peakBest > 0 ? " Best: \(Show.int(model.peakBest))°" : "")
        case "Fast Turns": return "Tidy short turns at an easy speed." + (model.fastBest > 0 ? " Best: \(model.fastBest) turns" : "")
        default: return "Keep every turn the same length." + (model.bestConsistency > 0 ? " Best: \(model.bestConsistency) % even" : "")
        }
    }
    private func start(_ title: String, _ text: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            model.muted = false
            model.liveAudio = true
            dismiss()
        } label: { PickCard(title: title, text: text, symbol: symbol) }
    }
}

struct FocusPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let index: SeasonIndex
    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                Text("Select Focus").font(MosFont.of(15, .medium)).frame(minHeight: 48)
                ForEach([Discipline.short, .moguls, .powder, .carving, .parallel], id: \.self) { d in
                    Button {
                        let report = SkillReport(newestFirst: index.segments(SeasonIndex.year(of: Date())), discipline: d)
                        let skill = report.recommended ?? d.skills[0]
                        model.train(skill, discipline: d, level: min(30, (model.earnedLevel(skill, discipline: d, average: report.averages[skill]) ?? 0) + 1))
                        dismiss()
                    } label: { PickCard(title: d.rawValue, discipline: d, on: model.discipline == d) }
                }
            }.padding(.horizontal, 15).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .presentationBackground(.thinMaterial).presentationDragIndicator(.visible)
    }
}

/// Skill of the chosen style for Train.
struct SkillPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                Text("Select Skill").font(MosFont.of(15, .medium)).frame(minHeight: 48)
                ForEach(model.discipline.skills, id: \.self) { skill in
                    let level = model.earnedLevel(skill, discipline: model.discipline, average: nil)
                    Button {
                        model.train(skill, discipline: model.discipline, level: min(30, (level ?? 0) + 1))
                        dismiss()
                    } label: {
                        PickCard(title: skill.rawValue, text: level.map { "Best level \($0)" } ?? "No level yet", symbol: "target", on: model.skill == skill)
                    }
                }
            }.padding(.horizontal, 15).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .foregroundStyle(MosColor.text).buttonStyle(.plain)
        .presentationBackground(.thinMaterial).presentationDragIndicator(.visible)
    }
}

/// Focus of Active Coach (four areas) or Monitor (single metrics).
struct MetricPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Select focus metric").font(MosFont.of(16, .semibold))
                HStack {
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 48, height: 48) }.accessibilityLabel("Close")
                }
            }.padding(.horizontal, 8).padding(.vertical, 6).background(MosColor.card)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if model.mode == .active {
                        group("", [option("Recommended", "Alto picks the area with the most room to improve.", model.axis == nil) { model.axis = nil }])
                        group("I'll choose", SkillAxis.allCases.map { axis in option(axis.rawValue.capitalized, "", model.axis == axis) { model.axis = axis } })
                    } else {
                        group("", [option(ScoreName.title, "Hear the score of each turn.", model.monitorIQ) { model.monitorIQ = true }])
                        ForEach([2, 1, 0, 3], id: \.self) { i in group(Metric.pillars[i], Metric.groups[i].map(single)) }
                        group("Boots", [single(.sync), single(.rotation)])
                    }
                }.padding(14).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text).buttonStyle(.plain)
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
            if !title.isEmpty { Caps(title, size: 10).padding(.leading, 6) }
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
                        }.padding(.horizontal, 17).frame(minHeight: 57).contentShape(Rectangle())
                    }.accessibilityAddTraits(item.on ? .isSelected : [])
                    if item.id != items.last?.id { Rectangle().fill(MosColor.line).frame(height: 1).padding(.horizontal, 17) }
                }
            }.instrumentCard(15)
        }
    }
}

struct FeedbackOptions: View {
    private let targets:[Metric] = [.angle,.parallel,.similarity,.early,.shape,.rhythm]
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
                        if style != .monitor && !targets.contains(model.metric) { model.metric = .angle }
                    }
                    Picker("Focus metric",selection:$settings.metric) {
                        ForEach(model.targetStyle == .monitor ? Metric.allCases : targets,id:\.self) { Text($0.label).tag($0) }
                    }
                }
            }
            if model.mode == .monitor && !model.monitorIQ && model.targetStyle == .fixed {
                LabeledContent("Fixed target",value:Show.int(model.fixedGoal)+model.metric.unit)
                Slider(value:$settings.fixedGoal,in:1...(model.metric == .angle ? 90.0 : 100.0),step:1)
                    .accessibilityLabel("Fixed target")
                    .task(id:model.metric) { if model.metric == .angle && model.fixedGoal > 90 { model.fixedGoal = 90 } }
            }
            if model.mode == .active || (model.mode == .monitor && !model.monitorIQ && model.targetStyle != .monitor) {
                Toggle("Streak announcement",isOn:$settings.streakSpeech)
                Toggle("Sound FX",isOn:$settings.rewardSounds)
            }
            if model.mode != .track {
                Toggle("Hey Coach · offline",isOn:$settings.wakeEnabled)
                if model.wakeEnabled {
                    Text(model.assistant.armed ? "Microphone active · say Hey Coach" : "Listening pauses at speed or in sustained noise. Needs German offline speech recognition.").font(.caption)
                }
                Toggle("During turns",isOn:$settings.liveAudio)
                Text("When you stop").font(.headline)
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
