import Observation
import SwiftUI
import UIKit

/// The six looks. All of them use the same components and only change the palette.
enum ThemeMode: String, CaseIterable, Identifiable, Codable {
    case stealth, alpine, tactical, executive, academic, athlete
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        switch self {
        case .stealth: "Tiefdunkel, gedämpftes Mint"
        case .alpine: "Helle Schnee-Ansicht mit Eisblau, gut in der Sonne"
        case .tactical: "Technische Anzeige in Grün"
        case .executive: "Ruhiges Dunkelblau für Zahlen und Projekte"
        case .academic: "Hell und ruhig zum Lesen und Lernen"
        case .athlete: "Dunkel mit kräftigem Orange für Leistungswerte"
        }
    }
    var palette: Palette {
        switch self {
        case .stealth: Palette(0x0B0E13, 0x12171F, 0x1A2029, 0xF5F7FA, 0xA0AAB6, 0x2FFFCF, 0x7B5CFF, 0xFF5C7A, dark: true)
        case .alpine: Palette(0xEEF4F8, 0xFFFFFF, 0xDFEAF1, 0x0E1C26, 0x4B5F6D, 0x00648F, 0x3D4FB8, 0xB3203F, dark: false)
        case .tactical: Palette(0x060A07, 0x0E1510, 0x17211A, 0xE8F5EA, 0x93A897, 0x7CF29A, 0x2AA9A0, 0xFF6B57, dark: true)
        case .executive: Palette(0x0C111B, 0x141B28, 0x1E2737, 0xF2F4F8, 0xA3AEC0, 0xD8B56A, 0x6C8FD6, 0xF0697A, dark: true)
        case .academic: Palette(0xF6F5F1, 0xFFFFFF, 0xE9E7DF, 0x1E2328, 0x586069, 0x2E5A46, 0x41568C, 0xA3332F, dark: false)
        case .athlete: Palette(0x0E0D10, 0x18161B, 0x242128, 0xFAF7F5, 0xB0A8AE, 0xFF8A3D, 0xE0457B, 0xFF5252, dark: true)
        }
    }
}

struct Palette {
    var background, surface, elevated, text, secondary, accent, accent2, warning: Color
    var dark: Bool
    init(_ background: UInt32, _ surface: UInt32, _ elevated: UInt32, _ text: UInt32, _ secondary: UInt32,
         _ accent: UInt32, _ accent2: UInt32, _ warning: UInt32, dark: Bool) {
        self.background = Color(hex: background); self.surface = Color(hex: surface); self.elevated = Color(hex: elevated)
        self.text = Color(hex: text); self.secondary = Color(hex: secondary)
        self.accent = Color(hex: accent); self.accent2 = Color(hex: accent2); self.warning = Color(hex: warning)
        self.dark = dark
    }
}

/// Only changed on the main thread. Views that read MosColor are redrawn when the mode changes.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()
    var mode: ThemeMode {
        didSet {
            palette = mode.palette
            UserDefaults.standard.set(mode.rawValue, forKey: "theme")
        }
    }
    private(set) var palette: Palette
    private init() {
        let m = UserDefaults.standard.string(forKey: "theme").flatMap(ThemeMode.init) ?? .stealth
        mode = m
        palette = m.palette
    }
}

/// `background` is also the text colour on accent areas, so it has strong contrast to the accent in every mode.
enum MosColor {
    private static var p: Palette { ThemeStore.shared.palette }
    static var background: Color { p.background }
    static var card: Color { p.surface }
    static var elevated: Color { p.elevated }
    static var mint: Color { p.accent }
    static var turquoise: Color { p.accent }
    static var violet: Color { p.accent2 }
    static var warning: Color { p.warning }
    static var text: Color { p.text }
    static var secondary: Color { p.secondary }
    static var coaching: LinearGradient { LinearGradient(colors: [p.accent, p.accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// SF Pro. Sizes follow the text size of the system, up to a limit that still fits on a small phone.
enum MosFont {
    static func of(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: scaled(size), weight: weight)
    }
    /// Live values must not jump sideways, so they use digits of equal width.
    static func number(_ size: CGFloat) -> Font { of(size, .bold).monospacedDigit() }
    private static func scaled(_ size: CGFloat) -> CGFloat {
        min(UIFontMetrics.default.scaledValue(for: size), size * (size > 24 ? 1.2 : 1.6))
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(MosColor.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct Value: View {
    var title: String
    var value: String
    var size: CGFloat = 24
    var color = MosColor.text
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(MosFont.of(11, .medium)).foregroundStyle(MosColor.secondary)
            Text(value).font(MosFont.number(size)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Glove-friendly button, at least 64 pt high.
struct BigButtonStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MosFont.of(18, .semibold))
            .foregroundStyle(filled ? MosColor.background : MosColor.text)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, 12)
            .background(filled ? MosColor.mint : MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Screen<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(MosFont.of(32, .bold)).foregroundStyle(MosColor.text).accessibilityAddTraits(.isHeader)
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 88) // room for the JARVIS button
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
    }
}

enum Show {
    static func time(_ s: Double) -> String {
        let n = max(Int(s), 0)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%02d:%02d", n / 60, n % 60)
    }
    static func int(_ v: Double) -> String { String(Int(v.rounded())) }
    static func decimal(_ v: Double) -> String { String(format: "%.1f", locale: Locale(identifier: "de_DE"), v) }
    static func km(_ m: Double) -> String { String(format: "%.1f km", locale: Locale(identifier: "de_DE"), m / 1000) }
    static func speed(_ v: Double) -> String { int(v * 3.6) + " km/h" }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: "de_DE"))) }
    static func clock(_ d: Date) -> String { d.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE"))) }
}
