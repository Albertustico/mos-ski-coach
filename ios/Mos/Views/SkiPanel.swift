import SwiftUI
import MosFusion
import MosCoachCore

extension SkiMode {
    var menuTitle:String {
        switch self {
        case .track: return "Track"
        case .flow: return "Learn"
        case .pro: return "Train"
        case .monitor: return "Monitor"
        default: return rawValue
        }
    }
}

struct SkiPanel: View {
    @Environment(AppModel.self) private var model
    let report: SkillReport
    let dayBest: Int?
    let recent: Int?
    let programs: () -> Void
    let openHistory: () -> Void
    @State private var section = "Activity"
    @State private var modes = false
    @State private var tips = false
    private let blue = Color(hex:0x096CCA)
    var body: some View {
        VStack(spacing:12) {
            HStack {
                Button { modes = true } label: {
                    Label(model.mode.menuTitle,systemImage:"scope")
                    Spacer()
                    Image(systemName:"chevron.up.chevron.down")
                }.frame(minHeight:44)
                if model.mode == .pro {
                    Menu {
                        ForEach([Discipline.short,.moguls,.powder,.carving,.parallel],id:\.self) { d in
                            Button(d.rawValue) { model.train(d.skills[0],discipline:d,level:min(30,(model.earnedLevel(d.skills[0],discipline:d,average:nil) ?? 0)+1)) }
                        }
                    } label: { Label(model.discipline.rawValue,systemImage:"figure.skiing.downhill").frame(minHeight:44) }
                }
            }
            HStack(spacing:2) {
                ForEach(["Activity","Coaching","Friends"],id:\.self) { name in
                    Button { section = name } label: {
                        Text(name.uppercased()).font(.system(size:10,weight:.bold)).tracking(0.7)
                            .frame(maxWidth:.infinity,minHeight:44)
                            .foregroundStyle(section == name ? Color.white : Color.primary)
                            .background(section == name ? blue : Color.clear,in:Capsule())
                    }
                }
            }.background(Color.gray.opacity(0.1),in:Capsule())
            switch section {
            case "Activity":
                Button(action:openHistory) {
                    HStack {
                        tile("Most recent",recent)
                        tile("Day best",dayBest)
                    }
                }
            case "Coaching":
                Button(action:programs) {
                    HStack {
                        VStack(alignment:.leading) {
                            Text(model.skill?.rawValue ?? model.mode.rawValue).font(.headline)
                            Text(model.programDetail).font(.caption).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName:"chevron.right")
                    }
                }
                Button("Today’s tips") { tips = true }.frame(minHeight:40)
            default:
                Button { showFriends = true } label: {
                    Label("My crew · \(model.crew.count)",systemImage:"person.2").frame(minHeight:54)
                }
            }
        }
        .sheet(isPresented:$legacyPanel) {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text("Legacy Mode").font(.title2.bold())
                    Text("Training").font(.headline)
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            legacyCard("Carving Training","figure.skiing.downhill","Build grip early") {
                                model.train(.grip,discipline:.carving,level:1)
                            }
                            legacyCard("Skiing to the Beat","metronome","Match your last five turns") { model.mode = .beat }
                            legacyCard("Season Restart","snowflake","Balance and parallel skis") { model.mode = .restart }
                        }
                    }
                    Text("Challenges").font(.headline)
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(["Edge Angle","Fast Turns","Rhythm"],id:\.self) { goal in
                                legacyCard(goal+" Challenge","medal","30 s · clean turns") {
                                    model.mode = .challenge
                                    model.legacyGoal = goal
                                    model.challenge = Consistency()
                                    model.countdown = -1
                                }
                            }
                        }
                    }
                    if model.usesPhone { Text("Connect both boot sensors for technique feedback.") }
                }.padding()
            }.background(Color(hex:0xE2EBF2)).preferredColorScheme(.light)
        }
        .sheet(isPresented:$tips) { TipJournal() }
        .sheet(isPresented:$showFriends) { CrewView() }
        .sheet(isPresented:$modes,onDismiss:{
            if legacy { legacy = false; legacyPanel = true }
        }) {
            ScrollView {
                VStack(spacing:12) {
                    Text("Select Mode").font(.headline).padding()
                    ForEach(SkiMode.primary,id:\.self) { item in
                        Button {
                            model.mode = item
                            if item == .monitor { model.targetStyle = .monitor }
                            model.muted = false
                            model.liveAudio = item != .flow && item != .track
                            model.scoreOnly = false
                            if item == .pro {
                                section = "Coaching"
                                if let suggested = report.recommended {
                                    let n = model.earnedLevel(suggested,discipline:model.discipline,average:report.averages[suggested]) ?? 0
                                    model.train(suggested,discipline:model.discipline,level:min(30,n+1))
                                }
                            } else if item == .active || item == .monitor { section = "Coaching" }
                            modes = false
                        } label: {
                            HStack(alignment:.top,spacing:12) {
                                Image(systemName:item == .track ? "record.circle" : item == .monitor ? "waveform" : "scope")
                                VStack(alignment:.leading,spacing:6) {
                                    Text(item.menuTitle).font(.headline)
                                    if item == .track { Text("Record your skiing with no coaching audio.").font(.subheadline) }
                                    if item == .flow { Text("Get personal tips when you stop or ride the lift.").font(.subheadline) }
                                    if item == .pro { Text("Improve a recommended skill or choose your own.").font(.subheadline) }
                                }
                                Spacer()
                                if model.mode == item { Image(systemName:"checkmark") }
                            }.multilineTextAlignment(.leading).padding(20).background(.white,in:RoundedRectangle(cornerRadius:25))
                        }.padding(.top,item == .active ? 22 : 0)
                    }
                    Button { legacy = true; modes = false } label: {
                        Label("Legacy Mode",systemImage:"clock.arrow.circlepath").frame(maxWidth:.infinity,alignment:.leading)
                            .padding(20).background(.white,in:RoundedRectangle(cornerRadius:25))
                    }
                }.padding().buttonStyle(.plain)
            }.background(Color(hex:0xE2EBF2)).preferredColorScheme(.light)
        }
    }
    @State private var showFriends = false
    @State private var legacy = false
    @State private var legacyPanel = false
    private func legacyCard(_ title:String,_ symbol:String,_ subtitle:String,action:@escaping ()->Void) -> some View {
        Button {
            action()
            model.muted = false
            model.liveAudio = true
            section = "Coaching"
            legacyPanel = false
        } label: {
            VStack(alignment:.leading,spacing:10) {
                Image(systemName:symbol).font(.largeTitle).foregroundStyle(.white)
                    .frame(width:184,height:84).background(Color(hex:0x263953).gradient)
                Text(title).font(.headline).padding(.horizontal,12)
                Text(subtitle).font(.caption).padding(.horizontal,12)
            }.frame(width:184,height:205,alignment:.topLeading)
                .background(.white,in:RoundedRectangle(cornerRadius:20)).clipShape(RoundedRectangle(cornerRadius:20))
        }.buttonStyle(.plain)
    }
    private func tile(_ title:String,_ value:Int?) -> some View {
        VStack(spacing:5) {
            Text(value.map(String.init) ?? "–").font(.title2.bold())
            Text("SKI:IQ · " + title.uppercased()).font(.system(size:10,weight:.semibold))
        }.frame(maxWidth:.infinity).padding(.vertical,14).background(Color(hex:0xE7F1F7),in:RoundedRectangle(cornerRadius:17))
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
                Toggle("Turn Ski:IQ",isOn:$settings.monitorIQ)
                if !model.monitorIQ {
                    Picker("Target type",selection:$settings.targetStyle) {
                        ForEach(TargetStyle.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    .onChange(of:model.targetStyle) { _, style in
                        if style != .monitor && !targets.contains(model.metric) { model.metric = .angle }
                    }
                    Picker("Focus metric",selection:$settings.metric) {
                        ForEach(model.targetStyle == .monitor ? Metric.allCases : targets,id:\.self) { Text($0.rawValue).tag($0) }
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
                    Text(model.assistant.armed ? "Microphone active · say Hey Coach" : "Listening pauses at speed or in sustained noise. German offline speech required.").font(.caption)
                }
                Toggle("During turns",isOn:$settings.liveAudio)
                Text("When you stop").font(.headline)
                Toggle("Chairlift only",isOn:$settings.liftOnly)
                if !model.scoreOnly { Toggle("Ski:IQ",isOn:$settings.reportIQ) }
                Toggle("Focus metric score",isOn:$settings.reportFocus)
                Toggle("Achievements",isOn:$settings.reportAchievements)
                Toggle("Terrain and style",isOn:$settings.reportTerrain)
                Toggle("Edge angles",isOn:$settings.reportAngles)
                Toggle("Max speed",isOn:$settings.reportSpeed)
            }
        }.padding(20).background(.white,in:RoundedRectangle(cornerRadius:24))
    }
}
