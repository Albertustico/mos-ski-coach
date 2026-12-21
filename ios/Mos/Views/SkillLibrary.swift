import SwiftUI
import MosFusion
import MosCoachCore
import MosStore

private let navy = Color(hex:0x263953)
private let teal = Color(hex:0x00D9B3)

struct SkillLibrary: View {
    @Environment(AppModel.self) private var model
    let segments: [SkillSegment]
    let train: () -> Void
    @State private var discipline = Discipline.carving
    @State private var selected: SkiSkill?
    @State private var targets = false
    @State private var drill = false
    @State private var tips = false
    private var report: SkillReport { SkillReport(newestFirst:segments,discipline:discipline) }

    var body: some View {
        VStack(spacing:16) {
            HStack {
                if selected != nil {
                    Button { selected = nil } label: { Label("Back",systemImage:"chevron.left") }
                }
                Spacer()
                Text(selected == nil ? "Coaching" : discipline.rawValue).font(.headline)
                Spacer()
                Button { tips.toggle() } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
                    .accessibilityLabel("Today's tips")
            }
            if let selected { lesson(selected) } else { catalog }
        }
        .foregroundStyle(navy)
        .sheet(isPresented:$tips) { TipJournal() }
    }

    private var catalog: some View {
        let data = report
        return VStack(spacing:14) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    ForEach(Discipline.allCases,id:\.self) { item in
                        Button {
                            withAnimation(.spring(duration:0.28)) { discipline = item }
                        } label: {
                            Text(item.rawValue.uppercased()).font(.caption2.bold()).tracking(1)
                                .foregroundStyle(item == discipline ? Color.white : navy)
                                .padding(.horizontal,15).frame(height:44)
                                .background(item == discipline ? navy : Color.white.opacity(0.75),in:Capsule())
                        }
                    }
                }
            }
            HStack {
                Text(data.best[discipline].map(String.init) ?? "–").font(.title.bold())
                Text("SEASON BEST").font(.caption.bold()).tracking(1)
                Spacer()
                Button("Today’s tips") { tips = true }
            }.padding(16).background(.white.opacity(0.57),in:RoundedRectangle(cornerRadius:23))
            DisclosureGroup("Recent performance") {
                if data.leaders.isEmpty {
                    Text("Record a segment with three consecutive turns in this style.").font(.subheadline)
                } else {
                    Text("Top \(data.included) · last 50 segments").font(.caption)
                    HStack(alignment:.bottom,spacing:10) {
                        ForEach(data.leaders.indices,id:\.self) { i in
                            Text(String(data.leaders[i])).font(.caption.bold()).foregroundStyle(.white)
                                .frame(maxWidth:.infinity,minHeight:max(24,CGFloat(data.leaders[i])*0.8),alignment:.top)
                                .padding(.top,5).background(navy,in:RoundedRectangle(cornerRadius:5))
                        }
                    }
                    ForEach(discipline.skills,id:\.self) { skill in
                        if let value = data.averages[skill] {
                            LabeledContent(skill.rawValue,value:String(format:"%.1f",value)+skill.unit)
                                .font(.subheadline).padding(.vertical,4)
                            ProgressView(value:min(1,max(0,value/skill.target(30)))).tint(teal)
                        }
                    }
                }
            }.padding(16).background(.white,in:RoundedRectangle(cornerRadius:23))
            if let pick = data.recommended {
                Button { selected = pick } label: {
                    Label("Recommended · " + pick.rawValue,systemImage:"scope")
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                        .foregroundStyle(.white).background(navy,in:RoundedRectangle(cornerRadius:20))
                }
            }
            ForEach(Array(discipline.skills.enumerated()),id:\.offset) { index,skill in
                let value = data.averages[skill]
                let level = model.earnedLevel(skill,discipline:discipline,average:value)
                Button {
                    targets = false
                    selected = skill
                } label: {
                    VStack(alignment:.leading,spacing:9) {
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text("SKILL \(index+1)").font(.caption2.bold()).tracking(2)
                                Text(skill.rawValue).font(MosFont.of(17,.semibold)).multilineTextAlignment(.leading)
                            }
                            Spacer()
                            badge(level)
                        }
                        GeometryReader { proxy in
                            HStack(spacing:2) {
                                ForEach(1...30,id:\.self) { i in
                                    Capsule().fill(i <= (level ?? 0) ? (i <= 15 ? navy : teal) : Color.gray.opacity(0.18))
                                }
                            }.frame(width:proxy.size.width,height:7)
                        }.frame(height:7)
                        HStack { Text("Intermediate"); Spacer(); Text("Advanced"); Spacer(); Text("Expert") }.font(.caption2)
                    }.padding(18).background(.white.opacity(0.91),in:RoundedRectangle(cornerRadius:24))
                }
            }
            Text("Top \(data.included) matching segments from the last 50 · estimated from boot motion").font(.footnote)
        }
    }

    private func badge(_ n: Int?) -> some View {
        VStack { Text("LEVEL").font(.system(size:9,weight:.bold)); Text(n.map(String.init) ?? "–").font(.headline) }
            .foregroundStyle(.white).frame(width:52,height:50)
            .background(n == nil ? Color.gray : Color(hex:0x00A88E),in:RoundedRectangle(cornerRadius:15))
    }

    private func lesson(_ skill:SkiSkill) -> some View {
        let current = model.earnedLevel(skill,discipline:discipline,average:report.averages[skill])
        let next = min(30,(current ?? 0)+1)
        return VStack(alignment:.leading,spacing:16) {
            Text(skill.rawValue).font(.title2.bold())
            Text(skill.tip)
            VStack(spacing:16) {
                Text("HOW TO LEVEL UP").font(.caption.bold()).tracking(2)
                HStack { badge(current); Image(systemName:"arrow.right"); badge(next) }
                TurnStory(skill:skill)
                DisclosureGroup("LEVEL \(next) TARGETS",isExpanded:$targets) {
                    LabeledContent(skill.rawValue,value:String(format:"%.1f",skill.target(next))+skill.unit)
                    Text("16 hits in 20 eligible turns · " + discipline.rawValue).font(.caption)
                }
                Button {
                    model.train(skill,discipline:discipline,level:next)
                    train()
                } label: {
                    Text("TRAIN NOW  ›").font(.headline).frame(maxWidth:.infinity,minHeight:52)
                        .overlay(Capsule().stroke(navy))
                }
            }.padding(18).background(.white,in:RoundedRectangle(cornerRadius:26))
            Button { drill.toggle() } label: {
                Label("Drill · " + skill.exercise.rawValue,systemImage:"play.circle.fill").font(.headline).padding()
            }
            if drill { Text(skill.exercise.instruction).padding().background(.white,in:RoundedRectangle(cornerRadius:18)) }
        }
    }
}

private struct TurnStory: View {
    let skill:SkiSkill
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval:1/30,paused:reduce)) { clock in
            Canvas { context,size in
                let t = reduce ? 0.75 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:5)/5
                let amplitude = Double(size.width) * (skill == .linking ? 0.22 : 0.30)
                for side in [-1.0,1.0] {
                    var path = Path()
                    for i in 0...100 {
                        let u = Double(i)/100
                        let x = Double(size.width)/2 + side*6 + sin(u*2*Double.pi)*amplitude
                        let p = CGPoint(x:x,y:18+u*(Double(size.height)-36))
                        if i == 0 { path.move(to:p) } else { path.addLine(to:p) }
                        if i == Int(t*100) {
                            context.fill(Path(ellipseIn:CGRect(x:x-5,y:Double(p.y)-5,width:10,height:10)),with:.color(teal))
                        }
                    }
                    context.stroke(path,with:.color(navy.opacity(0.68)),style:StrokeStyle(lineWidth:4,lineCap:.round))
                }
            }
        }.frame(height:235).background(Color(hex:0xECF3F8),in:RoundedRectangle(cornerRadius:24))
         .accessibilityLabel("Example turn path")
    }
}

struct Versatility: View {
    let best:[Discipline:Int]
    var body: some View {
        VStack(spacing:10) {
            Text("Versatility").font(.headline)
            Canvas { c,s in
                let center = CGPoint(x:s.width/2,y:s.height/2)
                let radius = max(1,min(Double(s.width)/2-55,Double(s.height)/2-30))
                func point(_ i:Int,_ r:Double) -> CGPoint {
                    let a = Double(i)*2*Double.pi/5-Double.pi/2
                    return CGPoint(x:Double(center.x)+r*cos(a),y:Double(center.y)+r*sin(a))
                }
                for ring in 1...4 {
                    let points = (0...5).map { point($0,radius*Double(ring)/4) }
                    var path = Path()
                    path.addLines(points)
                    c.stroke(path,with:.color(navy.opacity(0.16)),lineWidth:1)
                }
                var shape = Path()
                for (i,d) in Discipline.allCases.enumerated() {
                    let score = best[d]
                    let p = point(i,radius*Double(score ?? 0)/160)
                    let label = Text(d.rawValue + "\n" + (score.map(String.init) ?? "–")).font(.caption2.bold()).foregroundColor(navy)
                    c.draw(label,at:point(i,radius+24))
                    if i == 0 { shape.move(to:p) } else { shape.addLine(to:p) }
                }
                shape.closeSubpath()
                c.fill(shape,with:.color(teal.opacity(0.3)))
                c.stroke(shape,with:.color(teal),lineWidth:2)
            }.frame(height:232)
        }.padding().background(.white.opacity(0.8),in:RoundedRectangle(cornerRadius:26))
    }
}

struct TipJournal: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                let tips = model.tips.filter { Calendar.current.isDateInToday($0.time) }
                if tips.isEmpty { Text("Your spoken coaching tips will appear here.") }
                ForEach(tips) { tip in
                    Button { model.repeatTip(tip.text) } label: {
                        VStack(alignment:.leading,spacing:8) {
                            Label(tip.time.formatted(date:.omitted,time:.shortened),systemImage:"speaker.wave.2").font(.caption)
                            Text(tip.text)
                        }.padding(.vertical,8)
                    }
                }
            }.navigationTitle("Today’s tips").toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct SeasonRecords:View {
    let runs:[Run]
    let segments:[SkillSegment]
    let select:(Run)->Void
    private var days:Int { Set(runs.map { Calendar.current.startOfDay(for:$0.start) }).count }
    private var leaders:[Run] {
        var winners = [String:Run]()
        for run in runs {
            let summary = run.summary
            guard summary.phone == nil,summary.hasGap != true,let score = summary.moIQ ?? summary.quality?.iq else { continue }
            let key = run.rough ? "Uneven" : "Smooth"
            if let old = winners[key]?.summary, (old.moIQ ?? old.quality?.iq ?? 0) >= score { continue }
            winners[key] = run
        }
        return ["Smooth","Uneven"].compactMap { winners[$0] }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("This season").font(.headline)
            Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:10) {
                GridRow {
                    Text("\(days) days")
                    Text("\(runs.count) runs")
                }
                GridRow {
                    Text("\(runs.reduce(0) { $0+$1.turnCount }) turns")
                    Text("\(segments.count) segments")
                }
                GridRow {
                    Text(Show.int(runs.reduce(0.0) { $0+$1.descent })+" m vertical")
                    Text(Show.decimal(runs.reduce(0.0) { $0+$1.distance }/1000)+" km")
                }
            }.font(.subheadline.monospacedDigit())
            if !leaders.isEmpty {
                Text("Highest Ski:IQ · estimated surface").font(.subheadline.bold())
                ForEach(leaders) { run in
                    Button { select(run) } label: {
                        HStack {
                            Text(run.rough ? "Uneven" : "Smooth")
                            Spacer()
                            Text(String(run.summary.moIQ ?? run.summary.quality?.iq ?? 0)).font(.headline)
                            Image(systemName:"chevron.right")
                        }.frame(minHeight:44)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
            .background(.white.opacity(0.82),in:RoundedRectangle(cornerRadius:24))
    }
}
