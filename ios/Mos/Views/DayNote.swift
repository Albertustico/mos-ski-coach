import MosCoachCore
import SwiftUI

/// What the rider wrote down about a ski day. It never changes a measured value.
struct DayNoteCard: View {
    @Environment(AppModel.self) private var model
    let date: Date
    @State private var editing = false

    var body: some View {
        let note = model.dayNote(on: date)
        Button { editing = true } label: {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Caps("Your notes", size: 12, color: MosColor.text)
                    Spacer()
                    Image(systemName: note.isEmpty ? "plus" : "pencil").font(.system(size: 15, weight: .medium))
                }
                if note.isEmpty {
                    Text("Add a note, your equipment and the snow.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                } else {
                    if !note.text.isEmpty { Text(note.text).font(MosFont.of(14)).multilineTextAlignment(.leading) }
                    row("Skis", note.skis)
                    row("Boots", note.boots)
                    row("Snow, as you saw it", SkiDayNote.Snow.allCases.filter { note.snow.contains($0) }.map(\.title).joined(separator: ", "))
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22).contentShape(Rectangle()).instrumentCard()
        }
        .buttonStyle(.plain).accessibilityHint("Opens your notes")
        .sheet(isPresented: $editing) { DayNoteEditor(date: date) }
    }

    @ViewBuilder private func row(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(MosColor.secondary)
                Spacer(minLength: 12)
                Text(text).multilineTextAlignment(.trailing)
            }.font(MosFont.of(14))
        }
    }
}

struct DayNoteEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let date: Date
    @State private var note = SkiDayNote()
    @State private var saved = SkiDayNote()
    @State private var loaded = false
    @State private var failed = false
    @State private var discard = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 11) {
                        Caps("Note", size: 12, color: MosColor.text)
                        TextField("How was the day?", text: $note.text, axis: .vertical).lineLimit(4...12).font(MosFont.of(15))
                    }.padding(22).instrumentCard()
                    VStack(alignment: .leading, spacing: 11) {
                        Caps("Equipment", size: 12, color: MosColor.text)
                        TextField("Skis", text: $note.skis).font(MosFont.of(15)).frame(minHeight: 44)
                        Rectangle().fill(MosColor.line).frame(height: 1)
                        TextField("Boots", text: $note.boots).font(MosFont.of(15)).frame(minHeight: 44)
                        if note.skis.isEmpty, note.boots.isEmpty, let last = model.dayBook.lastEquipment(before: date) {
                            Button {
                                note.skis = last.skis
                                note.boots = last.boots
                            } label: {
                                Label("Same as last time: " + [last.skis, last.boots].filter { !$0.isEmpty }.joined(separator: ", "), systemImage: "arrow.uturn.left")
                                    .font(MosFont.of(13, .medium)).foregroundStyle(MosColor.iceBlue).multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                            }
                        }
                    }.padding(22).instrumentCard()
                    VStack(alignment: .leading, spacing: 14) {
                        Caps("Snow", size: 12, color: MosColor.text)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 9)], spacing: 9) {
                            ForEach(SkiDayNote.Snow.allCases, id: \.self) { chip($0) }
                        }
                        Text("Your own impression. The estimate of the sensors stays as it is.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22).instrumentCard()
                }
                .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(MosColor.background).foregroundStyle(MosColor.text).buttonStyle(.plain)
            .navigationTitle(Show.shortDay(date)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if note == saved { dismiss() } else { discard = true } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if model.saveDayNote(note, on: date) { dismiss() } else { failed = true } }.disabled(note == saved)
                }
            }
        }
        .interactiveDismissDisabled(note != saved)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            saved = model.dayNote(on: date)
            note = saved
            #if DEBUG
            if UserDefaults.standard.string(forKey: "review") == "69" { note.text = "Test note"; note.skis = "Test skis"; note.snow = [.groomed, .slush] }
            #endif
        }
        .confirmationDialog("Discard your changes?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("The note could not be saved. Nothing was changed.", isPresented: $failed) { Button("OK") {} }
    }

    private func chip(_ snow: SkiDayNote.Snow) -> some View {
        let on = note.snow.contains(snow)
        return Button { if on { note.snow.remove(snow) } else { note.snow.insert(snow) } } label: {
            Text(snow.title).font(MosFont.of(13, .medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? Color.white : MosColor.text)
                .frame(maxWidth: .infinity, minHeight: 44).background(on ? MosColor.navy : MosColor.tile, in: Capsule()).contentShape(Capsule())
        }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Shown while the rider has paused the recording by hand.
struct PauseNotice: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "pause.fill").font(.system(size: 22))
            VStack(alignment: .leading, spacing: 3) {
                Text("Recording paused").font(MosFont.of(16, .semibold))
                Text("Nothing is recorded and the coach is silent.").font(MosFont.of(13))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).padding(.horizontal, 20).frame(minHeight: 72)
        .background(MosColor.navy, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
