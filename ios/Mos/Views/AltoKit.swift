import MosCoachCore
import MosFusion
import SwiftUI

/// Small tracked capitals used for every section label.
struct Caps: View {
    var text: String
    var size: CGFloat = 11
    var color = MosColor.secondary
    init(_ text: String, size: CGFloat = 11, color: Color = MosColor.secondary) {
        self.text = text; self.size = size; self.color = color
    }
    var body: some View {
        Text(text.uppercased()).font(MosFont.of(size, .semibold)).tracking(size * 0.14).foregroundStyle(color)
    }
}

/// Score with the small unit below. Unknown stays "--".
struct ScoreText: View {
    var score: Int?
    var size: CGFloat = 20
    var color = MosColor.text
    /// A value of a single segment starts at three turns and is not the Alto:IQ: pass "Segment".
    var label: String = ScoreName.title
    /// Tone of a shade behind the small label, for white text on a bright ground.
    var bed: Color? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let under: Color = bed.map { $0.opacity(WhiteTextBed.opacity(WhiteTextBed.unit, contrast)) } ?? .clear
        return VStack(spacing: 1) {
            Text(score.map(String.init) ?? "--").font(MosFont.of(size, .medium)).monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(MosFont.of(max(9, size * 0.42))).lineLimit(1).fixedSize().opacity(bed == nil ? 0.7 : 1)
                .background { Capsule().fill(under).padding(-5).blur(radius: 2) }
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "\(label) \($0)" } ?? "\(label) not available")
    }
}

/// Shade behind white text on a bright ground. This is the only place that decides how dark it is. Each value is the
/// least that reaches 4.5 to 1 for small text and 3 to 1 for large text on the brightest colour behind it.
enum WhiteTextBed {
    static let teal = Color(hex: 0x0A5258)      // the dark tone of the season gradient
    static let blue = Color(hex: 0x10324A)      // of the blue end
    static let small = 0.68                     // captions, directly behind them
    static let tile = 0.45                      // the whole score tile, enough for the large number
    static let unit = 0.42                      // added behind the small word under the number
    static let portrait = 0.61
    /// With Increase Contrast nothing is lighter than this.
    static let increased = 0.8
    static func opacity(_ standard: Double, _ contrast: ColorSchemeContrast) -> Double {
        contrast == .increased ? max(standard, increased) : standard
    }
}

private struct BedBehindWhiteText: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let fill: Color = WhiteTextBed.teal.opacity(WhiteTextBed.opacity(WhiteTextBed.small, contrast))
        // soft edge: it starts far enough outside, so that it is whole where the letters are. Nothing moves.
        return content.background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill).padding(-8).blur(radius: 3) }
    }
}

extension View {
    func whiteTextBed() -> some View { modifier(BedBehindWhiteText()) }
}

/// Pale square with the score, set into gradient and dark capsules.
struct ScoreTile: View {
    var score: Int?
    var color = Color.white
    var label: String = ScoreName.title
    /// nil on a dark card, where the pale tile of the reference is readable as it is.
    var tone: Color? = WhiteTextBed.teal
    @Environment(\.colorSchemeContrast) private var contrast
    private var back: Color {
        guard let tone, color == .white else { return color.opacity(0.18) }
        return tone.opacity(WhiteTextBed.opacity(WhiteTextBed.tile, contrast))
    }
    var body: some View {
        ScoreText(score: score, size: 26, color: color, label: label, bed: color == .white ? tone : nil)
            .padding(.horizontal, 4).frame(minWidth: 79, minHeight: 80)
            .background(back, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct DisciplineIcon: View {
    var discipline: Discipline
    var size: CGFloat = 25
    var body: some View {
        Canvas { context, area in
            let s = Double(area.width)
            let ink = GraphicsContext.Shading.color(MosColor.navy)
            func line(_ points: [(Double, Double)], _ width: Double) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0 * s, y: $0.1 * s) })
                context.stroke(path, with: ink, style: StrokeStyle(lineWidth: width * s, lineCap: .round))
            }
            switch discipline {
            case .parallel:
                line([(0.40, 0.68), (0.47, 0.32)], 0.11)
                line([(0.57, 0.68), (0.64, 0.32)], 0.11)
            case .carving:
                var half = Path()
                half.addArc(center: CGPoint(x: s * 0.56, y: s * 0.5), radius: s * 0.21,
                            startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
                half.closeSubpath()
                context.fill(half, with: ink)
            case .short:
                var wave = Path()
                wave.move(to: CGPoint(x: s * 0.44, y: s * 0.27))
                wave.addCurve(to: CGPoint(x: s * 0.56, y: s * 0.73),
                              control1: CGPoint(x: s * 0.30, y: s * 0.52), control2: CGPoint(x: s * 0.72, y: s * 0.48))
                context.stroke(wave, with: ink, style: StrokeStyle(lineWidth: s * 0.13, lineCap: .round))
            case .moguls:
                for x in [0.36, 0.64] {
                    var bump = Path()
                    bump.addArc(center: CGPoint(x: x * s, y: s * 0.60), radius: s * 0.13,
                                startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                    bump.closeSubpath()
                    context.fill(bump, with: ink)
                }
            case .powder:
                for x in [0.32, 0.5, 0.68] {
                    for y in [0.41, 0.59] {
                        context.fill(Path(ellipseIn: CGRect(x: (x - 0.065) * s, y: (y - 0.065) * s, width: 0.13 * s, height: 0.13 * s)), with: ink)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(Color(hex: 0xC3D2DE), in: Circle())
        .accessibilityHidden(true)
    }
}

struct DisciplineChip: View {
    var discipline: Discipline
    var body: some View {
        HStack(spacing: 7) {
            DisciplineIcon(discipline: discipline, size: 23)
            Caps(discipline.rawValue, size: 9)
        }
        .padding(.leading, 4).padding(.trailing, 11).frame(height: 31)
        .background(MosColor.background, in: Capsule())
    }
}

/// Shield of a skill level.
struct LevelShield: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = min(w, h) * 0.17
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h * 0.66))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - w * 0.10, y: rect.minY + h * 0.80), control: CGPoint(x: rect.maxX, y: rect.minY + h * 0.76))
        p.addLine(to: CGPoint(x: rect.midX + w * 0.08, y: rect.maxY - h * 0.02))
        p.addQuadCurve(to: CGPoint(x: rect.midX - w * 0.08, y: rect.maxY - h * 0.02), control: CGPoint(x: rect.midX, y: rect.maxY + h * 0.02))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.10, y: rect.minY + h * 0.80))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.66), control: CGPoint(x: rect.minX, y: rect.minY + h * 0.76))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct LevelBadge: View {
    var level: Int?
    /// The next level is shown as an empty grey shield.
    var reached = true
    var width: CGFloat = 52
    private var filled: Bool { reached && level != nil }
    var body: some View {
        VStack(spacing: -1) {
            Text("Level").font(MosFont.of(width * 0.18, .medium))
            Text(level.map(String.init) ?? "?").font(MosFont.of(width * 0.35, .medium)).monospacedDigit()
        }
        .foregroundStyle(filled ? Color.white : MosColor.secondary)
        .padding(.bottom, width * 0.08)
        .frame(width: width, height: width * 0.81)
        // the shield is a drawing of fixed size, its number must stay inside
        .dynamicTypeSize(...DynamicTypeSize.large)
        .background {
            if filled {
                // the reference shows levels 13 to 20 darker and 22 to 30 brighter, here in the same hues but dark enough
                // for white text: 5.7 and 4.5 to 1
                LevelShield().fill((level ?? 0) > 20 ? Color(hex: 0x0A8579) : Color(hex: 0x03746A))
            } else {
                LevelShield().fill(Color(hex: 0xD3DEE7))
                LevelShield().stroke(MosColor.grey, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { "Level \($0)" } ?? "Level not known yet")
    }
}

/// Thirty small tiles in three colours, ten per stage. The name of a stage starts where its tiles start.
struct LevelTiles: View {
    var level: Int?
    private static func tint(_ i: Int) -> Color {
        i <= 10 ? Color(hex: 0x107374) : i <= 20 ? Color(hex: 0x1BC7BB) : Color(hex: 0x29F1D0)
    }
    var body: some View {
        let reached = level ?? 0
        VStack(spacing: 8) {
            HStack(spacing: 1.5) {
                ForEach(1...30, id: \.self) { i in
                    Rectangle().fill(i <= reached ? Self.tint(i) : MosColor.line)
                        .overlay(alignment: .trailing) {
                            // mark at the end of a stage that is still ahead
                            if (i == 10 || i == 20) && i > reached { Rectangle().fill(MosColor.grey).frame(width: 1) }
                        }
                }
            }
            .frame(height: 7).clipShape(RoundedRectangle(cornerRadius: 2))
            HStack(spacing: 0) {
                stage("Intermediate", reached >= 10)
                stage("Advanced", reached >= 20)
                stage("Expert", reached >= 30)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { "\($0) of 30 levels" } ?? "No level yet")
    }
    private func stage(_ name: String, _ done: Bool) -> some View {
        HStack(spacing: 4) {
            Text(name)
            if done { Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)) }
        }
        .font(MosFont.of(11.5)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(done ? MosColor.text : MosColor.secondary)
    }
}

/// Approved mark from ALTO_FINAL_BRAND, same vector points.
struct AltoMark: Shape {
    func path(in rect: CGRect) -> Path {
        let box = CGRect(x: 17, y: 16, width: 66, height: 63)
        let k = min(rect.width / box.width, rect.height / box.height)
        func at(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.midX + (x - box.midX) * k, y: rect.midY + (y - box.midY) * k)
        }
        var p = Path()
        p.move(to: at(17, 79)); p.addLine(to: at(48, 20))
        p.addQuadCurve(to: at(55, 21), control: at(51, 15))
        p.addLine(to: at(83, 79)); p.addLine(to: at(69, 79)); p.addLine(to: at(51, 44)); p.addLine(to: at(31, 79))
        p.closeSubpath()
        p.move(to: at(40, 77)); p.addLine(to: at(51, 59)); p.addLine(to: at(64, 79)); p.addLine(to: at(40, 79))
        p.closeSubpath()
        return p
    }
}

/// Blue pill for the one main action of a screen.
struct MainPillStyle: ButtonStyle {
    var outlined = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MosFont.of(14, .semibold)).tracking(1.6)
            .foregroundStyle(outlined ? MosColor.iceBlue : Color.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(outlined ? Color.clear : MosColor.iceBlue, in: Capsule())
            .overlay(Capsule().strokeBorder(MosColor.iceBlue, lineWidth: outlined ? 1.5 : 0))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Column of a statistics row.
struct Stat: View {
    var title: String
    var value: String
    /// Dark text on the gradient of a season.
    var strong = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Caps(title, size: 9.5, color: strong ? Color(hex: 0x041441) : MosColor.secondary)
            Text(value).font(MosFont.of(15, .medium)).foregroundStyle(strong ? Color(hex: 0x041441) : MosColor.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: English names for values the core reports in German

extension Metric {
    var label: String {
        switch self {
        case .parallel: return "Parallel Skis"
        case .similarity: return "Edging Similarity"
        case .pressure: return "Outside Ski Load (estimate)"
        case .sync: return "Boot Sync"
        case .rotation: return "Boot Rotation"
        default: return rawValue
        }
    }
    func text(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        switch self {
        case .duration: return String(format: "%.2f s", value)
        case .centered, .stability: return Show.decimal(value) + "°"
        case .transition: return Show.int(value) + " ms"
        case .rotation: return Show.int(value) + "°/s"
        default: return Show.int(value) + unit
        }
    }
    /// What the app really evaluates, and where that is only an estimate from the boots, what it is not.
    var definition: String { [evaluated, bootNote].compactMap { $0 }.joined(separator: " ") }
    private var evaluated: String {
        switch self {
        case .centered: return "How far your boots lean forward or back from the middle while you steer."
        case .stability: return "How much the forward and backward lean of your boots varies during the turn."
        case .pressure: return "Share of the measured boot acceleration on the outside ski. An estimate from motion, not a pressure reading."
        case .angle: return "The largest edge angle of the outside boot during the turn."
        case .early: return "How early in the turn you reach most of your edge angle."
        case .similarity: return "How closely the edge angles of both boots match during the turn."
        case .parallel: return "How parallel your boots stay during the turn."
        case .shape: return "How evenly the edge angle builds and releases, without extra corrections."
        case .separation: return "How much your upper body and boots rotate against each other. Needs the iPhone fixed to the chest."
        case .duration: return "Time from one edge change to the next."
        case .transition: return "Time between releasing the old edges and engaging the new ones."
        case .rhythm: return "How even the time between your turns is."
        case .sync: return "Average difference between the angles of both boots."
        case .rotation: return "How fast your boots rotate through the turn."
        }
    }
}

extension Exercise {
    var steps: [String] {
        switch self {
        case .javelin: return ["Balance on the outside ski and keep it quiet.", "Hold your fore and aft balance steady through the arc.", "The app scores steady boot lean, not the crossed ski."]
        case .tracks: return ["Leave two parallel lines in the snow.", "Tip both edges early and at the same rate.", "The app scores matching angles and early edging."]
        case .outside: return ["Guide both boots in the same direction.", "Stand on the outside ski through the finish.", "The app scores the angle between the boots, not pressure."]
        case .leapers: return ["Change both edges at the same moment.", "Stay light through the transition.", "The app scores the time between left and right boot, not a jump."]
        case .pivot: return ["Turn both boots evenly with little edge angle.", "Stay in a narrow corridor.", "The app scores parallel rotation at a low edge angle."]
        case .steps: return ["Take small steps through the whole turn.", "Keep the beat even.", "The app scores the rhythm of your turns only."]
        }
    }
}
