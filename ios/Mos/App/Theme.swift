import MosMapCore
import SwiftUI
import UIKit

/// Light palette, measured on the 2025/26 reference frames at 375 pt width.
enum MosColor {
    static let background = Color(hex: 0xD9E3EC)
    static let card = Color(hex: 0xF7F9FD)
    static let tile = Color(hex: 0xE4EFF8)
    static let iceBlue = Color(hex: 0x0D5FC7)
    static let glacier = Color(hex: 0x74C4E1)
    static let frost = Color(hex: 0xF7F9FD)
    static let warning = Color(hex: 0xC0263D)
    static let text = Color(hex: 0x16202E)
    static let secondary = Color(hex: 0x556576)        // 4.6 to 1 on the background, 5.7 on cards
    static let line = Color(hex: 0xDCE5ED)
    static let navy = Color(hex: 0x282D44)
    static let chip = Color(hex: 0x3B495E)
    static let teal = Color(hex: 0x22C7BB)
    static let deepTeal = Color(hex: 0x0B6E70)
    static let mint = Color(hex: 0x3BE6CD)
    static let grey = Color(hex: 0x7F98A8)
    static let recording = Color(hex: 0xD3212D)
    static let coaching = LinearGradient(colors: [Color(hex: 0xA18CFC), glacier, mint], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Outfit if it is in the bundle, otherwise the system font.
enum MosFont {
    static let hasOutfit = UIFont(name: "Outfit", size: 12) != nil || !UIFont.fontNames(forFamilyName: "Outfit").isEmpty

    static func of(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        hasOutfit ? Font.custom("Outfit", size: size).weight(weight) : Font.system(size: size, weight: weight, design: .default)
    }
    /// Live values must not jump sideways, so they use digits of equal width.
    static func number(_ size: CGFloat) -> Font { of(size, .semibold).monospacedDigit() }
}

extension View {
    /// White card of the light layout.
    func instrumentCard(_ radius: CGFloat = 38) -> some View {
        background(MosColor.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Liquid Glass for controls that float above the map, solid when the system asks for less transparency.
    func floatingGlass<S: Shape>(_ shape: S) -> some View { modifier(FloatingGlass(shape: shape)) }
}

private struct FloatingGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var solid

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !solid {
            content.background(MosColor.card.opacity(0.55), in: shape).glassEffect(.regular, in: shape)
        } else {
            content.background(MosColor.card.opacity(solid ? 1 : 0.94), in: shape)
                .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .instrumentCard()
    }
}

struct Value: View {
    var title: String
    var value: String
    var size: CGFloat = 24
    var color = MosColor.text
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(MosFont.of(12, .semibold)).tracking(0.7).foregroundStyle(MosColor.secondary)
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
            .foregroundStyle(filled ? Color.white : MosColor.iceBlue)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, 12)
            .background(filled ? MosColor.iceBlue : MosColor.card, in: Capsule())
            .overlay(Capsule().strokeBorder(MosColor.iceBlue.opacity(filled ? 0 : 0.28), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Screen<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(MosFont.of(28, .semibold)).foregroundStyle(MosColor.text)
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .frame(maxWidth:760)
            .frame(maxWidth:.infinity)
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
    }
}

enum Show {
    private static let locale = Locale(identifier: "en_US")
    static func time(_ s: Double) -> String {
        guard let whole = Whole.cut(s) else { return "--" }
        let n = max(whole, 0)
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%02d:%02d", n / 60, n % 60)
    }
    static func int(_ v: Double) -> String { Whole.rounded(v).map(String.init) ?? "--" }
    static func grouped(_ v: Double) -> String { Whole.rounded(v)?.formatted(.number.locale(locale)) ?? "--" }
    static func decimal(_ v: Double) -> String { String(format: "%.1f", locale: locale, v) }
    static func km(_ m: Double) -> String { String(format: "%.1f km", locale: locale, m / 1000) }
    static func speed(_ v: Double) -> String { v >= 0 ? Whole.rounded(v * 3.6).map { "\($0) km/h" } ?? "--" : "--" }
    // Totals start at 0 and stay there if nothing was measured, so 0 is not a result.
    static func topSpeed(_ v: Double) -> String { v > 0 ? speed(v) : "--" }
    static func turns(_ n: Int) -> String { n > 0 ? grouped(Double(n)) : "--" }
    static func turnText(_ n: Int) -> String { n == 1 ? "1 turn" : turns(n) + " turns" }
    static func height(_ v: Double) -> String { v.isFinite && v > 0 ? grouped(v) + " m" : "--" }
    /// "3 h 12 min"
    static func hours(_ s: Double) -> String {
        guard s > 0, let whole = Whole.rounded(s / 60) else { return "--" }
        let minutes = max(1, whole)
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
    static func distance(_ v: Double) -> String { v.isFinite && v > 0 ? km(v) : "--" }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: "en_GB"))) }
    static func shortDay(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB"))) }
    static func clock(_ d: Date) -> String { d.formatted(.dateTime.hour().minute().locale(locale)) }
}
