import MosFusion
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

extension Show {
    static func degrees(_ v: Double?) -> String { v.map { int(abs($0)) + "°" } ?? "--" }
}

extension MotionReplay {
    @MainActor init(_ run: Run) {
        let a = RunAnalysis.of(run), s = run.summary
        self.init(track: a.track, turns: a.rows, phone: s.phone != nil, measured: s.measured, hasGap: s.hasGap == true)
    }

    /// Why there is nothing to see. nil if the run can be shown.
    var reason: (title: String, text: String)? {
        switch state {
        case .ready: nil
        case .empty: ("Nothing recorded", "This run has no recorded track.")
        case .phone: ("Recorded with the iPhone", "The iPhone alone cannot measure edge angles, so there is no motion to show.")
        case .gap: ("Sensor data has a gap", "Edge angles are missing for part of this run, so none are shown.")
        case .unmeasured: ("No reliable measurement", "No turn of this run has reliable edge angles.")
        }
    }

    /// Moment with the largest angle of a turn, for still pictures.
    func apex(_ i: Int) -> Double? {
        guard let range = range(ofTurn: i) else { return nil }
        return points.filter { range.contains($0.t) }.max { ($0.strongestEdge() ?? 0) < ($1.strongestEdge() ?? 0) }?.t
    }
}

/// Card for a run or a segment. Shows one still moment and opens the replay.
struct MotionCard: View {
    let run: Run
    /// Position in the turns of the run, for example the turn that was picked in a chart.
    var turn: Int?
    /// Moment that was shown when the replay was closed, so that map and charts can stand at the same place.
    var onTime: (Double) -> Void = { _ in }
    @State private var replay: MotionReplay?
    @State private var player = MotionPlayer()
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Caps("Motion in 3D", size: 12, color: MosColor.text)
            if let reason = replay?.reason {
                Text(reason.title).font(MosFont.of(15, .medium))
                Text(reason.text).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            } else {
                Button { open = true } label: {
                    ZStack {
                        Color(hex: 0x04071C)
                        if let replay { MotionStage(replay: replay, player: player).allowsHitTesting(false) }
                        Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(MosColor.text)
                            .frame(width: 56, height: 56).floatingGlass(Circle())
                    }
                    .frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .buttonStyle(.plain).disabled(replay == nil)
                .accessibilityLabel("Open the 3D replay")
                Text("Edge angles come from the boot sensors. Direction and track are estimated, the grey body is not measured.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
        .task(id: Still(run: run.persistentModelID, turn: turn)) {
            let r = MotionReplay(run)
            replay = r
            let best = turn ?? r.turns.indices.filter { r.turns[$0].reliable == true }.max { r.turns[$0].maxEdge < r.turns[$1].maxEdge }
            if let range = r.range { player.select(range, at: best.flatMap { r.apex($0) }) }
        }
        .fullScreenCover(isPresented: $open) { NavigationStack { MotionView(run: run, turn: turn, onTime: onTime) } }
    }

    private struct Still: Hashable { let run: PersistentIdentifier; let turn: Int? }
}

/// 3D replay of a run: play, scrub, turn, zoom, choose run and turn.
struct MotionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Run.start, order: .reverse) private var runs: [Run]
    @State var run: Run
    /// Turn to start with.
    @State var turn: Int?
    /// Gets the last moment when the view closes, unless another run was chosen meanwhile.
    var onTime: (Double) -> Void = { _ in }

    @State private var replay: MotionReplay?
    @State private var player = MotionPlayer()
    @State private var mode = MotionMode.skier
    @State private var angle = MotionAngle.front
    @State private var resets = 0
    @State private var sources = false
    /// Turn whose statistics are open. Fixed at the tap, so that it cannot change behind the sheet.
    @State private var details: Detail?
    @State private var opened: PersistentIdentifier?
    private struct Detail: Identifiable {
        let id: Int
        let turn: TurnMetrics
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("View", selection: $mode) { ForEach(MotionMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                if let replay {
                    if let reason = replay.reason { empty(reason) } else { content(replay) }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 340)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .background(MosColor.tile).foregroundStyle(MosColor.text)
        .navigationTitle("Motion in 3D").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { runMenu }
        }
        .task(id: run.persistentModelID) {
            if opened == nil { opened = run.persistentModelID }
            let r = MotionReplay(run)
            replay = r
            if let turn, r.turns.indices.contains(turn) { choose(turn, r) } else { choose(nil, r) }
        }
        .onDisappear {
            player.pause()
            if replay?.state == .ready, opened == run.persistentModelID { onTime(player.time) }
        }
        .sheet(isPresented: $sources) { MotionSources().presentationDetents([.large]).presentationCornerRadius(30) }
        .sheet(item: $details) { IQDetail(title: "Turn \($0.id + 1)", quality: $0.turn.quality, rows: [$0.turn], single: true, run: run, turn: $0.id) }
    }

    // MARK: Selection

    private func choose(_ i: Int?, _ r: MotionReplay) {
        turn = i
        if let i, let range = r.range(ofTurn: i) {
            // a still picture of the start of a turn shows flat skis
            player.select(range, at: reduceMotion ? r.apex(i) : nil)
        } else if let range = r.range {
            player.select(range, at: r.turns.first?.start)
        }
    }

    private func step(_ forward: Bool, _ r: MotionReplay) {
        guard let i = r.turn(from: player.time, forward: forward) else { return }
        if turn != nil { choose(i, r) } else { player.pause(); player.seek(reduceMotion ? r.apex(i) ?? r.turns[i].start : r.turns[i].start) }
    }

    private var runMenu: some View {
        let near = Array(runs.filter { Calendar.current.isDate($0.shownStart, inSameDayAs: run.shownStart) }.reversed())
        return Menu {
            Picker("Run", selection: Binding(get: { run.persistentModelID }, set: { id in
                guard let next = runs.first(where: { $0.persistentModelID == id }), next.persistentModelID != run.persistentModelID else { return }
                turn = nil
                replay = nil
                run = next
            })) {
                ForEach(near, id: \.persistentModelID) { Text("Run \($0.number), \(Show.clock($0.shownStart))").tag($0.persistentModelID) }
            }
        } label: { Label("Run \(run.number)", systemImage: "chevron.up.chevron.down").labelStyle(.titleAndIcon).font(MosFont.of(14, .medium)) }
    }

    // MARK: Content

    private func empty(_ reason: (title: String, text: String)) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "sensor.tag.radiowaves.forward").font(.system(size: 34)).foregroundStyle(MosColor.grey)
            Text(reason.title).font(MosFont.of(18, .medium))
            Text(reason.text).font(MosFont.of(14)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 340).padding(24).instrumentCard()
    }

    @ViewBuilder private func content(_ r: MotionReplay) -> some View {
        let now = r.reading(at: player.time)
        stage(r, now)
        values(r, now)
        VStack(alignment: .leading, spacing: 14) {
            Button {
                player.pause()
                details = now.turn.map { Detail(id: $0, turn: r.turns[$0]) }
            } label: {
                HStack {
                    Text(title(r, now)).font(MosFont.of(16, .medium))
                    Spacer()
                    if now.turn != nil { Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)) }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.disabled(now.turn == nil).accessibilityHint(now.turn == nil ? "" : "Opens the statistics of this turn")
            MotionScrubber(replay: r, range: player.range, time: player.time) { player.pause(); player.seek($0) }
            transport(r)
            chips(r, now)
        }.padding(20).instrumentCard()
        legend
    }

    private func title(_ r: MotionReplay, _ now: MotionPose) -> String {
        guard let i = now.turn else { return "Between turns" }
        return "Turn \(i + 1) of \(r.turns.count), \(r.turns[i].isRight ? "right" : "left")"
    }

    private func stage(_ r: MotionReplay, _ now: MotionPose) -> some View {
        MotionStage(replay: r, player: player, mode: mode, angle: angle, resets: resets, turning: turn) { t in
            if let i = r.turn(at: t) { choose(i, r); player.seek(t) }
        }
        .frame(height: 340)
        .overlay(alignment: .topLeading) {
            if let note = note(now) {
                Label(note, systemImage: "exclamationmark.circle").font(MosFont.of(12, .medium)).foregroundStyle(MosColor.text)
                    .padding(.horizontal, 12).frame(minHeight: 32).background(MosColor.card, in: Capsule()).padding(12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 6) {
                ForEach(MotionAngle.allCases, id: \.self) { a in
                    Button(a.rawValue) { angle = a; resets += 1 }
                        .font(MosFont.of(13, .medium)).foregroundStyle(MosColor.text)
                        .frame(minWidth: 64, minHeight: 44).contentShape(Capsule())
                        .accessibilityHint("Resets rotation and zoom")
                }
            }.padding(.horizontal, 8).floatingGlass(Capsule()).padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("3D view. \(title(r, now)). Left edge \(Show.degrees(now.left.angle)), right edge \(Show.degrees(now.right.angle)). The body is not measured.")
    }

    /// What is uncertain at this moment, in the picture and not only in the help.
    private func note(_ p: MotionPose) -> String? {
        if p.left.angle == nil && p.right.angle == nil { return "No sensor data here" }
        if p.doubtful { return "Turn not reliable" }
        if p.left.angle == nil || p.right.angle == nil { return "One boot without data" }
        if p.left.tilt == nil || p.right.tilt == nil { return "Side of the edge unknown" }
        if p.filled { return "Short gap filled in" }
        return nil
    }

    private func values(_ r: MotionReplay, _ now: MotionPose) -> some View {
        let lean = now.turn.flatMap { i -> Double? in
            let m = r.turns[i]
            return m.reliable == true && m.lean.isFinite ? m.lean : nil
        }
        // mean of both boots, never their difference: that would look like the angle between the skis
        let turned = now.turn.flatMap { i -> Double? in
            guard r.turns[i].reliable == true, let a = r.rotation(ofTurn: i, .left), let b = r.rotation(ofTurn: i, .right) else { return nil }
            return (a + b) / 2
        }
        return Button { sources = true } label: {
            VStack(spacing: 14) {
                HStack {
                    Stat(title: "Left edge", value: Show.degrees(now.left.angle))
                    Stat(title: "Right edge", value: Show.degrees(now.right.angle))
                    Stat(title: "G-force", value: now.g.map { Show.decimal($0) + " g" } ?? "--")
                }
                HStack {
                    Stat(title: "Speed", value: now.speed.map { Show.speed($0) } ?? "--")
                    Stat(title: "Fore/aft, turn", value: lean.map { "\(Show.int(abs($0)))° \($0 >= 0 ? "fwd" : "back")" } ?? "--")
                    Stat(title: "Rotation, turn", value: turned.map { Show.int(abs($0)) + "°" } ?? "--")
                }
            }.padding(20).instrumentCard()
        }.buttonStyle(.plain).accessibilityHint("Shows where each value comes from")
    }

    private func transport(_ r: MotionReplay) -> some View {
        HStack(spacing: 10) {
            round("backward.end.fill", "Previous turn") { step(false, r) }
            if !reduceMotion {
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 20)).foregroundStyle(.white)
                        .frame(width: 60, height: 60).background(MosColor.iceBlue, in: Circle())
                }.accessibilityLabel(player.playing ? "Pause" : "Play")
            }
            round("forward.end.fill", "Next turn") { step(true, r) }
            Spacer(minLength: 0)
            if reduceMotion {
                Text("Still pictures, Reduce Motion is on").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else {
                Picker("Speed of the replay", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                    Text("¼×").tag(0.25); Text("½×").tag(0.5); Text("1×").tag(1.0)
                }.pickerStyle(.segmented).frame(maxWidth: 140)
            }
        }
    }

    private func round(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15)).frame(width: 48, height: 48).background(MosColor.tile, in: Circle())
        }.accessibilityLabel(label)
    }

    private func chips(_ r: MotionReplay, _ now: MotionPose) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    chip("All turns", nil, on: turn == nil) { choose(nil, r) }
                    ForEach(r.turns.indices, id: \.self) { i in
                        let m = r.turns[i]
                        chip("\(i + 1)", m.isRight ? "arrow.turn.up.right" : "arrow.turn.up.left", on: turn == i, now: now.turn == i, sure: m.reliable == true) { choose(i, r) }
                            .id(i)
                            .accessibilityLabel("Turn \(i + 1), \(m.isRight ? "right" : "left")\(m.reliable == true ? "" : ", not reliable")")
                    }
                }
            }
            .frame(height: 46)
            .onChange(of: now.turn) { _, i in if let i { proxy.scrollTo(i, anchor: .center) } }
        }
    }

    private func chip(_ text: String, _ symbol: String?, on: Bool, now: Bool = false, sure: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11)) }
                Text(text).font(MosFont.of(13, .medium)).monospacedDigit()
            }
            .foregroundStyle(on ? Color.white : MosColor.text).opacity(sure ? 1 : 0.5)
            .padding(.horizontal, 14).frame(height: 44)
            .background(on ? MosColor.iceBlue : MosColor.tile, in: Capsule())
            .overlay(Capsule().strokeBorder(MosColor.teal, lineWidth: now && !on ? 2 : 0))
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 12) {
            if mode == .skier {
                HStack(spacing: 8) {
                    Text("0°")
                    LinearGradient(stops: TrackScale.night.map { .init(color: Color(hex: $0.rgb), location: $0.value / 70) }, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6).clipShape(Capsule())
                    Text("70°")
                }
                Text("Colour of the track: edge angle. Grey: not measured. The dashed shape is estimated and not to scale.")
            } else {
                Text("The arc shows how far each boot is on edge. A pale boot has no reliable angle. Choose a turn to see the boots rotate, if the run stored it.")
            }
            Button("Where the values come from") { sources = true }.font(MosFont.of(14, .medium)).foregroundStyle(MosColor.iceBlue).frame(minHeight: 44)
        }
        .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        .frame(maxWidth: .infinity, alignment: .leading).padding(20).instrumentCard()
    }
}

/// Both edge angles over time. Tap or drag to move the replay. Gaps in the data are gaps in the lines.
private struct MotionScrubber: View {
    let replay: MotionReplay
    let range: ClosedRange<Double>
    let time: Double
    let seek: (Double) -> Void
    @State private var left: [[AnglePlot.Sample]] = []
    @State private var right: [[AnglePlot.Sample]] = []
    private let limit = 70.0

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1), length = max(range.upperBound - range.lowerBound, 0.001)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    func x(_ t: Double) -> CGFloat { CGFloat((t - range.lowerBound) / length) * size.width }
                    for turn in replay.turns where turn.end > range.lowerBound && turn.start < range.upperBound && turn.isRight {
                        context.fill(Path(CGRect(x: x(turn.start), y: 0, width: x(turn.end) - x(turn.start), height: size.height)), with: .color(MosColor.line.opacity(0.7)))
                    }
                    let curves: [([[AnglePlot.Sample]], Color, [CGFloat])] = [(left, MosColor.deepTeal, []), (right, MosColor.navy, [5, 4])]
                    for (parts, colour, dash) in curves {
                        for line in parts {
                            var path = Path()
                            for (i, s) in line.enumerated() {
                                let p = CGPoint(x: x(s.t), y: size.height - 4 - CGFloat(min(s.degrees, limit) / limit) * (size.height - 8))
                                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                            }
                            context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: dash))
                        }
                    }
                    // curves of turns that are not reliable turn pale
                    for turn in replay.turns where turn.reliable != true && turn.end > range.lowerBound && turn.start < range.upperBound {
                        context.fill(Path(CGRect(x: x(turn.start), y: 0, width: x(turn.end) - x(turn.start), height: size.height)), with: .color(MosColor.tile.opacity(0.65)))
                    }
                }
                Capsule().fill(MosColor.text).frame(width: 3, height: geo.size.height)
                    .offset(x: CGFloat((time - range.lowerBound) / length) * width - 1.5)
            }
            .contentShape(Rectangle())
            .onTapGesture { seek(range.lowerBound + Double($0.x / width) * length) }
            .gesture(DragGesture(minimumDistance: 8).onChanged { seek(range.lowerBound + Double($0.location.x / width) * length) })
        }
        .frame(height: 92).background(MosColor.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 12) {
                Label("Left", systemImage: "line.diagonal").foregroundStyle(MosColor.deepTeal)
                Label("Right", systemImage: "ellipsis").foregroundStyle(MosColor.navy)
            }.font(MosFont.of(11)).padding(8).allowsHitTesting(false)
        }
        .task(id: range) {
            left = lines { $0.left }
            right = lines { $0.right }
        }
        .accessibilityElement().accessibilityLabel("Replay position, edge angles over time")
        .accessibilityValue(Show.time(time - range.lowerBound))
        .accessibilityAdjustableAction { seek(time + ($0 == .increment ? 0.2 : -0.2)) }
    }

    private func lines(_ side: ((left: Double?, right: Double?)) -> Double?) -> [[AnglePlot.Sample]] {
        let samples = replay.points.map { AnglePlot.Sample(t: $0.t, degrees: side($0.edges()) ?? .nan) }
        return AnglePlot.make(samples, from: range.lowerBound, through: range.upperBound, widthPoints: 340, maxGap: 0.35).paths
    }
}

/// Every part of the picture with the source of its movement.
private struct MotionSources: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Where the values come from").font(MosFont.of(20, .semibold))
                    Spacer()
                    Button("Done") { dismiss() }.font(MosFont.of(15, .medium)).frame(minHeight: 44)
                }
                ForEach(MotionSource.allCases, id: \.self) { source in
                    VStack(alignment: .leading, spacing: 12) {
                        Caps(source.title, size: 12, color: source == .notMeasured ? MosColor.secondary : MosColor.deepTeal)
                        ForEach(MotionPart.allCases.filter { $0.source == source }, id: \.self) { part in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(part.title).font(MosFont.of(15, .medium))
                                Text(part.detail).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                            }.accessibilityElement(children: .combine)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(20).instrumentCard()
                }
            }.padding(16)
        }.background(MosColor.tile).foregroundStyle(MosColor.text)
    }
}
