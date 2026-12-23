import AVFoundation
import MosFusion
import MosMapCore
import MosStore
import SwiftUI

/// Scores along the video. Turns without a reliable score leave a gap, nothing is drawn across it.
struct ScoreLine {
    struct Point: Identifiable, Equatable {
        let id: Int             // turn in the run
        let time: Double        // seconds in the video, middle of the turn
        let score: Int
    }
    struct Mark: Identifiable, Equatable {
        let id: Int
        let time: Double
    }
    /// Lines without a gap inside.
    private(set) var parts: [[Point]] = []
    private(set) var marks: [Mark] = []
    let low: Int
    let high: Int
    /// Usual length of a turn, s. It sets the scale of the drawing.
    let step: Double

    /// Longest time between two turns that still counts as one line, s.
    private static let pause = 2.0

    init(turns: [TurnMetrics], rated: Bool, sync: VideoSync) {
        var last: TurnMetrics?
        for (i, turn) in turns.enumerated() {
            let middle = sync.videoTime((turn.start + turn.end) / 2)
            marks.append(Mark(id: i, time: middle))
            guard rated, turn.reliable == true, let score = turn.quality?.iq else { last = nil; continue }
            let point = Point(id: i, time: middle, score: score)
            if let last, turn.start - last.end <= Self.pause { parts[parts.count - 1].append(point) } else { parts.append([point]) }
            last = turn
        }
        let scores = parts.joined().map(\.score)
        low = min(80, (scores.min() ?? 80) / 20 * 20)
        high = max(160, ((scores.max() ?? 160) + 19) / 20 * 20)
        let lengths = turns.map { $0.end - $0.start }.filter { $0 > 0 }.sorted()
        step = lengths.isEmpty ? 1.5 : lengths[lengths.count / 2]
    }

    var isEmpty: Bool { parts.isEmpty }

    /// Height of the line at this moment, nil inside a gap.
    func value(at t: Double) -> Double? {
        for part in parts {
            guard let first = part.first, let end = part.last, t >= first.time, t <= end.time else { continue }
            guard let next = part.firstIndex(where: { $0.time >= t }), next > 0 else { return Double(first.score) }
            let a = part[next - 1], b = part[next]
            guard b.time > a.time else { return Double(b.score) }
            return Double(a.score) + Double(b.score - a.score) * (t - a.time) / (b.time - a.time)
        }
        return nil
    }

    /// The scored turn closest to a moment, at most one turn away.
    func point(near t: Double) -> Point? {
        guard let best = parts.joined().min(by: { abs($0.time - t) < abs($1.time - t) }), abs(best.time - t) <= step else { return nil }
        return best
    }
}

/// The matched video on the full screen. The line runs under a fixed dot, so the dot is always the picture on screen.
struct VideoCoach: View {
    @Environment(\.dismiss) private var dismiss
    let run: Run
    let turns: [TurnMetrics]
    let clock: FrameClock
    let player: AVPlayer
    let line: ScoreLine
    /// Share of the finished pictures while the video is rendered.
    let progress: Double?
    let message: String?
    let share: () -> Void

    @State private var playing = false
    @State private var tempo = 1.0
    @State private var time = 0.0
    @State private var dragStart: Double?
    @State private var resume = false
    @State private var detail: Detail?

    private struct Detail: Identifiable { let id: Int }
    private static let turnWidth: CGFloat = 26
    private static let tempos = [1.0, 0.5, 0.25]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { _ in
            let now = playing ? min(max(player.currentTime().seconds, 0), clock.duration) : time
            VStack(spacing: 0) {
                bar
                Spacer(minLength: 0)
                if let progress { note("Rendering: \(Show.int(progress * 100)) %") } else if let message { note(message) }
                if line.isEmpty {
                    note(run.summary.unratedReason ?? "No turn in this video has a reliable score.")
                } else {
                    chart(now).frame(height: 148).padding(.bottom, 12)
                }
                info
                controls(now).padding(.top, 20).padding(.bottom, 24)
            }
            .foregroundStyle(.white)
        }
        .background {
            ZStack(alignment: .bottom) {
                Color.black
                FilmPicture(player: player, fills: portrait)
                LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170).frame(maxHeight: .infinity, alignment: .top)
                LinearGradient(colors: [.clear, MosColor.navy.opacity(0.85)], startPoint: .top, endPoint: .bottom).frame(height: 420)
            }.ignoresSafeArea()
        }
        .onAppear {
            time = player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0
            play()
        }
        .preferredColorScheme(.dark)
        .onDisappear { player.pause() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard (note.object as? AVPlayerItem) === player.currentItem else { return }
            playing = false
            time = clock.duration
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in pause() }
        .sheet(item: $detail) { pick in
            Group { if turns.indices.contains(pick.id) {
                let turn = turns[pick.id]
                IQDetail(title: "Turn \(pick.id + 1)", quality: turn.reliable == true ? turn.quality : nil, rows: [turn], single: true,
                         run: run, turn: pick.id, reason: run.summary.unratedReason)
            } else {
                IQDetail(title: "\(ScoreName.title), run \(run.number)", quality: run.summary.rated ? run.summary.quality : nil,
                         rows: run.summary.rated ? turns : [], run: run, reason: run.summary.unratedReason)
            } }.preferredColorScheme(.light)
        }
    }

    /// A landscape film would lose most of its picture if it had to fill the phone.
    private var portrait: Bool {
        let size = player.currentItem?.presentationSize ?? .zero
        return size.height >= size.width
    }

    private var bar: some View {
        ZStack {
            Text("VIDEO COACH").font(MosFont.of(14, .semibold)).kerning(1.4).accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .medium)).frame(width: 48, height: 48) }
                    .accessibilityLabel("Close")
                Spacer()
                Button {
                    pause()
                    share()
                } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .medium)).frame(width: 48, height: 48) }
                    .disabled(progress != nil).opacity(progress == nil ? 1 : 0.4)
                    .accessibilityLabel("Share the video with its values")
            }.padding(.horizontal, 7)
        }.frame(height: 48).buttonStyle(.plain)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(MosFont.of(14, .medium)).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16).padding(.bottom, 14)
    }

    // MARK: line

    private func chart(_ now: Double) -> some View {
        GeometryReader { space in
            let size = space.size, scale = Self.turnWidth / CGFloat(line.step), middle = size.width / 2
            let x = { (t: Double) -> CGFloat in middle + CGFloat(t - now) * scale }
            let y = { (v: Double) -> CGFloat in
                8 + (size.height - 24) * CGFloat(Double(line.high) - v) / CGFloat(line.high - line.low)
            }
            Canvas { context, _ in
                for v in stride(from: line.low, through: line.high, by: 10) {
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y(Double(v))))
                    grid.addLine(to: CGPoint(x: size.width, y: y(Double(v))))
                    context.stroke(grid, with: .color(.white.opacity(0.18)), lineWidth: 1)
                }
                let fill = GraphicsContext.Shading.linearGradient(Gradient(colors: [.white.opacity(0.5), .white.opacity(0.05)]),
                                                                  startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
                for part in line.parts {
                    guard let first = part.first, let last = part.last, x(last.time) > -40, x(first.time) < size.width + 40 else { continue }
                    let points = part.map { CGPoint(x: x($0.time), y: y(Double($0.score))) }
                    // only what the video has already shown is filled
                    var done = points.filter { $0.x <= middle }
                    if let v = line.value(at: now) { done.append(CGPoint(x: middle, y: y(v))) }
                    if let a = done.first, let b = done.last, b.x > a.x {
                        var area = Path()
                        area.addLines(done)
                        area.addLine(to: CGPoint(x: b.x, y: size.height))
                        area.addLine(to: CGPoint(x: a.x, y: size.height))
                        area.closeSubpath()
                        context.fill(area, with: fill)
                    }
                    if points.count == 1 {
                        context.fill(Path(ellipseIn: CGRect(x: points[0].x - 3, y: points[0].y - 3, width: 6, height: 6)), with: .color(.white))
                    } else {
                        var path = Path()
                        path.addLines(points)
                        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
                if let v = line.value(at: now) {
                    context.fill(Path(ellipseIn: CGRect(x: middle - 8, y: y(v) - 8, width: 16, height: 16)), with: .color(.white))
                }
                for v in stride(from: line.low, through: line.high, by: 20) {
                    context.draw(Text(String(v)).font(MosFont.of(11, .semibold)).foregroundStyle(.white), at: CGPoint(x: 8, y: y(Double(v))), anchor: .leading)
                }
            }
            .contentShape(Rectangle())
            .gesture(scrub(now, scale: scale))
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard let point = line.point(near: now + Double((tap.location.x - middle) / scale)) else { return }
                pause()
                detail = Detail(id: point.id)
            })
        }
        .accessibilityElement()
        .accessibilityLabel("\(ScoreName.title) along the video")
        .accessibilityValue(line.value(at: now).map { Show.int($0) } ?? "no score at this moment")
        .accessibilityAdjustableAction { step($0, from: now) }
    }

    private func scrub(_ now: Double, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { drag in
                if dragStart == nil {
                    dragStart = now
                    resume = playing
                    pause()
                }
                seek((dragStart ?? now) - Double(drag.translation.width / scale))
            }
            .onEnded { _ in
                dragStart = nil
                if resume { play() }
            }
    }

    // MARK: name, score and controls

    private var info: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Run \(run.number)").font(MosFont.of(18, .semibold))
                Text(run.start.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))).font(MosFont.of(12, .medium))
            }
            Spacer()
            Button {
                pause()
                detail = Detail(id: -1)
            } label: {
                HStack(spacing: 5) {
                    Text(ScoreName.title)
                    Text((run.summary.rated ? run.summary.quality?.iq : nil).map { String($0) } ?? "--").fontWeight(.semibold).monospacedDigit()
                }
                .font(MosFont.of(15)).foregroundStyle(MosColor.navy).padding(.horizontal, 14).frame(height: 42)
                .background(.white.opacity(0.92), in: Capsule())
            }.buttonStyle(.plain).accessibilityHint("Opens the parts of the score")
        }.padding(.horizontal, 15)
    }

    private func controls(_ now: Double) -> some View {
        HStack(spacing: 30) {
            HStack(spacing: 1) {
                Button { playing ? pause() : play() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 18)).frame(width: 51, height: 47).background(.white.opacity(0.25))
                }.accessibilityLabel(playing ? "Pause" : "Play")
                Button {
                    let i = Self.tempos.firstIndex(of: tempo) ?? 0
                    tempo = Self.tempos[(i + 1) % Self.tempos.count]
                    if playing { player.rate = Float(tempo) }
                } label: {
                    Text(tempo == 0.25 ? "0.25X" : Show.decimal(tempo) + "X").font(MosFont.of(14, .semibold)).monospacedDigit()
                        .frame(width: 55, height: 47).background(.white.opacity(0.25))
                }.accessibilityLabel("Tempo").accessibilityValue("\(tempo.formatted()) times")
            }
            .buttonStyle(.plain).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            scale(now)
        }.padding(.leading, 15)
    }

    /// One stroke per detected turn. The middle is the picture on screen.
    private func scale(_ now: Double) -> some View {
        GeometryReader { space in
            let size = space.size, scale = 20 / CGFloat(line.step)
            Canvas { context, _ in
                for mark in line.marks {
                    let x = size.width / 2 + CGFloat(mark.time - now) * scale
                    guard x > 0, x < size.width else { continue }
                    let near = 1 - abs(x - size.width / 2) / (size.width / 2)
                    let height = 34 + 11 * near
                    context.fill(Path(CGRect(x: x - 0.75, y: (size.height - height) / 2, width: 1.5, height: height)), with: .color(.white.opacity(0.1 + 0.85 * near)))
                }
            }
            .contentShape(Rectangle())
            .gesture(scrub(now, scale: scale))
        }
        .frame(height: 47)
        .accessibilityElement()
        .accessibilityLabel("Turns in the video")
        .accessibilityValue(line.marks.last { $0.time <= now }.map { "Turn \($0.id + 1)" } ?? "Before the first turn")
        .accessibilityAdjustableAction { step($0, from: now) }
    }

    // MARK: playing

    private func play() {
        if time >= clock.duration - 0.1 { seek(0) }
        playing = true
        player.playImmediately(atRate: Float(tempo))
    }

    private func pause() {
        guard playing else { return }
        player.pause()
        let t = player.currentTime().seconds
        time = t.isFinite ? min(max(t, 0), clock.duration) : time
        playing = false
    }

    private func seek(_ t: Double) {
        let i = clock.index(at: min(max(t, 0), clock.duration))
        time = clock.middle(of: i)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// VoiceOver moves from turn to turn.
    private func step(_ direction: AccessibilityAdjustmentDirection, from now: Double) {
        let target = direction == .increment ? line.marks.first { $0.time > now + 0.1 } : line.marks.last { $0.time < now - 0.1 }
        guard let target, (0...clock.duration).contains(target.time) else { return }
        pause()
        seek(target.time)
    }
}

/// The system sheet for a finished file.
struct ShareFile: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
