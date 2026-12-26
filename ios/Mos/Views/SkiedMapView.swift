import MosCoachCore
import MosMap
import MosMapCore
import MosStore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// All recorded tracks and the imported ones on one map.
struct SkiedMapPage: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start) private var runs: [Run]
    @State private var lines: [[PisteDirectory.Place]] = []
    @State private var tracks: [ImportedTrack] = []
    /// Of the recorded runs, so that an imported track does not read them all again.
    @State private var recorded: [[ImportedTrack.Point]] = []
    @State private var loaded = false
    @State private var importing = false
    @State private var message: String?
    @State private var removing: ImportedTrack?

    var body: some View {
        Screen(title: "Where you skied") {
            if !lines.isEmpty {
                MosMapView(styleVersion: model.maps.version).dayStyle(true).history(lines).frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(alignment: .bottomLeading) { MapCredit() }
                Text("Every recorded GPS track. Darker lines were recorded more than once.")
                    .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            } else if loaded {
                Card { Text("No track yet. Ski a run with GPS or import a GPX file.").font(MosFont.of(15)) }
            }
            Button("Import a GPX file") { importing = true }.buttonStyle(BigButtonStyle())
            if let message { Text(message).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            if !tracks.isEmpty {
                Card {
                    Text("Imported tracks").font(MosFont.of(18, .bold))
                    Text("Only drawn on this map. They count for no score, total, record or Health entry.")
                        .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                    ForEach(tracks) { track in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.name).font(MosFont.of(15, .medium))
                                if let date = track.date { Text(Show.shortDay(date)).font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
                            }
                            Spacer()
                            Button { removing = track } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                                .accessibilityLabel("Remove \(track.name)")
                        }
                    }
                }
            }
        }
        .background(MosColor.background)
        .pageTitle("")
        .task(id: RunKey.of(runs)) {
            let counted = runs.filter { $0.summary.countsInTotals }
            guard let read = await RunDigests.map(counted, turns: false, { SkiedLines.of($0.track) }) else { return }
            recorded = counted.flatMap { read[$0.persistentModelID] ?? [] }
            await load()
            loaded = true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
            add(result)
        }
        .confirmationDialog("Remove the imported track \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let removing {
                    do { try ImportedTracks.app.remove(removing.id); message = nil } catch { message = "The track could not be removed." }
                    Task { await load() }
                }
                removing = nil
            }
        }
    }

    /// A season of tracks takes a moment to unpack, so that happens beside the screen.
    private func load() async {
        tracks = ImportedTracks.app.all()
        let all = recorded + tracks.flatMap(\.segments)
        lines = await Task.detached { SkiedLines.thinned(all).map { $0.map { PisteDirectory.Place(lat: $0.lat, lon: $0.lon) } } }.value
    }

    private func add(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > GPXImport.mostBytes { throw GPXImport.Refusal.tooLarge }
            let track = try GPXImport.read(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            try ImportedTracks.app.add(track)
            message = "Imported \(track.name)."
            Task { await load() }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct WhatsNewPage: View {
    @AppStorage("whatsNewSeen") private var seen = 0

    var body: some View {
        Screen(title: "What's new") {
            ForEach(WhatsNew.entries, id: \.number) { entry in
                Card {
                    Text(entry.title).font(MosFont.of(18, .bold))
                    ForEach(entry.lines, id: \.self) { Text($0).font(MosFont.of(14)) }
                }
            }
        }
        .background(MosColor.background)
        .pageTitle("")
        .onAppear { seen = WhatsNew.newest }
    }
}
