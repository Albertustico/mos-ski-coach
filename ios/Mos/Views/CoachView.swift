import MosCoachCore
import MosStore
import SwiftData
import SwiftUI

/// Rule-based chat about the own runs. Works offline, no language model.
struct CoachView: View {
    struct Message: Identifiable { let id = UUID(); var mine: Bool; var text: String }
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start) private var runs: [Run]
    @State private var messages = [Message(mine: false, text: "Servus. Frag mich etwas zu deinem Skitag.")]
    @State private var input = ""

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Text("Coach").font(MosFont.of(34, .bold)).frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(messages) { m in bubble(m).id(m.id) }
                    }
                    .padding(.horizontal, 16)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { reader.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(CoachChat.suggestions, id: \.self) { s in
                        Button(s) { ask(s) }.buttonStyle(BigButtonStyle()).fixedSize()
                    }
                }
                .padding(.horizontal, 16)
            }
            inputRow
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
    }

    private var inputRow: some View {
        HStack {
            TextField("Deine Frage", text: $input)
                .font(MosFont.of(18))
                .padding(.horizontal, 16)
                .frame(minHeight: 64)
                .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onSubmit { ask(input) }
            Button { ask(input) } label: {
                Image(systemName: "arrow.up").font(.system(size: 24, weight: .bold))
                    .foregroundStyle(MosColor.background)
                    .frame(width: 64, height: 64)
                    .background(MosColor.iceBlue, in: Circle())
            }
            .accessibilityLabel("Senden")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func bubble(_ m: Message) -> some View {
        Text(m.text)
            .font(MosFont.of(17))
            .foregroundStyle(m.mine ? MosColor.background : MosColor.text)
            .padding(14)
            .background(m.mine ? MosColor.iceBlue : MosColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
    }

    private func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        input = ""
        messages.append(Message(mine: true, text: q))
        let today = runs.filter { Calendar.current.isDateInToday($0.start) }.map(\.summary)
        messages.append(Message(mine: false, text: CoachChat.answer(q, runs: today, memory: model.memory)))
    }
}
