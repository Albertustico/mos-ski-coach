import MosFusion
import SwiftUI

/// Appears after STOP in the phone mode: what was saved and whether the sensors of the iPhone delivered anything.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    let report: AppModel.Report

    var body: some View {
        Screen(title: report.runs == 0 ? "Keine Abfahrt erkannt" : "Gespeichert") {
            if report.runs == 0 {
                Card {
                    Text("Eine Abfahrt zählt erst, wenn du bergab fährst und schneller als etwa 9 km/h bist. Im Stehen, beim Gehen oder zuhause speichert die App von selbst nichts.")
                        .font(MosFont.of(16))
                }
            } else {
                Card {
                    HStack {
                        Value(title: report.runs == 1 ? "Lauf" : "Läufe", value: "\(report.runs)", size: 34, color: MosColor.iceBlue)
                        Value(title: "Turns", value: "\(report.turns)", size: 34)
                    }
                    HStack {
                        Value(title: "Höhenmeter", value: Show.int(report.descent))
                        Value(title: "Top", value: Show.speed(report.topSpeed))
                    }
                }
            }
            checks
            if report.runs == 0 && report.whole != nil {
                Button("Trotzdem speichern") { model.saveWhole() }.buttonStyle(BigButtonStyle(filled: true))
                Button("Verwerfen", role: .destructive) { model.report = nil }.buttonStyle(BigButtonStyle())
            } else {
                Button("Fertig") { model.report = nil }.buttonStyle(BigButtonStyle(filled: true))
            }
        }
        .padding(.top, 16)
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        .interactiveDismissDisabled(report.runs == 0 && report.whole != nil)
    }

    private var checks: some View {
        let c = report.check
        return Card {
            Text("Sensoren des iPhones").font(MosFont.of(18, .semibold))
            row("Aufgezeichnet", Show.time(c.seconds), c.seconds > 0)
            row("Bewegungssensor", c.samples > 0 ? "\(c.samples) Messwerte" : "keine Daten", c.samples > 0)
            row("Drehungen links/rechts", "\(c.swings)", c.swings > 0)
            row("Standort", c.accuracy.map { "auf \(Show.int($0)) m genau" } ?? "nicht empfangen", (c.accuracy ?? 1000) < 50)
            row("Barometer", c.barometer ? "misst" : "keine Daten", c.barometer)
            if let h = hint(c) { Text(h).font(MosFont.of(14)).foregroundStyle(MosColor.warning) }
            Text("Drehungen zählen auch im Stehen. Schwünge zählen erst mit Tempo.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
        }
    }

    private func hint(_ c: PhoneCheck) -> String? {
        if !c.barometer { return "Ohne Barometer erkennt die App keine Abfahrt. Einstellungen → Datenschutz → Bewegung und Fitness → Mo's einschalten." }
        guard let a = c.accuracy else { return "Ohne Standort erkennt die App keine Abfahrt. Einstellungen → Datenschutz → Ortungsdienste → Mo's." }
        if a >= 50 { return "Der Standort ist zu ungenau. Drinnen ist das normal. Draußen hilft „Genauer Standort“ in den Einstellungen." }
        return nil
    }

    private func row(_ title: String, _ value: String, _ ok: Bool) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(ok ? MosColor.iceBlue : MosColor.warning)
            Text(title).font(MosFont.of(15))
            Spacer()
            Text(value).font(MosFont.number(15))
        }
        .accessibilityElement(children: .combine)
    }
}
