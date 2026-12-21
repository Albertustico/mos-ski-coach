import MosCoachCore
import MosFusion
import MosStore
import MosVideo
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Choose a video, adjust the time, render the HUD, save to Photos.
struct VideoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let run: Run
    let track: [TrackPoint]
    @State private var fromFiles = false
    @State private var picking = false
    @State private var video: URL?
    @State private var recorded: Date?
    @State private var offset = 0.0
    @State private var progress: Double?
    @State private var message: String?

    var body: some View {
        Screen(title: "Video-Overlay") {
            Card {
                Text("Wähle ein Video, das während Lauf \(run.number) aufgenommen wurde. Die Aufnahmezeit bestimmt, welche Messwerte zu sehen sind.")
                    .font(MosFont.of(16))
                Button("AirDrop · Dateien") { fromFiles = true }.buttonStyle(BigButtonStyle())
                Button(video == nil ? "Video wählen" : "Anderes Video wählen") { picking = true }.buttonStyle(BigButtonStyle())
                if video != nil {
                    Text(recordedText).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                }
            }
            Card {
                Text("Versatz: \(Show.decimal(offset)) s").font(MosFont.number(20))
                Slider(value: $offset, in: -5...5, step: 0.1).frame(minHeight: 64)
            }
            if let progress {
                Card {
                    Text("Rendern: \(Show.int(progress * 100)) %").font(MosFont.number(18))
                    ProgressView(value: progress)
                }
            }
            if let message { Text(message).font(MosFont.of(16, .medium)) }
            Button("Erstellen und in Fotos sichern") { Task { await export() } }
                .buttonStyle(BigButtonStyle(filled: true))
                .disabled(video == nil || progress != nil)
            Button("Schließen") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16)
        .background(MosColor.background)
        .interactiveDismissDisabled(progress != nil)
        .fileImporter(isPresented:$fromFiles,allowedContentTypes:[.movie]) { result in
            do {
                let source = try result.get()
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension)
                try FileManager.default.copyItem(at:source,to:url)
                picked(url,nil)
            } catch { message = error.localizedDescription }
        }
        .sheet(isPresented: $picking) {
            VideoPicker { url, date in picked(url, date) }
        }
    }

    private var recordedText: String {
        guard let r = recorded else { return "Keine Aufnahmezeit im Video. Es beginnt dann am Anfang des Laufs." }
        return "Aufnahme: \(Show.day(r)), \(Show.clock(r)) Uhr"
    }

    private func picked(_ url: URL?, _ date: Date?) {
        picking = false
        guard let url else { return }
        video = url
        Task {
            let own = await VideoOverlay.creationDate(of: url)
            recorded = own ?? date
        }
    }

    private func export() async {
        guard let video, let first = track.first else { return }
        message = nil
        progress = 0
        let summary = run.summary
        let focus = summary.phone == nil ? model.focus : .rhythm
        var data = HUDData(track: track, turnEnds: run.turns.map { $0.start + $0.duration }.sorted(), t0: summary.start,
                           start: run.start, msi: summary.quality?.iq, focus: focus.title,
                           focusProgress: share(focus, summary.sub))
        let turns = run.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self,from:$0.metricsData) }.sorted { $0.start < $1.start }
        if turns.contains(where:{ $0.quality != nil }) {
            var i = 0
            data.scores = track.map { p -> Int? in
                while i < turns.count && turns[i].end < p.t { i += 1 }
                guard i < turns.count, turns[i].start <= p.t else { return nil }
                return turns[i].quality?.iq
            }
        }
        do {
            // without a recording time the video starts with the first track point
            let date = recorded ?? run.start.addingTimeInterval(first.t - data.t0)
            let out = try await VideoOverlay.render(video: video, recorded: date, offset: offset, data: data) { p in progress = p }
            defer { try? FileManager.default.removeItem(at: out) }
            try await VideoOverlay.saveToPhotos(out)
            message = "Fertig. Das Video liegt in Fotos."
        } catch {
            message = error.localizedDescription
        }
        progress = nil
    }

    private func share(_ f: Focus, _ s: SkiIndex.SubScores) -> Double {
        switch f {
        case .edges: return (s.edge + s.early) / 200
        case .balance: return s.balance / 100
        case .parallel: return (s.parallel + s.similarity) / 200
        case .rhythm: return s.rhythm / 100
        }
    }
}

struct VideoPicker: UIViewControllerRepresentable {
    let done: @MainActor (URL?, Date?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration(photoLibrary: .shared())
        c.filter = .videos
        c.selectionLimit = 1
        let v = PHPickerViewController(configuration: c)
        v.delegate = context.coordinator
        return v
    }

    func updateUIViewController(_ v: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let done: @MainActor (URL?, Date?) -> Void
        init(_ done: @escaping @MainActor (URL?, Date?) -> Void) { self.done = done }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let done = self.done
            guard let r = results.first else {
                Task { @MainActor in done(nil, nil) }
                return
            }
            let id = r.assetIdentifier
            r.itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                // the file is only valid inside of this block
                var copy: URL?
                if let url {
                    let target = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
                    if (try? FileManager.default.copyItem(at: url, to: target)) != nil { copy = target }
                }
                // second source for the recording time, only if the photo library may be read
                var date: Date?
                let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                if let id, status == .authorized || status == .limited {
                    date = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
                }
                let file = copy, taken = date
                Task { @MainActor in done(file, taken) }
            }
        }
    }
}
