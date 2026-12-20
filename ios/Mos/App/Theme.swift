import SwiftUI
import UIKit

enum MosColor {
    static let background = Color(hex: 0x06080B)
    static let card = Color(hex: 0x11151C)
    static let iceBlue = Color(hex: 0x38BDF8)
    static let glacier = Color(hex: 0xADB4BD)
    static let frost = Color(hex: 0xF5F6F7)
    static let warning = Color(hex: 0xFF8892)
    static let text = Color(hex: 0xFFFFFF)
    static let secondary = Color(hex: 0x94A3B8)
    static let coaching = LinearGradient(colors: [glacier, frost], startPoint: .topLeading, endPoint: .bottomTrailing)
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
    static func number(_ size: CGFloat) -> Font { Font.system(size:size, weight:.bold, design:.monospaced) }
}

extension View {
    func instrumentCard() -> some View {
        let outline = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let sheen = LinearGradient(colors: [.white.opacity(0.32),.white.opacity(0.045),.white.opacity(0.13)],
                                   startPoint:.topLeading,endPoint:.bottomTrailing)
        return background {
            outline.fill(.ultraThinMaterial)
                .overlay(outline.fill(MosColor.background.opacity(0.62)))
                .overlay(outline.fill(LinearGradient(colors:[.white.opacity(0.045),.clear],
                                                     startPoint:.topLeading,endPoint:.bottomTrailing)))
                .overlay(outline.strokeBorder(sheen,lineWidth:0.5))
                .allowsHitTesting(false)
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
            .foregroundStyle(filled ? MosColor.background : MosColor.text)
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.horizontal, 12)
            .background(filled ? MosColor.text : MosColor.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Screen<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(MosFont.of(34, .bold)).foregroundStyle(MosColor.text)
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
