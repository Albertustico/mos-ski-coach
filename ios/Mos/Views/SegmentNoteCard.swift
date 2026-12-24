import MosCoachCore
import SwiftUI

/// The rider's own answer for this segment, next to the estimate. It changes no score and nothing the coach learns.
struct SegmentNoteCard: View {
    @Environment(AppModel.self) private var model
    let run: RunMark
    let range: SegmentNote.Range
    @State private var failed = false

    var body: some View {
        let note = model.dayBook.segmentNote(of: run, range: range) ?? SegmentNote(range: range)
        VStack(alignment: .leading, spacing: 10) {
            Caps("Your view of this segment", size: 10)
            row("Snow", note.snowTitle, SkiDayNote.Snow.allCases.map { ($0.rawValue, $0.title) }) { value in
                var next = note; next.snow = value; save(next)
            }
            row("Style", note.styleTitle, Discipline.allCases.map { ($0.rawValue, $0.rawValue) }) { value in
                var next = note; next.style = value; save(next)
            }
            Text("Your note only. The estimate and the score stay as they are.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            if failed { Text("Not saved.").font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20).instrumentCard()
    }

    private func save(_ note: SegmentNote) { failed = !model.saveSegmentNote(note, of: run) }

    private func row(_ title: String, _ value: String?, _ choices: [(String, String)], _ set: @escaping (String?) -> Void) -> some View {
        Menu {
            ForEach(choices, id: \.0) { choice in Button(choice.1) { set(choice.0) } }
            Button("Not sure") { set(SegmentNote.unsure) }
            if value != nil { Button("Remove", role: .destructive) { set(nil) } }
        } label: {
            HStack {
                Text(title).font(MosFont.of(14))
                Spacer()
                Text(value ?? "Add").font(MosFont.of(14, .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("\(title): \(value ?? "not set")")
    }
}
