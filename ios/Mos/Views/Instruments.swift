import MosBLE
import SwiftUI
import MosFusion
import Charts

struct EdgeGauge: View {
    let name: String
    let angle: Double?
    let battery: Int?
    let temperature: Int?
    let source: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tilt = min(90, max(-90, angle ?? 0))
        VStack(spacing: 5) {
            HStack {
                Text(name.uppercased()).tracking(1)
                Spacer()
                if let battery {
                    Image(systemName: "battery.\(min(4, max(0, battery / 25)) * 25)percent")
                        .accessibilityLabel("Battery")
                }
                Text(battery.map { "\($0) %" } ?? "--").monospacedDigit()
            }.font(.caption.bold()).foregroundStyle(MosColor.secondary)
            ZStack {
                ForEach(-6...6, id: \.self) { i in
                    Capsule().fill(MosColor.grey.opacity(i % 3 == 0 ? 0.9 : 0.4))
                        .frame(width: 1.5, height: i % 3 == 0 ? 7 : 4)
                        .offset(y: -49).rotationEffect(.degrees(Double(i * 15)))
                }
                Circle().trim(from: 0, to: abs(tilt) / 360)
                    .stroke(MosColor.iceBlue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 82, height: 82).rotationEffect(.degrees(-90))
                    .scaleEffect(x: tilt < 0 ? -1 : 1, y: 1)
                ZStack {
                    RoundedRectangle(cornerRadius: 4).stroke(MosColor.navy, lineWidth: 2)
                        .frame(width: 17, height: 25).offset(y: -15)
                    Capsule().fill(MosColor.navy).frame(width: 58, height: 4)
                    Circle().fill(MosColor.card).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(MosColor.navy, lineWidth: 2))
                }.rotationEffect(.degrees(tilt)).opacity(angle == nil ? 0.22 : 1)
            }.frame(height: 90).offset(y: 11)
                .animation(reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.94), value: tilt)
                .accessibilityHidden(true)
            Text(angle.map { "\(Show.int(abs($0)))°" } ?? "--")
                .font(MosFont.number(42)).minimumScaleFactor(0.65).lineLimit(1)
            if let temperature {
                Label("\(source)  \(temperature) °C", systemImage: "thermometer.medium")
                    .font(.caption.monospacedDigit()).foregroundStyle(MosColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            } else {
                Text("Temperature --").font(.caption).foregroundStyle(MosColor.secondary)
            }
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct ModeTile: View {
    let mode: SkiMode
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var detail: (String, String) {
        switch mode {
        case .track: return ("location", "Record only")
        case .active: return ("waveform", "Ten turns to set your baseline")
        case .flow: return ("mountain.2", "One tip on the lift")
        case .monitor: return ("waveform.path.ecg", "Follow one metric")
        case .pro: return ("scope", "Drills in 20 levels")
        case .beat: return ("metronome", "Find the beat of your turns")
        case .challenge: return ("timer", "30 seconds at an even beat")
        case .restart: return ("arrow.counterclockwise", "Balance and parallel skis")
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: detail.0).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(mode.menuTitle).font(MosFont.of(19, .semibold))
                Text(detail.1).font(.subheadline).foregroundStyle(MosColor.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2).opacity(selected ? 1 : 0.35)
        }.padding(17).instrumentCard()
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(MosColor.iceBlue.opacity(selected ? 1 : 0), lineWidth: 1.5))
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.92), value: selected)
    }
}

struct TracePoint: Identifiable {
    let id: Int
    let value: Double
    /// Points of different parts are not connected.
    var part = 0
}

struct TraceChart: View {
    let title: String
    let points: [TracePoint]
    var cursor: Int? = nil
    var body: some View {
        let lo = points.map(\.value).min() ?? 0
        let hi = points.map(\.value).max() ?? 0
        let fill = LinearGradient(colors: [MosColor.teal.opacity(0.34), MosColor.teal.opacity(0.01)],
                                  startPoint: .top, endPoint: .bottom)
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Position", point.id), yStart: .value("Minimum", lo),
                         yEnd: .value(title, point.value), series: .value("Part", point.part))
                    .interpolationMethod(.monotone).foregroundStyle(fill)
                LineMark(x: .value("Position", point.id), y: .value(title, point.value), series: .value("Part", point.part))
                    .interpolationMethod(.monotone).foregroundStyle(MosColor.teal)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            if let cursor {
                RuleMark(x: .value("Playback", cursor)).foregroundStyle(MosColor.navy)
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: lo...max(lo + 0.1, hi))
        .chartXScale(range: .plotDimension(padding: 0))
        .padding(.vertical, 4)
    }
}

extension BatteryReading {
    /// The percentage is an estimate from the voltage. An old value is named as such, an unknown one is never 0.
    var text: String {
        switch self {
        case .unknown: return "--"
        case .current(let s): return s.percent.map { "\($0) %" } ?? "--"
        case .lastKnown(let s): return s.percent.map { "\($0) % last known" } ?? "--"
        }
    }
    var currentPercent: Int? { isCurrent ? snapshot?.percent : nil }
    var warns: Bool { isCurrent && (snapshot?.level ?? .normal) > .normal }
}

extension BatteryPreflight {
    /// A line to read before the run. nil if both sensors are ready. It never keeps anybody from starting.
    var hint: String? {
        let lines = [Side.left, .right].compactMap { side -> String? in
            let name = side == .left ? "Left" : "Right"
            switch self[side] {
            case .ready: return nil
            case .low: return "\(name) sensor battery is low."
            case .critical: return "\(name) sensor battery is very low. Charge it before the run."
            case .unknown: return "\(name) sensor battery is unknown."
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
}
