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
                Image(systemName: "battery.\(min(4, max(0, (battery ?? 0) / 25)) * 25)percent")
                    .accessibilityLabel("Akku")
                Text(battery.map { "\($0) %" } ?? "–").monospacedDigit()
            }.font(.caption.bold()).foregroundStyle(MosColor.secondary)
            ZStack {
                ForEach(-6...6, id: \.self) { i in
                    Capsule().fill(.white.opacity(i % 3 == 0 ? 0.65 : 0.24))
                        .frame(width: 1.5, height: i % 3 == 0 ? 7 : 4)
                        .offset(y: -49).rotationEffect(.degrees(Double(i * 15)))
                }
                Circle().trim(from: 0, to: abs(tilt) / 360)
                    .stroke(MosColor.iceBlue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 82, height: 82).rotationEffect(.degrees(-90))
                    .scaleEffect(x: tilt < 0 ? -1 : 1, y: 1)
                ZStack {
                    RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 2)
                        .frame(width: 17, height: 25).offset(y: -15)
                    Capsule().frame(width: 58, height: 4)
                    Circle().fill(MosColor.background).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }.rotationEffect(.degrees(tilt)).opacity(angle == nil ? 0.22 : 1)
            }.frame(height: 90).offset(y: 11)
                .animation(reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.94), value: tilt)
                .accessibilityHidden(true)
            Text(angle.map { "\(Show.int(abs($0)))°" } ?? "–")
                .font(MosFont.number(42)).minimumScaleFactor(0.65).lineLimit(1)
            if let temperature {
                Label("\(source)  \(temperature) °C", systemImage: "thermometer.medium")
                    .font(.caption.monospacedDigit()).foregroundStyle(MosColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            } else {
                Text("Temperatur –").font(.caption).foregroundStyle(MosColor.secondary)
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
        case .track: return ("location", "Nur aufzeichnen")
        case .active: return ("waveform", "Zehn Schwünge zum Einmessen")
        case .flow: return ("mountain.2", "Ein Tipp im Lift")
        case .monitor: return ("waveform.path.ecg", "Eine Messgröße verfolgen")
        case .pro: return ("scope", "Übungen in 20 Stufen")
        case .beat: return ("metronome", "Deinen Schwungtakt finden")
        case .challenge: return ("timer", "30 Sekunden im gleichen Takt")
        case .restart: return ("arrow.counterclockwise", "Mitte und Parallelität")
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: detail.0).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(mode.rawValue).font(MosFont.of(19, .semibold))
                Text(detail.1).font(.subheadline).foregroundStyle(MosColor.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2).opacity(selected ? 1 : 0.35)
        }.padding(17).instrumentCard()
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(selected ? 0.7 : 0), lineWidth: 1))
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.92), value: selected)
    }
}

struct TracePoint: Identifiable {
    let id: Int
    let value: Double
}

struct TraceChart: View {
    let title: String
    let points: [TracePoint]
    var cursor: Int? = nil
    var body: some View {
        let lo = points.map(\.value).min() ?? 0
        let hi = points.map(\.value).max() ?? 0
        let fill = LinearGradient(colors: [MosColor.iceBlue.opacity(0.34), MosColor.iceBlue.opacity(0.01)],
                                  startPoint: .top, endPoint: .bottom)
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Position", point.id), yStart: .value("Minimum", lo),
                         yEnd: .value(title, point.value))
                    .interpolationMethod(.monotone).foregroundStyle(fill)
                LineMark(x: .value("Position", point.id), y: .value(title, point.value))
                    .interpolationMethod(.monotone).foregroundStyle(MosColor.iceBlue)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            if let cursor {
                RuleMark(x: .value("Wiedergabe", cursor)).foregroundStyle(.white)
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: lo...max(lo + 0.1, hi))
        .chartXScale(range: .plotDimension(padding: 0))
        .padding(.vertical, 4)
    }
}

struct TurnTrace: View {
    let title: String
    let points: [TracePoint]
    var body: some View {
        if points.count > 1 {
            Card {
                Text(title).font(.headline)
                TraceChart(title: title, points: points).frame(height: 96)
                HStack {
                    Text("Schwung \(points.first?.id ?? 1)–\(points.last?.id ?? 1)")
                    Spacer()
                    Text("\(Show.decimal(points.map(\.value).min() ?? 0))° – \(Show.decimal(points.map(\.value).max() ?? 0))°")
                }.font(.caption.monospacedDigit()).foregroundStyle(MosColor.secondary)
            }
        }
    }
}
