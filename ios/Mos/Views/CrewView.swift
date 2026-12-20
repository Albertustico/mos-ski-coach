import MosCoachCore
import SwiftUI
import UniformTypeIdentifiers

/// Local ranking. Friends exchange a small JSON file over AirDrop, there is no server.
struct CrewView: View {
    enum Board: String, CaseIterable { case msi = "Ski:IQ", edges = "KANTEN", moguls = "BUCKEL" }
    @Environment(AppModel.self) private var model
    @State private var board = Board.msi
    @State private var importing = false
    @State private var file: URL?
    @State private var message: String?

    private func score(_ e: CrewEntry) -> Int {
        switch board {
        case .msi: return e.msi
        case .edges: return e.edge
        case .moguls: return e.moguls
        }
    }

    private func scoreText(_ e: CrewEntry) -> String {
        let s = score(e)
        return s == 0 ? "–" : board == .edges ? "\(s)°" : "\(s)"
    }

    var body: some View {
        @Bindable var model = model
        Screen(title: "Crew") {
            Text("Alte Austauschdateien können noch den früheren Index enthalten. Für vergleichbare Werte ab Version 2.5 neu teilen.").font(.footnote)
            HStack(spacing: 8) {
                ForEach(Board.allCases, id: \.self) { b in
                    Button(b.rawValue) { board = b }.buttonStyle(BigButtonStyle(filled: board == b))
                }
            }
            ranking
            Card {
                Text("Dein Name").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                TextField("Name", text: $model.userName)
                    .font(MosFont.of(20, .semibold))
                    .frame(minHeight: 64)
                    .onSubmit { refresh() }
            }
            if let file {
                ShareLink(item: file) { Text("Meine Werte per AirDrop teilen") }.buttonStyle(BigButtonStyle(filled: true))
            }
            Button("Werte von Freunden importieren") { importing = true }.buttonStyle(BigButtonStyle())
            if let message { Text(message).font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
        }
        .onAppear { refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                try model.importCrew(result.get())
                message = "Import fertig."
            } catch {
                message = "Diese Datei enthält keine Crew-Werte."
            }
        }
    }

    private var ranking: some View {
        let sorted = model.crew.sorted { score($0) > score($1) }
        return Card {
            ForEach(sorted) { e in
                row(e, place: (sorted.firstIndex(of: e) ?? 0) + 1)
            }
        }
    }

    private func row(_ e: CrewEntry, place: Int) -> some View {
        HStack {
            Text("\(place)").font(MosFont.number(20)).foregroundStyle(MosColor.secondary).frame(width: 34)
            Text(e.name).font(MosFont.of(18, model.isMe(e) ? .bold : .regular))
            Spacer()
            Text(scoreText(e)).font(MosFont.number(26)).foregroundStyle(MosColor.text)
            if !model.isMe(e) {
                Button { model.removeFromCrew(e) } label: { Image(systemName: "xmark").frame(width: 64, height: 64) }
                    .foregroundStyle(MosColor.secondary)
                    .accessibilityLabel("\(e.name) entfernen")
            }
        }
        .frame(minHeight: 64)
    }

    private func refresh() {
        model.updateCrew()
        file = model.crewFile()
    }
}
