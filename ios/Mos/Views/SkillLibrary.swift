import MosCoachCore
import MosFusion
import SwiftUI

struct SkillRoute: Hashable {
    var card: PathSkill
}

extension Discipline {
    /// The documented cards of the style and then the own skills that have no counterpart there.
    var cards: [PathSkill] { path + extras }
}

extension PathSkill {
    func text(_ value: Double) -> String {
        switch source {
        case .skill(let s): return s.text(value)
        case .metric(let m): return m.text(value)
        case .none: return "--"
        }
    }
}

struct CoachingTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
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
            // The styles stay in place, the cards run through below them.
            VStack(spacing: 0) {
                styles.padding(.bottom, 9)
                ScrollView {
                    VStack(spacing: 16) {
                        if !model.hidesScores { seasonBest(report) }
                        ForEach(Array(discipline.cards.enumerated()), id: \.element) { i, item in
                            Button { lesson = SkillRoute(card: item) } label: { card(i, item, report) }
                                .accessibilityHint(item.leveled ? model.levelNote(item, report) : item.basis)
                        }
                        Text(report.included == 0 ? "Ski three turns in a row in this style to get your first levels."
                             : "Based on your best \(report.included) of the last 50 segments. Estimated from boot motion.")
                            .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center).padding(.horizontal, 20)
                    }.padding(.top, 4).padding(.bottom, 20).frame(maxWidth: 650).frame(maxWidth: .infinity)
                }
            }
            .background(MosColor.background)
            .pageTitle("Coaching", root: true)
            .barButton(.topBarTrailing) {
                Menu {
                    Button("Today's tips", systemImage: "text.bubble") { tips = true }
                    Button("Recent performance", systemImage: "chart.bar") { leaders = true }
                } label: { Image(systemName: "ellipsis").foregroundStyle(MosColor.text).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel("More coaching options")
            }
            .navigationDestination(item: $lesson) { route in
                SkillLesson(route: route, report: SkillReport(newestFirst: segments, discipline: route.card.discipline), openSki: openSki)
            }
        }
        .sheet(isPresented: $tips) { TipJournal() }
        .sheet(isPresented: $leaders) { performance(report).scoreCurtain(.sheet) }
        .onAppear {
            discipline = lesson?.card.discipline ?? model.discipline
            #if DEBUG
            if UserDefaults.standard.string(forKey: "review") == "42" { leaders = true }
            #endif
        }
    }

    private var styles: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Discipline.allCases, id: \.self) { item in
                        let on = item == discipline
                        Button {
                            withAnimation(.spring(duration: 0.3)) { discipline = item; reader.scrollTo(item, anchor: .center) }
                        } label: {
                            HStack(spacing: 9) {
                                DisciplineIcon(discipline: item)
                                Caps(item.rawValue, size: 11, color: on ? .white : MosColor.secondary)
                            }
                            .padding(.leading, 9).padding(.trailing, 15).frame(minHeight: 45)
                            .background(on ? MosColor.chip : MosColor.card, in: Capsule()).contentShape(Rectangle())
                        }.id(item).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 15)
            }
            .onAppear { reader.scrollTo(discipline, anchor: .center) }
            .sensoryFeedback(.selection, trigger: discipline)
        }
    }

    /// The colour follows the score. The reference proves only 91, 155, 158 and 161, the limits 120 and 160 are Alto's own.
    private static func seasonFill(_ best: Int?) -> AnyShapeStyle {
        func fade(_ a: UInt32, _ b: UInt32) -> AnyShapeStyle {
            AnyShapeStyle(LinearGradient(colors: [Color(hex: a), Color(hex: b)], startPoint: .leading, endPoint: .trailing))
        }
        guard let best else { return AnyShapeStyle(Color(hex: 0xB4C5D3)) }
        if best >= 160 { return AnyShapeStyle(MosColor.coaching) }
        return best >= 120 ? fade(0x25262F, 0x484955) : fade(0xD6915B, 0xF1AA7C)
    }

    /// Points between the best score of the first day in this style and the best of the season. nil without a second day or a gain.
    private var gain: Int? {
        let own = entries.comparable(\.segment).filter { $0.segment.discipline == discipline }
        guard let first = own.map(\.day).min(), let best = own.map(\.segment.iq).max(),
              let start = own.filter({ Calendar.current.isDate($0.day, inSameDayAs: first) }).map(\.segment.iq).max(), best > start else { return nil }
        return best - start
    }

    /// White is hard to read on the orange and on the grey without a score.
    private static func seasonText(_ best: Int?) -> Color { (best ?? 0) >= 120 ? .white : Color(hex: 0x25262F) }

    private func seasonBest(_ report: SkillReport) -> some View {
        let best = report.best[discipline]
        // As the reference in the normal view. With Increase Contrast dark text on the same gradient, at least 6 to 1;
        // the dark card of 120 to 159 keeps white, which is readable there.
        let dark = best.map { $0 >= 120 && $0 < 160 } ?? false
        let ink: Color? = contrast == .increased && !dark ? GradientText.ink : nil
        let caption: Color = ink ?? Self.seasonText(best)
        return Button { leaders = true } label: {
            HStack {
                ScoreTile(score: best, label: "Segment", onDark: dark)
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Caps("Season best", size: 14, color: caption)
                    if let gain { Text("+\(gain) since season start").font(MosFont.of(12, .medium)).foregroundStyle(caption) }
                }.padding(.trailing, 12)
            }
            .padding(13).frame(minHeight: 105)
            .background(Self.seasonFill(best), in: RoundedRectangle(cornerRadius: 38, style: .continuous))
            .contentTransition(.opacity)
        }.padding(.horizontal, 15).accessibilityHint("Shows your recent scores")
    }

    private func isEstimate(_ item: PathSkill, _ report: SkillReport) -> Bool {
        item.leveled && model.levels.earned(item) == nil && model.levels.history(item) == nil && model.levels.estimate(item, report) != nil
    }

    private func card(_ i: Int, _ item: PathSkill, _ report: SkillReport) -> some View {
        let earned = model.levels.earned(item)
        let level = earned ?? model.levels.estimate(item, report)
        let recommended = report.recommendedCard == item
        // one short line says what kind of level it is, the whole sentence is in the lesson and read by VoiceOver
        let state: String? = !item.leveled ? nil : isEstimate(item, report) ? "Estimated · not earned yet" : level == nil ? "No level yet" : nil
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Caps("Skill \(i + 1)" + (recommended ? " (recommended)" : ""), size: 11)
                        .lineLimit(typeSize >= .xLarge ? nil : 1).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
                    Text(item.title).font(MosFont.of(15, .medium)).multilineTextAlignment(.leading)
                    if let state { Text(state).font(MosFont.of(12, .medium)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.leading) }
                }
                Spacer()
                // a grey shield is only an estimate
                if item.leveled { LevelBadge(level: level, reached: earned != nil) }
            }
            // a card without a level shows its reading
            if item.leveled {
                LevelTiles(level: level).opacity(earned == nil ? 0.45 : 1)
            } else {
                if let average = report.average(item) { Text("Your average: \(item.text(average))").font(MosFont.of(13, .medium)) }
                if let note = report.wedgeNote(item) { Text(note).font(MosFont.of(13, .medium)).multilineTextAlignment(.leading) }
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 20).frame(minHeight: 143)
        .background {
            let shape = RoundedRectangle(cornerRadius: 38, style: .continuous)
            shape.fill(MosColor.card)
            if recommended {
                shape.fill(LinearGradient(colors: [Color(hex: 0xD0F3F2), .white, MosColor.card], startPoint: .leading, endPoint: .trailing))
            }
        }
        .padding(.horizontal, 15)
    }

    /// The segments behind `SkillReport.leaders`.
    private var top: [SeasonIndex.Entry] {
        Array(entries.prefix(50).comparable(\.segment).filter { $0.segment.discipline == discipline }.sorted { $0.segment.iq > $1.segment.iq }.prefix(5))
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
                        ForEach(discipline.cards.filter(\.measured)) { item in
                            NavigationLink {
                                SkillLesson(route: SkillRoute(card: item), report: report) { leaders = false; openSki() }
                            } label: {
                                HStack {
                                    Text(item.title).multilineTextAlignment(.leading)
                                    Spacer()
                                    Text(report.average(item).map { item.text($0) } ?? "--").monospacedDigit()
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

extension AppModel {
    /// Says which level was earned in training and which one is only estimated from segments.
    func levelNote(_ card: PathSkill, _ report: SkillReport) -> String {
        let estimate = levels.estimate(card, report)
        if let history = levels.history(card) {
            return history + (estimate.map { "\nEstimate from your recent segments: level \($0)." } ?? "")
        }
        if let estimate { return "Estimated from your segments: level \(estimate). Not earned yet." }
        if report.included == 0 { return "No level yet. It needs a segment of three turns in a row in this style, measured with both boot sensors." }
        let support = report.support(card)
        if support >= SkillReport.neededSupport { return "No level yet. Your value is below level 1." }
        return "No estimate yet: \(support) of your best \(report.included) segments have this value, \(SkillReport.neededSupport) are needed."
    }
}

extension SkiSkill {
    func text(_ value: Double) -> String { self == .force ? Show.decimal(value) + " g" : Show.int(value) + unit }
}

struct SkillLesson: View {
    @Environment(AppModel.self) private var model
    let route: SkillRoute
    let report: SkillReport
    let openSki: () -> Void
    @State private var targets = false
    @State private var drill: Exercise?
    @State private var lesson: TeachingCard?

    private var card: PathSkill { route.card }
    private var average: Double? { report.average(card) }
    /// The drill of this skill first, then the others that fit the style.
    private var drills: [Exercise] {
        var list = [card.exercise]
        for e in card.discipline.cards.map(\.exercise) where !list.contains(e) { list.append(e) }
        return list
    }

    var body: some View {
        let current = model.levels.earned(card) ?? model.levels.estimate(card, report)
        let next = model.levels.next(card, report) ?? 1
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Caps("Skill \((card.discipline.cards.firstIndex(of: card) ?? 0) + 1)", size: 11)
                    Text(card.title).font(MosFont.of(15, .medium))
                    Text(card.tip).font(MosFont.of(14)).foregroundStyle(MosColor.secondary).lineSpacing(3)
                    Text(card.basis).font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(24).instrumentCard().padding(.bottom, 12)
                VStack(spacing: 16) {
                    Caps(card.leveled ? "How to level up" : "How to practise", size: 12, color: MosColor.text).frame(maxWidth: .infinity, alignment: .leading)
                    if card.leveled {
                        HStack(spacing: 14) {
                            LevelBadge(level: current, reached: model.levels.earned(card) != nil, width: 66)
                            if !model.levels.completed(card) {
                                Image(systemName: "arrow.right").font(.system(size: 18))
                                LevelBadge(level: next, reached: false, width: 66)
                            }
                        }
                    }
                    if card.leveled {
                        Text(model.levels.completed(card) ? "All 30 levels earned. Free practice from here." : model.levelNote(card, report))
                            .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                    }
                    if card.leveled && model.usesPhone {
                        Text("Levels need both boot sensors. The iPhone alone only records the run.")
                            .font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                    }
                    if let note = report.wedgeNote(card) { Text(note).font(MosFont.of(13, .medium)).multilineTextAlignment(.center) }
                    if !card.leveled, let average { Text("Your average: \(card.text(average))").font(MosFont.of(14, .medium)) }
                    if model.card == card && model.mode == .pro {
                        if !model.training.hits.isEmpty {
                            Caps("Your last \(model.training.hits.count) turns", size: 10)
                            HitDots(hits: model.training.hits)
                        }
                        Text(model.training.explanation(card)).font(MosFont.of(12)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
                    }
                    LessonStory(card: card)
                    VStack(spacing: 10) {
                        if card.leveled { goals(next) }
                        // a chosen mute stays
                        Button {
                            model.train(card, level: next)
                            openSki()
                        } label: { HStack(spacing: 12) { Text(card.leveled ? "TRAIN NOW" : "PRACTICE NOW"); Image(systemName: "chevron.right") } }
                            .buttonStyle(MainPillStyle(outlined: true))
                    }
                }.padding(.horizontal, 16).padding(.vertical, 22).instrumentCard()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 15) { ForEach(drills, id: \.self) { item in Button { drill = item } label: { drillCard(item) } } }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned).safeAreaPadding(.horizontal, 26).padding(.horizontal, -15)
                Caps("Technique cards", size: 12, color: MosColor.text).padding(.horizontal, 8).padding(.top, 8)
                ForEach(TeachingCard.cards(for: card), id: \.self) { teaching in
                    Button { lesson = teaching } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(teaching.rawValue).font(MosFont.of(15, .medium)).padding(.horizontal, 26).frame(minHeight: 60)
                            TeachingDrawing(card: teaching, height: 180).allowsHitTesting(false)
                        }.frame(maxWidth: .infinity, alignment: .leading).background(MosColor.card)
                            .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
                    }.accessibilityHint("Shows the steps")
                }
            }.padding(.horizontal, 15).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.background).foregroundStyle(MosColor.text)
        .pageTitle(card.discipline.rawValue)
        .sheet(item: Binding(get: { drill.map(DrillPick.init) }, set: { drill = $0?.exercise })) { DrillDetail(exercise: $0.exercise, narrow: card.skill == .linking) }
        .sheet(item: Binding(get: { lesson.map(CardPick.init) }, set: { lesson = $0?.card })) { TeachingSheet(card: $0.card) }
    }

    private func goals(_ next: Int) -> some View {
        VStack(spacing: 0) {
            Button { withAnimation(.spring(duration: 0.35)) { targets.toggle() } } label: {
                HStack {
                    Caps("Level \(next) targets", size: 12, color: MosColor.text)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(targets ? 180 : 0))
                }.padding(.horizontal, 24).frame(minHeight: 66).contentShape(Rectangle())
            }.accessibilityValue(targets ? "Expanded" : "Collapsed")
            if targets {
                VStack(spacing: 10) {
                    Text("16 of your last 20 turns in \(card.discipline.rawValue) with\(card.lowerIsBetter ? " at most" : ""):").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                        .multilineTextAlignment(.center).padding(.top, 4).padding(.bottom, 8)
                    if let target = card.target(next) { goal(card.title, card.text(target)) }
                    if let average { goal("You now", card.text(average)) }
                }.padding([.horizontal, .bottom], 13)
            }
        }.background(MosColor.tile, in: RoundedRectangle(cornerRadius: 38, style: .continuous)).clipped()
    }
    private func goal(_ title: String, _ value: String) -> some View {
        HStack { Caps(title, size: 10.5, color: MosColor.text).multilineTextAlignment(.leading); Spacer(); Text(value).font(MosFont.of(14, .bold)).monospacedDigit() }
            .padding(.horizontal, 22).frame(minHeight: 50).background(MosColor.card, in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private func drillCard(_ item: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Caps("Drill", size: 11)
                Text(item.rawValue).font(MosFont.of(15, .medium)).lineLimit(2)
            }.padding(.horizontal, 26).padding(.top, 4).frame(minHeight: 67)
            TurnStory(narrow: card.skill == .linking, height: 378, radius: 0).allowsHitTesting(false).overlay {
                Image(systemName: "play.fill").font(.system(size: 24)).foregroundStyle(MosColor.navy)
            }
        }.frame(width: 292).background(MosColor.card).clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
    }
}

private struct CardPick: Identifiable {
    let card: TeachingCard
    var id: String { card.rawValue }
}

private struct DrillPick: Identifiable {
    let exercise: Exercise
    var id: String { exercise.rawValue }
}

struct DrillDetail: View {
    @Environment(\.dismiss) private var dismiss
    let exercise: Exercise
    var narrow = false
    /// Different drills show different movements. Without an own drawing it stays the turn path.
    @ViewBuilder private var story: some View {
        if let card = TeachingCard.card(for: exercise) {
            TeachingDrawing(card: card, height: 500)
        } else {
            TurnStory(narrow: narrow, height: 500, radius: 0)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                story.overlay(alignment: .bottomLeading) {
                    Text(exercise.rawValue).font(MosFont.of(18, .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 15).padding(.bottom, 40).frame(maxWidth: .infinity, minHeight: 130, alignment: .bottomLeading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.6), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                        .overlay(alignment: .bottom) { StoryBar().padding(.horizontal, 15).padding(.bottom, 22) }
                }
                Text("How do I do it?").font(MosFont.of(16, .semibold)).padding(.horizontal, 22)
                ForEach(exercise.steps, id: \.self) { step in
                    HStack(alignment: .firstTextBaseline, spacing: 11) { Circle().frame(width: 5, height: 5); Text(step).font(MosFont.of(15)) }.padding(.horizontal, 26)
                }
                Text("The animation shows an example path, not your skiing.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary).padding(.horizontal, 22)
            }.padding(.bottom, 30)
        }.background(MosColor.card).foregroundStyle(MosColor.text).presentationDragIndicator(.hidden)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).foregroundStyle(MosColor.text).frame(width: 48, height: 48)
            }.padding(6).accessibilityLabel("Close")
        }
    }
}

/// Position inside the five seconds of the example.
private struct StoryBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduce)) { clock in
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.4))
                Capsule().fill(.white).frame(width: geo.size.width * CGFloat(TurnStory.phase(clock.date, reduce)))
            }
        }.frame(height: 4).accessibilityHidden(true)
    }
}

/// Example of the skill with its instructions one after the other. A tap goes on to the next one.
private struct LessonStory: View {
    let card: PathSkill
    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        let steps = card.exercise.steps
        Button { withAnimation(.easeInOut(duration: 0.25)) { shown = (shown + 1) % steps.count } } label: {
            TurnStory(narrow: card.skill == .linking, height: 427, radius: 38)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 24) {
                        Text(steps[shown]).font(MosFont.of(14, .medium)).lineSpacing(3).multilineTextAlignment(.leading)
                            .padding(.horizontal, 15).padding(.vertical, 9)
                            .background(MosColor.card.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        HStack(spacing: 5) {
                            ForEach(steps.indices, id: \.self) { i in
                                Capsule().fill(MosColor.navy.opacity(i <= shown ? 0.85 : 0.2)).frame(width: 36, height: 3)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.horizontal, 20).padding(.bottom, 16)
                }
        }
        .accessibilityLabel(steps[shown]).accessibilityHint("Shows the next instruction")
        .task(id: shown) {
            guard !reduce else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.25)) { shown = (shown + 1) % steps.count } }
        }
    }
}

struct TurnStory: View {
    var narrow = false
    var height:CGFloat = 235
    var radius:CGFloat = 32
    static func phase(_ date:Date,_ still:Bool) -> Double {
        still ? 0.75 : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:5)/5
    }
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval:1/30,paused:reduce)) { clock in
            Canvas { context,size in
                let t = Self.phase(clock.date,reduce)
                let amplitude = Double(size.width) * (narrow ? 0.22 : 0.30)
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
        }.frame(height:height).background(MosColor.tile,in:RoundedRectangle(cornerRadius:radius,style:.continuous))
         .overlay(alignment:.topLeading) { ExampleTag() }
         .accessibilityLabel("Example turn path")
    }
}

/// Marks a drawing that does not come from a recording.
struct ExampleTag: View {
    var body: some View { Caps("Example",size:9).padding(18).allowsHitTesting(false) }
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
            VStack(spacing: 6) {
            Button { model.repeatTip(tip.text) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        if let style = tip.discipline {
                            DisciplineIcon(discipline: style, size: 22)
                            Caps(style.rawValue, size: 10.5, color: MosColor.text)
                            Spacer(minLength: 0)
                        }
                        Text(Show.clock(tip.time)).font(MosFont.of(10.5)).foregroundStyle(MosColor.secondary)
                    }
                    Text(tip.text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary).lineSpacing(3).multilineTextAlignment(.leading)
                    // older tips carry no playback state and claim nothing
                    if tip.playback != nil {
                        Label(tip.heard ? "Heard" : "Not heard to the end", systemImage: tip.heard ? "checkmark" : "exclamationmark.circle")
                            .font(MosFont.of(10.5)).foregroundStyle(MosColor.secondary)
                    }
                }.frame(maxWidth: .infinity, minHeight: 111, alignment: .leading).padding(.horizontal, 24)
                    .background(MosColor.card, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
            }.accessibilityHint("Plays the tip again while you are not skiing")
            if tip.runID != nil { OtherTip(text: tip.text) }
            }
        }
    }
}

/// Another way to say a written recommendation that did not help. Only text: the tip itself stays as it was.
private struct OtherTip: View {
    let text: String
    @State private var shown = -1
    var body: some View {
        let others = SkillAxis.otherAdvices(in: text)
        if !others.isEmpty {
            VStack(spacing: 6) {
                if shown >= 0 {
                    Text(others[shown % others.count]).font(MosFont.of(13)).lineSpacing(3).multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                Button("Try another tip") { shown += 1 }.font(MosFont.of(12, .medium)).foregroundStyle(MosColor.deepTeal).frame(minHeight: 44)
            }
        }
    }
}

/// Skills trained on one day and the level really earned on it. Empty for days without training.
struct TrainedSkillsCard: View {
    @Environment(AppModel.self) private var model
    let date: Date
    private func kind(_ practice: Practice) -> String { if case .card(let card) = practice { return card.discipline.rawValue } else { return "Drill" } }
    var body: some View {
        let entries = model.trainingDays.entries(on: date)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Caps("Skills trained", size: 12, color: MosColor.text)
                ForEach(entries) { entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.practice.title).font(MosFont.of(14, .medium))
                            Text("\(kind(entry.practice)) \u{00B7} \(entry.turns) counted turn\(entry.turns == 1 ? "" : "s")" + (entry.earned == nil ? " \u{00B7} no new level" : ""))
                                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                        }
                        Spacer(minLength: 0)
                        // the shield belongs to the 30 levels of a skill, a drill has 20 of its own
                        if let level = entry.earned {
                            if case .card = entry.practice { LevelBadge(level: level, width: 44) } else { Text("Drill level \(level)").font(MosFont.of(12, .medium)) }
                        }
                    }.accessibilityElement(children: .combine)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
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
