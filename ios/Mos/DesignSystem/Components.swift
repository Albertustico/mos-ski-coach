import SwiftUI
import UIKit

struct SmallButtonStyle: ButtonStyle {
    var filled = false
    var tint: Color?
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MosFont.of(16, .semibold))
            .foregroundStyle(filled ? MosColor.background : tint ?? MosColor.text)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(filled ? tint ?? MosColor.mint : MosColor.elevated, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : enabled ? 1 : 0.4)
    }
}

/// Icon, title and one line below. The basic row of all lists.
struct Row<Trailing: View>: View {
    var icon: String
    var title: String
    var detail = ""
    var tint = MosColor.mint
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(MosFont.of(17, .semibold)).foregroundStyle(MosColor.text).multilineTextAlignment(.leading)
                if !detail.isEmpty {
                    Text(detail).font(MosFont.of(14)).foregroundStyle(MosColor.secondary).lineLimit(3).multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 4)
            trailing
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

extension Row where Trailing == EmptyView {
    init(icon: String, title: String, detail: String = "", tint: Color = MosColor.mint) {
        self.init(icon: icon, title: title, detail: detail, tint: tint) { EmptyView() }
    }
}

struct SectionTitle: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(MosFont.of(20, .bold)).foregroundStyle(MosColor.text).padding(.top, 8).accessibilityAddTraits(.isHeader)
    }
}

struct EmptyNote: View {
    var icon: String
    var title: String
    var text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(MosColor.mint)
            Text(title).font(MosFont.of(19, .semibold)).foregroundStyle(MosColor.text)
            Text(text).font(MosFont.of(15)).foregroundStyle(MosColor.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(MosColor.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Error with the way out of it.
struct ErrorNote: View {
    var text: String
    var settings = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(MosFont.of(15, .medium)).foregroundStyle(MosColor.warning)
            if settings, let u = URL(string: UIApplication.openSettingsURLString) {
                Button("iOS-Einstellungen öffnen") { UIApplication.shared.open(u) }.buttonStyle(SmallButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(MosColor.warning.opacity(0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Honest note about what a number or a function cannot do.
struct Hint: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "info.circle") }
            .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Chips<T: Hashable>: View {
    var options: [T]
    var title: (T) -> String
    @Binding var selection: T
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { o in
                    Button { selection = o } label: {
                        Text(title(o)).font(MosFont.of(15, .medium))
                            .foregroundStyle(o == selection ? MosColor.background : MosColor.text)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(o == selection ? MosColor.mint : MosColor.elevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(o == selection ? .isSelected : [])
                }
            }
        }
    }
}

struct Ring: View {
    var progress: Double
    var text: String
    var size: CGFloat = 92
    var body: some View {
        ZStack {
            Circle().stroke(MosColor.elevated, lineWidth: 9)
            Circle().trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(MosColor.mint, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(text).font(MosFont.number(size * 0.22)).foregroundStyle(MosColor.text).minimumScaleFactor(0.5).padding(8)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }
}

/// Line chart without axes for live values. Scales to its content.
struct LiveLine: View {
    var values: [Double]
    var range: ClosedRange<Double>?
    var color = MosColor.mint
    var body: some View {
        let stroke = color, grid = MosColor.secondary.opacity(0.25)
        Canvas { ctx, size in
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: size.height / 2)); zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            ctx.stroke(zero, with: .color(grid), lineWidth: 1)
            guard values.count > 1 else { return }
            let lo = range?.lowerBound ?? values.min() ?? 0, hi = range?.upperBound ?? values.max() ?? 1
            let span = max(hi - lo, 1e-9)
            var p = Path()
            for (i, v) in values.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(values.count - 1)
                let y = size.height * CGFloat(1 - (min(max(v, lo), hi) - lo) / span)
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(p, with: .color(stroke), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Input field in the style of the app.
struct Field: View {
    var title: String
    @Binding var text: String
    var lines = 1
    var keyboard = UIKeyboardType.default
    init(_ title: String, text: Binding<String>, lines: Int = 1, keyboard: UIKeyboardType = .default) {
        self.title = title; _text = text; self.lines = lines; self.keyboard = keyboard
    }
    var body: some View {
        TextField(title, text: $text, axis: lines > 1 ? .vertical : .horizontal)
            .lineLimit(lines > 1 ? 2...lines : 1...1)
            .keyboardType(keyboard)
            .font(MosFont.of(17))
            .foregroundStyle(MosColor.text)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityLabel(title)
    }
}

struct Stat: Identifiable { var id: String { title }; var title: String; var value: String; init(_ t: String, _ v: String) { title = t; value = v } }

struct StatGrid: View {
    var stats: [Stat]
    var size: CGFloat = 24
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 14) {
            ForEach(stats) { Value(title: $0.title, value: $0.value, size: size) }
        }
    }
}

/// System share sheet for a file that is written only when the user asks for it.
struct ExportButton: View {
    var title: String
    var make: () throws -> URL
    @State private var file: URL?
    @State private var error: String?
    init(_ title: String, make: @escaping () throws -> URL) { self.title = title; self.make = make }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let file {
                ShareLink(item: file) { Label("\(file.lastPathComponent) teilen", systemImage: "square.and.arrow.up") }
                    .buttonStyle(SmallButtonStyle(filled: true))
            } else {
                Button { do { file = try make() } catch { self.error = error.localizedDescription } } label: {
                    Label(title, systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SmallButtonStyle())
            }
            if let error { ErrorNote(text: error) }
        }
    }
}

enum Haptic {
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    @MainActor static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

extension Show {
    static func date(_ d: Date) -> String { d.formatted(.dateTime.day().month().year().locale(Locale(identifier: "de_DE"))) }
    static func due(_ d: Date, minutes: Int? = nil) -> String {
        let c = Calendar.current
        let base = c.isDateInToday(d) ? "Heute" : c.isDateInTomorrow(d) ? "Morgen" : c.isDateInYesterday(d) ? "Gestern"
            : d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
        return minutes.map { base + " " + minuteText($0) } ?? base
    }
    static func minuteText(_ m: Int) -> String { String(format: "%d:%02d", m / 60, m % 60) }
    static func metres(_ m: Double) -> String { m < 1000 ? "\(int(m)) m" : km(m) }
    static func ago(_ d: Date) -> String { RelativeDateTimeFormatter.german.localizedString(for: d, relativeTo: Date()) }
}

extension RelativeDateTimeFormatter {
    static let german: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "de_DE")
        return f
    }()
}
