import MosCoachCore
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// Rule-based chat about the own runs. Works offline, no language model.
struct CoachView: View {
    struct Message: Identifiable { let id = UUID(); var mine: Bool; var text: String }
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start) private var runs: [Run]
    @State private var messages = [Message(mine: false, text: "Ask me something about your ski day.")]
    @State private var input = ""
    /// Answers that were asked for before the scores were hidden belong to an earlier one and are not shown any more.
    @State private var chat = UUID()

    var body: some View {
        VStack(spacing: 10) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Text("Ask the coach").font(MosFont.of(28, .semibold)).frame(maxWidth: .infinity, alignment: .leading)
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
                    ForEach(CoachChat.suggestions + [PisteQuestion.suggestion], id: \.self) { s in
                        Button(s) { ask(s) }.buttonStyle(BigButtonStyle()).fixedSize()
                    }
                }
                .padding(.horizontal, 16)
            }
            inputRow
        }
        .background(MosColor.background)
        .foregroundStyle(MosColor.text)
        #if DEBUG
        .task {
            // no runs of the review data are from today, so both questions look further back
            guard UserDefaults.standard.string(forKey: "review") == "91", messages.count == 1 else { return }
            ask("What's my focus?")
            ask(PisteQuestion.suggestion)
        }
        #endif
        // earlier answers may name a score
        .onChange(of: model.hidesScores) { _, hides in if hides { chat = UUID(); messages = [Message(mine: false, text: ScoreCurtain.answer)] } }
    }

    private var inputRow: some View {
        HStack {
            TextField("Your question", text: $input)
                .font(MosFont.of(18))
                .padding(.horizontal, 16)
                .frame(minHeight: 64)
                .background(MosColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onSubmit { ask(input) }
            Button { ask(input) } label: {
                Image(systemName: "arrow.up").font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(MosColor.iceBlue, in: Circle())
            }
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func bubble(_ m: Message) -> some View {
        Text(m.text)
            .font(MosFont.of(17))
            .foregroundStyle(m.mine ? Color.white : MosColor.text)
            .padding(14)
            .background(m.mine ? MosColor.iceBlue : MosColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
    }

    private func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        input = ""
        messages.append(Message(mine: true, text: q))
        if let piste = PisteQuestion.parse(q) {
            if model.hidesScores { messages.append(Message(mine: false, text: ScoreCurtain.answer)); return }
            let asked = chat
            Task {
                let text = await PisteRuns.answer(piste, q, runs: piste == .live ? [] : runs, model: model)
                guard asked == chat, !model.hidesScores else { return }
                messages.append(Message(mine: false, text: text))
            }
            return
        }
        let today = runs.filter { Calendar.current.isDateInToday($0.shownStart) }.map(\.summary)       // the answer itself leaves out what does not count
        messages.append(Message(mine: false, text: CoachChat.answer(q, runs: today, memory: model.memory, hidingScore: model.hidesScores)))
    }
}
