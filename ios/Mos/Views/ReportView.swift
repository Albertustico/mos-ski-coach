import MosFusion
import SwiftUI

/// Appears after STOP in the phone mode: what was saved and whether the sensors of the iPhone delivered anything.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    let report: AppModel.Report
    @State private var day: RouteSheet?

    var body: some View {
        Screen(title: report.runs == 0 && report.lifts == 0 ? "No descent detected" : report.secured ? "Secured" : "Saved") {
            if report.lifts > 0 {
                Label("\(report.lifts) lift rides · separate from ski totals", systemImage: "cablecar")
                    .font(MosFont.of(16,.medium)).padding(16).instrumentCard(26)
            }
            if report.runs == 0 && report.lifts == 0 {
                Card {
                    Text("A run counts once you ski downhill faster than about 9 km/h. Standing, walking or testing at home saves nothing.")
                        .font(MosFont.of(16))
                }
            } else {
                Button { if !report.secured { day = RouteSheet(route: .day(Calendar.current.startOfDay(for: report.start))) } } label: { Card {
                    HStack {
                        Value(title: report.runs == 1 ? "Run" : "Runs", value: "\(report.runs)", size: 34, color: MosColor.text)
                        Value(title: "Turns", value: Show.turns(report.turns), size: 34)
                    }
                    HStack {
                        Value(title: "Vertical", value: Show.height(report.descent))
                        Value(title: "Top speed", value: Show.topSpeed(report.topSpeed))
                    }
                    if report.secured {
                        Text("Only in the backup for now. Alto adds them to your runs as soon as the database opens again.")
                            .font(MosFont.of(14)).foregroundStyle(MosColor.warning).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack { Text("Open the day").font(MosFont.of(15, .medium)); Spacer(); Image(systemName: "chevron.right") }.frame(minHeight: 44)
                    }
                } }.buttonStyle(.plain).allowsHitTesting(!report.secured)
            }
            checks
            // the current value, because a failed save adds the reason while the sheet is open
            if let failure = (model.report ?? report).failure { Text(failure).font(MosFont.of(14)).foregroundStyle(MosColor.warning) }
            if report.isOpen {
                Button("Save anyway") { model.saveWhole() }.buttonStyle(BigButtonStyle(filled: true))
                Button("Discard", role: .destructive) { model.report = nil }.buttonStyle(BigButtonStyle())
            } else {
                Button("Done") { model.report = nil }.buttonStyle(BigButtonStyle(filled: true))
            }
        }
        .padding(.top, 16)
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        .sheet(item: $day) { RouteSheetView(route: $0.route) }
        .interactiveDismissDisabled(report.isOpen)
    }

    private var checks: some View {
        let c = report.check
        return Card {
            Text("iPhone sensors").font(MosFont.of(18, .semibold))
            row("Recorded", Show.time(c.seconds), c.seconds > 0)
            row("Motion sensor", c.samples > 0 ? "\(c.samples) samples" : "no data", c.samples > 0)
            row("Rotations left/right", "\(c.swings)", c.swings > 0)
            row("Location", c.accuracy.map { "within \(Show.int($0)) m" } ?? "not received", (c.accuracy ?? 1000) < 50)
            row("Barometer", c.barometer ? "working" : "no data", c.barometer)
            if let h = hint(c) { Text(h).font(MosFont.of(14)).foregroundStyle(MosColor.warning) }
            Text("Rotations also count while standing. Turns need speed.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
    }

    private func hint(_ c: PhoneCheck) -> String? {
        if !c.barometer { return "Without the barometer Alto takes the height from GPS, which is less exact. Turn Alto on in Settings, Privacy, Motion & Fitness." }
        guard let a = c.accuracy else { return "Without location Alto cannot detect a descent. Turn Alto on in Settings, Privacy, Location Services." }
        if a >= 50 { return "The location is too inaccurate. That is normal indoors. Outside, turn on Precise Location in Settings." }
        return nil
    }

    private func row(_ title: String, _ value: String, _ ok: Bool) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(ok ? MosColor.text : MosColor.warning)
            Text(title).font(MosFont.of(15))
            Spacer()
            Text(value).font(MosFont.number(15))
        }
        .accessibilityElement(children: .combine)
    }
}
