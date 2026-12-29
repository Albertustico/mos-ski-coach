import MosFusion
import MosStore
import SwiftUI

extension RunSummary {
    /// The rider was asked about this run, or still has to be.
    var hasQuestion: Bool { phone?.isLift != true && dayUnknown != true && (needsConfirmation || confirmed != nil) }
    /// Label for a run that is not part of the totals.
    var openLabel: String? { phone?.isLift == true ? "Lift" : countsInTotals ? nil : dayUnknown == true ? "Day unknown" : confirmed == false ? "Not counted" : "Unconfirmed" }
}

extension Collection where Element == Run {
    /// Runs that belong in totals, records and season values.
    var counted: [Run] { filter { $0.summary.countsInTotals } }

    /// "3 runs, 1 unconfirmed"
    var countText: String {
        let summaries = map(\.summary)
        let sure = summaries.filter(\.countsInTotals).count, open = summaries.filter(\.needsConfirmation).count
        let text = "\(sure) \(sure == 1 ? "run" : "runs")"
        return open == 0 ? text : sure == 0 ? "\(open) unconfirmed" : text + ", \(open) unconfirmed"
    }
}

/// Without detected turns the way down may have been a gondola or a bus, so the rider decides. The answer can be changed later.
struct RunDecision: View {
    @Environment(AppModel.self) private var model
    let run: Run
    @State private var failed = false

    var body: some View {
        if let kind = run.sectionKind {
            Text("Timeline · \(kind.rawValue) · Undo in Timeline and export")
                .font(MosFont.of(14,.medium)).padding(16).instrumentCard(26)
        } else { question }
    }

    private var question: some View {
        let answer = run.summary.confirmed, damaged = run.summary.damaged == true
        VStack(alignment: .leading, spacing: 13) {
            Label(title(answer), systemImage: answer == nil ? "questionmark.circle" : answer == true ? "checkmark.circle" : "minus.circle")
                .font(MosFont.of(15, .medium))
            Text(answer == nil && damaged
                 ? "The saved summary of this run is damaged, and an earlier answer may be lost. It stays out of totals, records and trophies until you decide. What was recorded is kept."
                 : answer == nil
                 ? "No turns were detected, so this may have been a gondola or a bus. It stays out of totals, records and trophies until you decide."
                 : "You can change this at any time, or tap your answer again to take it back. The recording is kept either way.")
                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            HStack(spacing: 10) {
                choice("Count as ski run", true, answer)
                choice("Don't count", false, answer)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18).instrumentCard(26)
        .alert("Your answer could not be saved. Nothing was changed.", isPresented: $failed) { Button("OK") {} }
    }

    private func title(_ answer: Bool?) -> String {
        answer == nil ? "Was this a ski run?" : answer == true ? "Counted as a ski run" : "Not counted"
    }

    private func choice(_ text: String, _ value: Bool, _ answer: Bool?) -> some View {
        let on = answer == value
        return Button {
            // a second tap takes the answer back
            if model.setConfirmed(on ? nil : value, for: run) {
                if let session = run.session { HealthExport.decided(session, counts: run.summary.countsInTotals) }
            } else { failed = true }
        } label: {
            Text(text).font(MosFont.of(14, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? .white : MosColor.text)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 46)
                .background(on ? MosColor.navy : MosColor.tile, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).disabled(model.isTransferring)
    }
}
