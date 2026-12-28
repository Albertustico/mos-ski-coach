import MosCoachCore
import MosFusion
import MosMap
import MosMapCore
import SwiftUI

/// Replay of a finished run with the place, its uncertainty and a section that can be selected on the track.
struct TrackReplayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @AppStorage("lightMap") private var light = true
    let replay: TrackReplay
    /// Recorded with the phone only: the track is coloured by speed.
    let phone: Bool
    @Binding var cursor: Double
    @Binding var section: ClosedRange<Double>
    @State private var playing = false
    @State private var rate = 1.0
    @State private var relief = false
    @State private var bySpeed = false

    private var bounds: ClosedRange<Double> { replay.range ?? 0...1 }
    private var showsSpeed: Bool { phone || !replay.rated || bySpeed }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Map") { relief = false }.buttonStyle(BigButtonStyle(filled: !relief))
                Button("3D track") { relief = true }.buttonStyle(BigButtonStyle(filled: relief))
            }
            track.frame(height: 340).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            if !phone, replay.rated {
                Picker("Colour of the track", selection: $bySpeed) {
                    Text("Edge angle").tag(false)
                    Text("Speed").tag(true)
                }.pickerStyle(.segmented)
            }
            Text((showsSpeed ? "Light to dark blue: 0 to 70 km/h." : "Light to dark blue: estimated edge angle 0 to 70°.") + " Grey: not measured.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            values
            Text(place).font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            if !replay.gaps.isEmpty {
                Text("Grey breaks on the timeline show missing GPS paths.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                if replay.position(at: cursor) == nil, let next = replay.nextFix(after: cursor, in: section) {
                    Button("Next GPS fix at \(Show.time(next - bounds.lowerBound))") {
                        playing = false
                        cursor = next
                    }.buttonStyle(BigButtonStyle())
                }
            }
            SectionBar(bounds: bounds, gaps: replay.gaps, section: $section, cursor: $cursor)
            HStack {
                Button { toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                    .buttonStyle(BigButtonStyle(filled: true)).accessibilityLabel(playing ? "Pause" : "Play section")
                ForEach([1.0, 3.0, 10.0], id: \.self) { r in
                    Button("\(Int(r))×") { rate = r }.buttonStyle(BigButtonStyle(filled: rate == r))
                }
            }
            HStack {
                Button("Section starts here") { section = min(cursor, section.upperBound - 1)...section.upperBound }
                    .disabled(cursor < bounds.lowerBound || bounds.upperBound - bounds.lowerBound < 2)
                Button("Section ends here") { section = section.lowerBound...max(cursor, section.lowerBound + 1) }
                    .disabled(bounds.upperBound - bounds.lowerBound < 2)
            }.buttonStyle(BigButtonStyle())
        }
        .task(id: playing) {
            var last = ContinuousClock.now
            while playing, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard playing, !Task.isCancelled, phase == .active else { return }
                let now = ContinuousClock.now, d = last.duration(to: now).components
                last = now
                cursor = min(max(cursor, section.lowerBound) + (Double(d.seconds) + Double(d.attoseconds) * 1e-18) * rate, section.upperBound)
                if cursor >= section.upperBound { playing = false }
            }
        }
        .onChange(of: phase) { _, value in if value != .active { playing = false } }
        .onDisappear { playing = false }
    }

    @ViewBuilder private var track: some View {
        if relief {
            TrackRelief(points: replay.points, shown: ReplayCursor.count(replay.points, through: cursor),
                        showCursor: replay.position(at: cursor) != nil,
                        speed: showsSpeed, section: section, onPick: { playing = false; cursor = $0 })
        } else {
            MosMapView(track: replay.points, fitTrack: true, styleVersion: model.maps.version)
                .dayStyle(light).colour(showsSpeed ? .speed : .edge)
                .cursor(replay.position(at: cursor)).section(section)
                .onTap { lat, lon, reach in
                    guard let t = replay.time(nearLat: lat, lon: lon, within: max(reach, 15), current: cursor) else { return }
                    playing = false
                    cursor = t
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(MosMapView.attribution).font(.system(size: 8)).multilineTextAlignment(.trailing)
                        .foregroundStyle(MosColor.text).padding(4).background(MosColor.background.opacity(0.75))
                        .frame(maxWidth: 260, alignment: .trailing).allowsHitTesting(false)
                }
                .accessibilityLabel("Map of the run. Tap the track to move the replay there.")
        }
    }

    private var values: some View {
        let row = replay.row(at: cursor), edges = row?.edges()
        return Card {
            HStack {
                Value(title: "Time", value: Show.time(cursor - bounds.lowerBound), size: 22)
                Value(title: "km/h", value: row?.knownSpeed.map { Show.int($0 * 3.6) } ?? "--", size: 22)
                if !phone {
                    Value(title: "Left", value: edges?.left.map { Show.int($0) + "°" } ?? "--", size: 22)
                    Value(title: "Right", value: edges?.right.map { Show.int($0) + "°" } ?? "--", size: 22)
                }
                if phone {
                    Value(title: "Altitude", value: row?.height.map { Show.grouped($0) + " m" } ?? "--", size: 22)
                } else {
                    Value(title: "G", value: row?.knownG.map { Show.decimal($0) } ?? "--", size: 22)
                }
            }
        }
    }

    private var place: String {
        guard let p = replay.position(at: cursor) else { return "No GPS position at this moment." }
        // worked out from the speeds at a few moments, so it is no limit
        let source = cursor > (replay.fixes.last?.t ?? cursor) ? "Last GPS fix" : "Estimated between GPS positions"
        let between = source + ", about \(Show.int(max(p.spread, 1))) m of doubt"
        guard let accuracy = p.accuracy else {
            return (p.isFix ? "Measured GPS position." : between + ".") + " The error of the GPS itself was not recorded."
        }
        let gps = "\(Show.int(max(accuracy, 1))) m"
        return p.isFix ? "Measured GPS position, accurate to about \(gps)." : between + ", plus a GPS error of about \(gps)."
    }

    private func toggle() {
        if !playing, cursor < section.lowerBound || cursor >= section.upperBound - 0.05 { cursor = section.lowerBound }
        playing.toggle()
    }
}

/// Time line with two handles for the section and a line for the replay.
private struct SectionBar: View {
    let bounds: ClosedRange<Double>
    let gaps: [ClosedRange<Double>]
    @Binding var section: ClosedRange<Double>
    @Binding var cursor: Double

    private var length: Double { max(bounds.upperBound - bounds.lowerBound, 0.001) }

    var body: some View {
        GeometryReader { geo in
            let width: CGFloat = max(geo.size.width - 44, 1)
            let x: (Double) -> CGFloat = { t in 22 + width * CGFloat((t - bounds.lowerBound) / length) }
            let time: (CGFloat) -> Double = { x in
                let share = min(max(Double((x - 22) / width), 0), 1)
                return bounds.lowerBound + share * length
            }
            ZStack(alignment: .topLeading) {
                Capsule().fill(MosColor.text.opacity(0.15)).frame(width: width, height: 8).position(x: geo.size.width / 2, y: 28)
                Capsule().fill(Color(hex: 0x3BE6CD)).frame(width: max(x(section.upperBound) - x(section.lowerBound), 2), height: 8)
                    .position(x: (x(section.lowerBound) + x(section.upperBound)) / 2, y: 28)
                Canvas { context, _ in
                    for gap in gaps {
                        let left = x(gap.lowerBound), right = x(gap.upperBound)
                        let bar = CGRect(x: left, y: 24, width: max(right - left, 1), height: 8)
                        context.fill(Path(bar), with: .color(MosColor.secondary))
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                Rectangle().fill(MosColor.text).frame(width: 3, height: 34).position(x: x(cursor), y: 28)
                    .accessibilityHidden(true)
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { cursor = time($0.location.x) })
                    .accessibilityElement().accessibilityLabel("Replay position").accessibilityValue(label(cursor))
                    .accessibilityAdjustableAction { cursor = min(max(cursor + ($0 == .increment ? 1 : -1), bounds.lowerBound), bounds.upperBound) }
                handle("Start of the section", section.lowerBound, x(section.lowerBound), time) { move(start: $0) }
                handle("End of the section", section.upperBound, x(section.upperBound), time) { move(end: $0) }
            }
            .coordinateSpace(name: "bar")
        }
        .frame(height: 56)
        HStack {
            Text("Section \(label(section.lowerBound)) to \(label(section.upperBound))")
            Spacer()
            Button("Whole run") { section = bounds }.frame(minHeight: 44)
        }.font(MosFont.of(14, .medium))
    }

    private func label(_ t: Double) -> String { Show.time(t - bounds.lowerBound) }
    private func move(start t: Double) { section = max(min(t, section.upperBound - 1), bounds.lowerBound)...section.upperBound }
    private func move(end t: Double) { section = section.lowerBound...min(max(t, section.lowerBound + 1), bounds.upperBound) }

    private func handle(_ name: String, _ value: Double, _ x: CGFloat, _ time: @escaping (CGFloat) -> Double,
                        move: @escaping (Double) -> Void) -> some View {
        Circle().fill(MosColor.card).overlay(Circle().strokeBorder(MosColor.text, lineWidth: 3))
            .frame(width: 26, height: 26).frame(width: 44, height: 56).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bar")).onChanged { move(time($0.location.x)) })
            .accessibilityElement().accessibilityLabel(name).accessibilityValue(label(value))
            .accessibilityAdjustableAction { move(value + ($0 == .increment ? 1 : -1)) }
            .position(x: x, y: 28)
    }
}
