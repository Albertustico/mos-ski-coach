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
                            Button(d.rawValue) { model.discipline = d; model.skill = nil; model.skillHits = [] }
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
        .sheet(isPresented:$tips) { TipJournal() }
        .sheet(isPresented:$showFriends) { CrewView() }
        .sheet(isPresented:$modes,onDismiss:{
            if legacy { legacy = false; programs() }
        }) {
            ScrollView {
                VStack(spacing:12) {
                    Text("Select Mode").font(.headline).padding()
                    ForEach(SkiMode.primary,id:\.self) { item in
                        Button {
                            model.mode = item
                            model.muted = false
                            if item == .pro {
                                section = "Coaching"
                                if let suggested = report.recommended {
                                    let n = suggested.level(report.averages[suggested] ?? 0)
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
    private func tile(_ title:String,_ value:Int?) -> some View {
        VStack(spacing:5) {
            Text(value.map(String.init) ?? "–").font(.title2.bold())
            Text("SKI:IQ · " + title.uppercased()).font(.system(size:10,weight:.semibold))
        }.frame(maxWidth:.infinity).padding(.vertical,14).background(Color(hex:0xE7F1F7),in:RoundedRectangle(cornerRadius:17))
    }
}
