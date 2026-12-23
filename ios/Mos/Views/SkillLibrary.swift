import MosCoachCore
import MosFusion
import SwiftUI

struct SkillRoute: Hashable {
    var skill: SkiSkill
    var discipline: Discipline
}

struct CoachingTab: View {
    @Environment(AppModel.self) private var model
    let entries: [SeasonIndex.Entry]
    private var segments: [SkillSegment] { entries.map(\.segment) }
    @Binding var lesson: SkillRoute?
    let openSki: () -> Void
    @State private var discipline = Discipline.carving
    @State private var leaders = false
    @State private var tips = false

    var body: some View {
        let report = SkillReport(newestFirst: segments, discipline: discipline)
        NavigationStack {
            ScrollView {
                VStack(spacing: 15) {
                    styles
                    seasonBest(report)
                    ForEach(Array(discipline.skills.enumerated()), id: \.element) { i, skill in
                        Button { lesson = SkillRoute(skill: skill, discipline: discipline) } label: { card(i, skill, report) }
                    }
                    Text(report.included == 0 ? "Ski three turns in a row in this style to get your first levels."
                         : "Based on your best \(report.included) of the last 50 segments. Estimated from boot motion.")
                        .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center).padding(.horizontal, 20)
                }.padding(.vertical, 8).padding(.bottom, 12).frame(maxWidth: 648).frame(maxWidth: .infinity)
            }
            .background(MosColor.background)
            .pageTitle("Coaching", root: true)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Today's tips", systemImage: "text.bubble") { tips = true }
                        Button("Recent performance", systemImage: "chart.bar") { leaders = true }
                    } label: { Image(systemName: "ellipsis").foregroundStyle(MosColor.text) }.accessibilityLabel("More coaching options")
                }
            }
            .navigationDestination(item: $lesson) { route in
                SkillLesson(route: route, average: SkillReport(newestFirst: segments, discipline: route.discipline).averages[route.skill], openSki: openSki)
            }
        }
        .sheet(isPresented: $tips) { TipJournal() }
        .sheet(isPresented: $leaders) { performance(report) }
        .onAppear {
            discipline = lesson?.discipline ?? model.discipline
            #if DEBUG
            if UserDefaults.standard.string(forKey: "review") == "42" { leaders = true }
            #endif
        }
    }

    private var styles: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(Discipline.allCases, id: \.self) { item in
                        let on = item == discipline
                        Button {
                            withAnimation(.spring(duration: 0.3)) { discipline = item; reader.scrollTo(item, anchor: .center) }
                        } label: {
                            HStack(spacing: 9) {
                                DisciplineIcon(discipline: item)
                                Caps(item.rawValue, size: 11, color: on ? .white : MosColor.secondary)
                            }
                            .padding(.leading, 9).padding(.trailing, 15).frame(height: 43)
                            .background(on ? MosColor.chip : MosColor.card, in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
                        }.id(item).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 14)
            }
            .onAppear { reader.scrollTo(discipline, anchor: .center) }
            .sensoryFeedback(.selection, trigger: discipline)
        }
    }

    private func seasonBest(_ report: SkillReport) -> some View {
        let best = report.best[discipline]
        return Button { leaders = true } label: {
            HStack {
                ScoreTile(score: best, color: best == nil ? MosColor.secondary : .white)
                Spacer()
                Caps("Season best", size: 14, color: best == nil ? MosColor.secondary : .white).padding(.trailing, 18)
            }
            .padding(13).frame(height: 107)
            .background(best == nil ? MosColor.tile : Color(hex: 0x1D1D22), in: RoundedRectangle(cornerRadius: 38, style: .continuous))
            .contentTransition(.opacity)
        }.padding(.horizontal, 14).accessibilityHint("Shows your recent scores")
    }

    private func card(_ i: Int, _ skill: SkiSkill, _ report: SkillReport) -> some View {
        let level = model.earnedLevel(skill, discipline: discipline, average: report.averages[skill])
        let recommended = report.recommended == skill
        return VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Caps("Skill \(i + 1)" + (recommended ? " (recommended)" : ""), size: 11)
                    Text(skill.rawValue).font(MosFont.of(16, .medium)).multilineTextAlignment(.leading)
                }
                Spacer()
                LevelBadge(level: level)
            }
            LevelTiles(level: level)
        }
        .padding(.horizontal, 24).padding(.vertical, 20).frame(minHeight: 143)
        .background {
            let shape = RoundedRectangle(cornerRadius: 38, style: .continuous)
            shape.fill(MosColor.card)
            if recommended {
                shape.fill(LinearGradient(colors: [MosColor.mint.opacity(0.6), MosColor.mint.opacity(0.1), MosColor.mint.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .padding(.horizontal, 14)
    }

    /// The segments behind `SkillReport.leaders`.
    private var top: [SeasonIndex.Entry] {
        Array(entries.prefix(50).filter { $0.segment.discipline == discipline }.sorted { $0.segment.iq > $1.segment.iq }.prefix(5))
    }

    private func performance(_ report: SkillReport) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 18) {
                        Caps("Best segments, \(discipline.rawValue)", size: 12, color: MosColor.text)
                        if report.leaders.isEmpty {
                            Text("Record a segment with three turns in a row in this style.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                            Button("OPEN SKI") { leaders = false; openSki() }.buttonStyle(MainPillStyle(outlined: true))
                        }
                        SegmentBars(entries: top)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
                    VStack(alignment: .leading, spacing: 4) {
                        Caps("Average per skill", size: 12, color: MosColor.text)
                        ForEach(discipline.skills, id: \.self) { skill in
                            NavigationLink {
                                SkillLesson(route: SkillRoute(skill: skill, discipline: discipline), average: report.averages[skill]) { leaders = false; openSki() }
                            } label: {
                                HStack {
                                    Text(skill.rawValue).multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(report.averages[skill].map { skill.text($0) } ?? "--").monospacedDigit()
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                }.font(MosFont.of(14)).frame(minHeight: 44).contentShape(Rectangle())
                            }.accessibilityHint("Opens the lesson")
                        }
                    }.padding(22).instrumentCard()
                }.padding(14)
            }.background(MosColor.background).foregroundStyle(MosColor.text)
                .pageTitle("Recent performance", root: true)
                .toolbar { Button("Done") { leaders = false } }
                .navigationDestination(for: Route.self) { RouteScreen(route: $0) }
        }.buttonStyle(.plain)
    }
}

extension SkiSkill {
    func text(_ value: Double) -> String { self == .force ? Show.decimal(value) + " g" : Show.int(value) + unit }
}

struct SkillLesson: View {
    @Environment(AppModel.self) private var model
    let route: SkillRoute
    let average: Double?
    let openSki: () -> Void
    @State private var targets = false
    @State private var drill: Exercise?

    private var skill: SkiSkill { route.skill }
    /// The drill of this skill first, then the others that fit the style.
    private var drills: [Exercise] {
        var list = [skill.exercise]
        for e in route.discipline.skills.map(\.exercise) where !list.contains(e) { list.append(e) }
        return list
    }

    var body: some View {
        let current = model.earnedLevel(skill, discipline: route.discipline, average: average)
        let next = min(30, (current ?? 0) + 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Skill \((route.discipline.skills.firstIndex(of: skill) ?? 0) + 1)", size: 11)
                    Text(skill.rawValue).font(MosFont.of(17, .medium))
                    Text(skill.tip).font(MosFont.of(14)).foregroundStyle(MosColor.secondary).lineSpacing(3)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24).instrumentCard(37)
                VStack(spacing: 19) {
                    Caps("How to level up", size: 12, color: MosColor.text).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 14) {
                        LevelBadge(level: current, width: 62)
                        if current != 30 {
                            Image(systemName: "arrow.right").font(.system(size: 18))
                            LevelBadge(level: next, reached: false, width: 62)
                        }
                    }
                    TurnStory(skill: skill)
                    goals(next)
                    Button {
                        model.train(skill, discipline: route.discipline, level: next)
                        model.muted = false
                        openSki()
                    } label: { HStack(spacing: 12) { Text("TRAIN NOW"); Image(systemName: "chevron.right") } }
                        .buttonStyle(MainPillStyle(outlined: true))
                }.padding(22).instrumentCard(37)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(drills, id: \.self) { item in Button { drill = item } label: { drillCard(item) } } }
                }
            }.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle(route.discipline.rawValue)
        .sheet(item: Binding(get: { drill.map(DrillPick.init) }, set: { drill = $0?.exercise })) { DrillDetail(exercise: $0.exercise, skill: skill) }
    }

    private func goals(_ next: Int) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation(.spring(duration: 0.35)) { targets.toggle() } } label: {
                HStack {
                    Caps("Level \(next) targets", size: 12, color: MosColor.text)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(targets ? 180 : 0))
                }.padding(.horizontal, 22).frame(minHeight: 62).contentShape(Rectangle())
            }.accessibilityValue(targets ? "Expanded" : "Collapsed")
            if targets {
                VStack(spacing: 9) {
                    goal(skill.rawValue, skill.text(skill.target(next)))
                    goal("Hits needed", "16 of 20 turns")
                    goal("Style", route.discipline.rawValue)
                    if let average { goal("You now", skill.text(average)) }
                }.padding([.horizontal, .bottom], 13)
            }
        }.background(MosColor.tile, in: RoundedRectangle(cornerRadius: 31, style: .continuous)).clipped()
    }
    private func goal(_ title: String, _ value: String) -> some View {
        HStack { Text(title).font(MosFont.of(13)); Spacer(); Text(value).font(MosFont.of(14, .medium)).monospacedDigit() }
            .padding(.horizontal, 18).frame(minHeight: 48).background(MosColor.card, in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private func drillCard(_ item: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps("Drill", size: 11)
            Text(item.rawValue).font(MosFont.of(15, .medium))
            TurnStory(skill: skill).allowsHitTesting(false).overlay {
                Image(systemName: "play.fill").font(.system(size: 24)).foregroundStyle(MosColor.navy)
            }
        }.frame(width: 246, alignment: .leading).padding(20).instrumentCard(37)
    }
}

private struct DrillPick: Identifiable {
    let exercise: Exercise
    var id: String { exercise.rawValue }
}

struct DrillDetail: View {
    @Environment(\.dismiss) private var dismiss
    let exercise: Exercise
    let skill: SkiSkill
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TurnStory(skill: skill, height: 330).overlay(alignment: .topTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 48, height: 48) }
                        .padding(8).accessibilityLabel("Close")
                }
                Text(exercise.rawValue).font(MosFont.of(22, .medium)).padding(.horizontal, 22)
                Text("How do I do it?").font(MosFont.of(16, .semibold)).padding(.horizontal, 22)
                ForEach(exercise.steps, id: \.self) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 11) { Circle().frame(width: 5, height: 5); Text(step).font(MosFont.of(15)) }.padding(.horizontal, 26)
                }
                Text("The animation shows an example path, not your skiing.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 22)
            }.padding(.bottom, 30)
        }.background(MosColor.card).foregroundStyle(MosColor.text).presentationDragIndicator(.visible)
    }
}

struct TurnStory: View {
    let skill:SkiSkill
    var height:CGFloat = 235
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
                            context.fill(Path(ellipseIn:CGRect(x:x-5,y:Double(p.y)-5,width:10,height:10)),with:.color(MosColor.teal))
                        }
                    }
                    context.stroke(path,with:.color(MosColor.navy.opacity(0.75)),style:StrokeStyle(lineWidth:4,lineCap:.round))
                }
            }
        }.frame(height:height).background(MosColor.tile,in:RoundedRectangle(cornerRadius:32))
         .overlay(alignment:.bottomTrailing) { ExampleTag() }
         .accessibilityLabel("Example turn path")
    }
}

/// Marks a drawing that does not come from a recording.
struct ExampleTag: View {
    var body: some View { Caps("Example",size:9).padding(12).allowsHitTesting(false) }
}

struct TipList: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let tips = model.tips.filter { Calendar.current.isDateInToday($0.time) }
        if tips.isEmpty {
            HStack(spacing: 14) {
                Image(systemName: "figure.skiing.downhill").font(.system(size: 19)).foregroundStyle(MosColor.deepTeal)
                Text("Start skiing to see coaching here!").font(MosFont.of(14)).lineLimit(1).minimumScaleFactor(0.8)
            }.frame(maxWidth: .infinity, minHeight: 73).padding(.horizontal, 14).background(MosColor.card, in: Capsule())
        }
        ForEach(tips) { tip in
            Button { model.repeatTip(tip.text) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        Image(systemName: "speaker.wave.2").font(.system(size: 10)).foregroundStyle(MosColor.navy)
                            .frame(width: 22, height: 22).background(Color(hex: 0xC3D2DE), in: Circle())
                        Caps(Show.clock(tip.time), size: 10.5, color: MosColor.text)
                    }
                    Text(tip.text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).lineSpacing(3).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, minHeight: 111, alignment: .leading).padding(.horizontal, 24)
                    .background(MosColor.card, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
            }.accessibilityHint("Plays the tip again while you are not skiing")
        }
    }
}

struct TipJournal: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { VStack(spacing: 12) { TipList() }.padding(14) }
                .background(MosColor.tile).foregroundStyle(MosColor.text)
                .pageTitle("Today's tips", color: MosColor.tile, root: true)
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}
