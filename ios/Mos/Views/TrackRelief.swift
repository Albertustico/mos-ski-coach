import MosFusion
import MosMapCore
import SwiftUI

/// Orthographic 3-D projection of the recorded path, independent of terrain tiles. The scale stays the same while turning.
struct TrackRelief: View {
    let points: [TrackPoint]
    let shown: Int
    var showCursor = true
    let speed: Bool
    /// Highlighted part of the track, in track time.
    var section: ClosedRange<Double>?
    /// Marked with a number at their middle.
    var turns: [TurnMetrics] = []
    /// Moves the replay to a time of the track. Without it a tap only shows the values of the point.
    var onPick: ((Double) -> Void)?
    /// Tap on the number of a turn, with its position in `turns`.
    var onTurn: ((Int) -> Void)?

    private static let start = (azimuth: 0.55, elevation: 0.55)
    @State private var azimuth = TrackRelief.start.azimuth
    @State private var elevation = TrackRelief.start.elevation
    @State private var zoom = 1.0
    @State private var tapped: Int?

    var body: some View {
        let shape = TrackProjection(points), marks = numbered(shape)
        GeometryReader { geo in
            let scale = max((min(geo.size.width, geo.size.height) - 44) / 2, 1) / shape.radius * zoom
            let middle = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            Canvas { context, _ in draw(context, shape, marks, scale, middle) }
                .overlay {
                    OrbitPad(onTurn: { dx, dy in
                        azimuth += dx / 110
                        elevation = clamp(elevation + dy / 170, 0.08, 1.52)
                    }, onZoom: { zoom = clamp(zoom * $0, 1, 8) },
                    onTap: { tap($0, shape, marks, scale, middle) })
                }
        }
        .background(MosColor.card)
        .accessibilityElement()
        .accessibilityLabel("3D track")
        .accessibilityValue(spoken(shape))
        .accessibilityHint(onPick == nil ? "" : "Swipe up or down to move along the track")
        .accessibilityAdjustableAction { direction in
            guard !points.isEmpty else { return }
            select(min(max(current + (direction == .increment ? 50 : -50), 0), points.count - 1))
        }
        .overlay(alignment: .topTrailing) {
            Button {
                (azimuth, elevation) = Self.start
                zoom = 1
                tapped = nil
            } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44).floatingGlass(Circle()) }
                .foregroundStyle(MosColor.text).padding(8).accessibilityLabel("Reset the view")
        }
        .overlay(alignment: .bottom) {
            Text(caption(shape)).font(MosFont.of(13, .medium)).multilineTextAlignment(.center).monospacedDigit()
                .padding(.horizontal, 10).padding(.vertical, 5).background(MosColor.card.opacity(0.8), in: Capsule()).padding(6)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: points.count) { _, _ in tapped = nil }
        .onChange(of: shown) { _, _ in if onPick != nil { tapped = nil } }
    }

    private var current: Int { max(0, min(shown, points.count) - 1) }

    // MARK: Drawing

    private func draw(_ context: GraphicsContext, _ shape: TrackProjection, _ marks: [(turn: Int, row: Int)], _ scale: Double, _ middle: CGPoint) {
        func screen(_ p: Vec3) -> CGPoint {
            let q = TrackProjection.project(p, azimuth: azimuth, elevation: elevation)
            return CGPoint(x: middle.x + q.x * scale, y: middle.y - q.y * scale)
        }
        let known = points.indices.filter { shape.places[$0] != nil }
        guard known.count > 1 else { return }
        let step = max(1, known.count / 900)
        let rows = known.indices.compactMap { $0 % step == 0 || $0 == known.count - 1 ? known[$0] : nil }
        let path = rows.compactMap { shape.places[$0].map(screen) }
        let posts = max(1, rows.count / 20)
        var trace = Path()
        trace.move(to: path[0])
        for i in rows.indices.dropFirst() {
            let a = points[rows[i - 1]], b = points[rows[i]]
            guard let stretch = shape.stretches[rows[i]], stretch == shape.stretches[rows[i - 1]] else { trace.move(to: path[i]); continue }
            trace.addLine(to: path[i])
            if shape.hasHeight, i.isMultiple(of: posts), let place = shape.places[rows[i]] {
                var post = Path()
                post.move(to: path[i])
                post.addLine(to: screen(Vec3(place.x, place.y, shape.ground)))
                context.stroke(post, with: .color(MosColor.text.opacity(0.13)), lineWidth: 1)
            }
            guard rows[i] < shown else { continue }
            var part = Path()
            part.move(to: path[i - 1])
            part.addLine(to: path[i])
            if let section, section.contains(a.t), section.contains(b.t) {
                context.stroke(part, with: .color(Color(hex: 0x3BE6CD)), style: StrokeStyle(lineWidth: 11, lineCap: .round))
            }
            // grey where the value was not measured
            let color = Color(hex: TrackScale.colour(speed ? b.knownSpeed.map { $0 * 3.6 } : b.strongestEdge(), daylight: true))
            context.stroke(part, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        context.stroke(trace, with: .color(MosColor.text.opacity(0.25)), lineWidth: 2)
        // numbers that would cover each other are left out until the track is zoomed
        var used: [CGPoint] = []
        for mark in marks {
            guard let p = shape.places[mark.row].map(screen), !used.contains(where: { hypot($0.x - p.x, $0.y - p.y) < 24 }) else { continue }
            used.append(p)
            context.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(MosColor.card))
            context.stroke(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(MosColor.iceBlue), lineWidth: 1.5)
            context.draw(Text("\(mark.turn + 1)").font(MosFont.of(10, .semibold)).foregroundColor(MosColor.text), at: p)
        }
        for (row, color) in [(showCursor ? current : -1, MosColor.text), (tapped ?? -1, MosColor.iceBlue)] {
            guard points.indices.contains(row), shape.stretches[row] != nil,
                  let p = shape.places[row].map(screen) else { continue }
            context.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(MosColor.card))
            context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(color))
        }
    }

    /// Row in the middle of each turn. No number where the position was unknown.
    private func numbered(_ shape: TrackProjection) -> [(turn: Int, row: Int)] {
        var row = 0
        return turns.enumerated().compactMap { i, turn in
            let t = turn.start + turn.duration / 2
            while row < points.count, points[row].t < t { row += 1 }
            guard row < points.count, points[row].t - t < 1, shape.stretches[row] != nil else { return nil }
            return (i, row)
        }
    }

    // MARK: Selection

    private func tap(_ p: CGPoint, _ shape: TrackProjection, _ marks: [(turn: Int, row: Int)], _ scale: Double, _ middle: CGPoint) {
        let x = (p.x - middle.x) / scale, y = (middle.y - p.y) / scale
        if let onTurn {
            let near = marks.compactMap { mark -> (turn: Int, d: Double)? in
                shape.places[mark.row].map {
                    let q = TrackProjection.project($0, azimuth: azimuth, elevation: elevation)
                    return (mark.turn, hypot(q.x - x, q.y - y) * scale)
                }
            }.min { $0.d < $1.d }
            if let near, near.d < 16 { onTurn(near.turn); return }
        }
        // a finger is about 44 points wide
        if let row = shape.nearest(x: x, y: y, azimuth: azimuth, elevation: elevation, within: 22 / scale, current: current) { select(row) } else { tapped = nil }
    }

    private func select(_ row: Int) {
        if let onPick { onPick(points[row].t) } else { tapped = row }
    }

    // MARK: Text

    private func values(_ row: Int) -> String {
        guard points.indices.contains(row) else { return "--" }
        let p = points[row]
        let edge = p.strongestEdge().map { Show.int($0) + "° edge" }
        return ([Show.time(p.t - (points.first?.t ?? p.t)), p.knownSpeed.map { Show.speed($0) } ?? "speed --",
                 p.height.map { Show.grouped($0) + " m" } ?? "height --"] + (speed ? [] : [edge ?? "edge --"])).joined(separator: " · ")
    }

    private func caption(_ shape: TrackProjection) -> String {
        if let tapped, points.indices.contains(tapped) { return values(tapped) }
        return shape.hasHeight ? "Heights to scale · Drag sideways to rotate" : "No altitude recorded, flat track"
    }

    private func spoken(_ shape: TrackProjection) -> String {
        guard points.indices.contains(current) else { return "No track recorded" }
        let heights = points.compactMap(\.height)
        let drop = heights.first.flatMap { a in heights.last.map { a - $0 } }
        return ["At " + values(tapped ?? current), drop.map { "\(Show.int(abs($0))) metres \($0 >= 0 ? "down" : "up") from start to end" } ?? "no altitude recorded",
                turns.isEmpty ? nil : "\(turns.count) turns"].compactMap { $0 }.joined(separator: ", ")
    }
}
