import AVFoundation
import MosCoachCore
import MosFusion
import MosMapCore
import MosStore
import MosVideo
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

final class CoachFilmLayer: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var picture: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct FilmPicture: UIViewRepresentable {
    let player: AVPlayer
    var fills = false
    func makeUIView(context: Context) -> CoachFilmLayer {
        let v = CoachFilmLayer()
        v.picture.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        v.picture.player = player
        return v
    }
    func updateUIView(_ v: CoachFilmLayer, context: Context) {
        v.picture.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        v.picture.player = player
    }
}

/// Choose a video, match it with turns of the run, render the HUD, save to Photos.
struct VideoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let run: Run
    let track: [TrackPoint]
    @State private var fromFiles = false
    @State private var picking = false
    @State private var video: URL?
    @State private var player = AVPlayer()
    @State private var clock: FrameClock?
    @State private var picture = 0
    @State private var recorded: Date?
    @State private var shift = 0.0
    @State private var turns: [TurnMetrics] = []
    @State private var turn = 0
    @State private var anchors: [VideoSync.Anchor] = []
    @State private var runConfirmed = false
    @State private var progress: Double?
    @State private var message: String?
    @State private var full = false
    @State private var shared: SharedFile?
    /// The last finished video. It stays while this screen lives, so that a failed save does not cost another render.
    @State private var rendered: KeptFile<Rendering>?
    /// Everything that goes into the pictures of a finished video.
    private struct Rendering: Equatable {
        var video: URL
        var sync: VideoSync
        var summary: Data       // changes with every new revision of the run
        var turns: [Data]
        var focus: String
    }
    private struct SharedFile: Identifiable { let id = UUID(); let url: URL }

    /// nil as long as nothing says when the video was recorded. It is never assumed to start with the run.
    private var sync: Result<VideoSync, Error>? {
        if !anchors.isEmpty { return Result { try VideoSync(anchors: anchors) } }
        return recorded.map { .success(VideoSync(recorded: $0, start: run.start, t0: run.summary.start, shift: shift)) }
    }
    /// Where the video probably is, to find turns in it. Never enough to show values.
    private var match: VideoSync? { try? sync?.get() }
    private var measured: VideoSync? { VideoSync.measuring(anchors: anchors, runConfirmed: runConfirmed) }
    /// Without angles if the run is not rated.
    private var replay: TrackReplay { TrackReplay(track, rated: run.summary.rated) }

    var body: some View {
        Screen(title: "Video overlay") {
            if video == nil { Card { FilmingGuideText() } }
            Card {
                Text("Choose a video that was filmed during run \(run.number).").font(MosFont.of(16))
                Button(video == nil ? "Choose from Photos" : "Choose another video") { picking = true }.buttonStyle(BigButtonStyle())
                Button("AirDrop · Files") { fromFiles = true }.buttonStyle(BigButtonStyle())
            }
            if video != nil, let clock {
                preview(clock)
                matching(clock)
            } else if video != nil {
                ProgressView("Reading the video")
            }
            if let progress {
                Card {
                    Text("Rendering: \(Show.int(progress * 100)) %").font(MosFont.number(18))
                    ProgressView(value: progress)
                }
            }
            if let message { Text(message).font(MosFont.of(16, .medium)) }
            if let clock {
                Button(measured == nil ? "Watch video" : "Open Video Coach") { show(0, clock); full = true }
                    .buttonStyle(BigButtonStyle(filled: true)).disabled(progress != nil)
            }
            Button("Create and save to Photos") { Task { await export() } }
                .buttonStyle(BigButtonStyle())
                .disabled(clock == nil || clock?.estimated == true || measured == nil || progress != nil)
            if video != nil {
                Text("The video with values has at most 1080p and standard colour, not HDR. Your original is not changed.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            Button("Close") { dismiss() }.buttonStyle(BigButtonStyle()).disabled(progress != nil)
        }
        .padding(.top, 16)
        .background(MosColor.background)
        .interactiveDismissDisabled(progress != nil)
        .keepsScreenOn(while: progress != nil)
        .onAppear { readTurns() }
        .onChange(of: run.summaryData) { _, _ in readTurns() }
        .fullScreenCover(isPresented: $full) {
            if let clock {
                VideoCoach(run: run, turns: turns, clock: clock, player: player, line: ScoreLine(turns: turns, rated: run.summary.rated, sync: measured),
                           sync: measured, progress: progress, message: message) { Task { await export(sharing: true) } }
                    .sheet(item: $shared) { ShareFile(url: $0.url) }
            }
        }
        #if DEBUG
        .task {
            guard video == nil, let film = await ReviewSeed.clip() else { return }
            picked(film, nil)
            for _ in 0..<100 where clock == nil { try? await Task.sleep(for: .milliseconds(100)) }
            // The test film shows no skiing. Its start is set to a turn so that the line has values to draw.
            guard clock != nil, turns.count > 8 else { return }
            var from = turns[4].start, to = turns[8].start
            // 88 shows all scored turns, from the start of the first to the end of the last, so that their score stands beside the video
            if UserDefaults.standard.string(forKey: "review") == "88", case .scored(let range) = ScoreExplanation(run.summary, turns: turns).scope,
               range.upperBound <= turns.count, !range.isEmpty { (from, to) = (turns[range.lowerBound].start, turns[range.upperBound - 1].end) }
            anchors = [VideoSync.Anchor(video: 1, track: from), VideoSync.Anchor(video: 1 + to - from, track: to)]
            runConfirmed = true
            full = true
        }
        #endif
        .fileImporter(isPresented: $fromFiles, allowedContentTypes: [.movie]) { result in
            do {
                let source = try result.get()
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                picked(try ExportFiles.shared.copy(source, stem: "video", kind: .video), nil)
            } catch { message = error.localizedDescription }
        }
        .sheet(isPresented: $picking) {
            VideoPicker { url, date in picked(url, date) }
        }
    }

    // MARK: picture and values

    private func preview(_ clock: FrameClock) -> some View {
        let t = clock.times[picture]
        // the same rule as in the finished video
        let row = measured.flatMap {
            VideoTelemetry(frames: [t], sync: $0, track: replay.points, turnStarts: turns.map(\.start), turnEnds: turns.map(\.end)).rows.first
        }
        let edges = row?.edges
        return Card {
            // A player shows its picture in one layer only.
            Group { if full { Color.black } else { FilmPicture(player: player) } }.frame(height: 260).background(.black).clipShape(RoundedRectangle(cornerRadius: 16))
            HStack {
                Button { show(picture - 1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(BigButtonStyle()).frame(width: 64).accessibilityLabel("Previous picture")
                Slider(value: Binding(get: { Double(picture) }, set: { show(Int($0.rounded())) }), in: 0...Double(max(clock.times.count - 1, 1)))
                    .accessibilityLabel("Position in the video").accessibilityValue("\(Show.decimal(t)) seconds")
                Button { show(picture + 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(BigButtonStyle()).frame(width: 64).accessibilityLabel("Next picture")
            }
            HStack {
                Value(title: "Video", value: String(format: "%.2f s", t), size: 18)
                Value(title: "km/h", value: row?.point?.knownSpeed.map { Show.int($0 * 3.6) } ?? "--", size: 18)
                if run.summary.phone == nil {
                    Value(title: "Left", value: edges?.left.map { Show.int($0) + "°" } ?? "--", size: 18)
                    Value(title: "Right", value: edges?.right.map { Show.int($0) + "°" } ?? "--", size: 18)
                }
            }
            if clock.estimated {
                Text("The picture times of this file could not be read. They are estimated, so you can watch but no video with values is made.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if let measured, !measured.covers(t) {
                Text("No values here. They show only between your first and last marked turn.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if run.summary.rated, let row, row.point != nil, !row.oneTurn {
                Text("This picture may belong to two turns, so it gets no angles.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if run.summary.phone == nil, !run.summary.rated {
                Text("This run has no reliable boot data or a gap in it. The video gets no angles and no score.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
        }
    }

    /// A mark names a turn of this revision of the run. Where the turns have changed, it and the confirmation are void.
    private func readTurns() {
        turns = run.turns.compactMap { try? JSONDecoder().decode(TurnMetrics.self, from: $0.metricsData) }.sorted { $0.start < $1.start }
        turn = min(turn, max(turns.count - 1, 0))
        let kept = anchors.filter { a in turns.contains { $0.start == a.track } }
        if kept.count != anchors.count { anchors = kept; runConfirmed = false }
    }

    private func show(_ i: Int) {
        guard let clock else { return }
        show(i, clock)
    }
    private func show(_ i: Int, _ clock: FrameClock) {
        picture = min(max(i, 0), clock.times.count - 1)
        player.seek(to: CMTime(seconds: clock.middle(of: picture), preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: matching

    private func matching(_ clock: FrameClock) -> some View {
        Card {
            Text("Match video and run").font(MosFont.of(18, .semibold))
            Text(status).font(MosFont.of(15))
            Toggle("This video shows run \(run.number)", isOn: $runConfirmed).frame(minHeight: 48)
            if turns.indices.contains(turn) {
                Stepper(value: $turn, in: 0...(turns.count - 1)) {
                    Text("Turn \(turn + 1) · \(turns[turn].isRight ? "right" : "left") · \(Show.time(turns[turn].start - run.summary.start))")
                        .font(MosFont.of(16, .medium))
                }.frame(minHeight: 48)
                if let match {
                    Button("Go to this turn in the video") { show(clock.index(at: match.videoTime(turns[turn].start))) }
                        .buttonStyle(BigButtonStyle())
                        .disabled(!(0...clock.duration).contains(match.videoTime(turns[turn].start)))
                }
                Button("Turn \(turn + 1) starts in this picture") { mark(clock) }.buttonStyle(BigButtonStyle(filled: anchors.isEmpty))
            }
            ForEach(anchors) { a in
                HStack {
                    let n = turns.firstIndex { $0.start == a.track }.map { "Turn \($0 + 1)" } ?? "Turn"
                    Text("\(n) at \(String(format: "%.2f", a.video)) s").font(MosFont.number(16))
                    Spacer()
                    Button("Remove") { anchors.removeAll { $0 == a } }.frame(minHeight: 44)
                }
            }
            if anchors.isEmpty, recorded != nil {
                Text("Shift of the suggestion: \(Show.decimal(shift)) s").font(MosFont.number(16))
                Slider(value: $shift, in: -5...5, step: 0.1).frame(minHeight: 48).accessibilityLabel("Shift of the suggested position")
            }
        }
    }

    private var status: String {
        switch sync {
        case nil:
            return turns.isEmpty ? "This video has no recording time and the run has no turns. The values cannot be matched."
                : "This video has no recording time. Find the picture in which a turn starts and mark it."
        case .failure(let e)?:
            var by = ""
            if case .contradiction(let s)? = e as? VideoSync.Failure { by = " by \(Show.decimal(s)) s" }
            return "The marked turns contradict each other\(by). Check the turn numbers. A slow-motion video cannot be matched."
        case .success(let s)?:
            switch s.basis {
            case .recordingTime, .sharedClock:
                return "Suggested by the recording time in the file, unverified. Mark the start of two different turns to see values."
            case .anchors(1): return "One turn marked. Mark a second, different turn to see values."
            case .anchors(let n):
                return "Matched by \(n) turns, about ±\(Show.decimal(s.uncertainty)) s." + (runConfirmed ? "" : " Confirm the run below to see values.")
            }
        }
    }

    private func mark(_ clock: FrameClock) {
        let a = VideoSync.Anchor(video: clock.times[picture], track: turns[turn].start)
        anchors.removeAll { $0.track == a.track || $0.video == a.video }
        anchors.append(a)
        anchors.sort { $0.video < $1.video }
        message = nil
    }

    private func picked(_ url: URL?, _ date: Date?) {
        picking = false
        guard let url else { return }
        let before = video
        video = url
        rendered = nil
        clock = nil; recorded = nil; anchors = []; runConfirmed = false; shift = 0; picture = 0; message = nil
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.isMuted = true
        if let before { drop(before) }
        Task {
            do {
                let own = await VideoOverlay.creationDate(of: url)
                let frames = try await VideoOverlay.frames(of: url)
                guard video == url else { return }      // another video was chosen in the meantime
                recorded = own ?? date
                clock = frames
                show(0)
            } catch {
                guard video == url else { return }
                video = nil
                message = error.localizedDescription
                drop(url)
            }
        }
    }

    /// Removes Alto's own copy of a video that is no longer shown. The original stays.
    private func drop(_ url: URL) {
        guard ExportFiles.shared.owns(url) else { return }
        do { try ExportFiles.shared.remove(url) } catch { message = error.localizedDescription }
    }

    private func export(sharing: Bool = false) async {
        guard let video, let measured, progress == nil else { return }
        message = nil
        progress = 0
        let summary = run.summary
        let focus = summary.phone == nil ? model.focus : .rhythm
        let points = replay.points, phoneRhythm = summary.phone.flatMap { $0.rhythm == nil ? nil : share(.rhythm, summary.sub) }
        var data = HUDData(track: points, turnEnds: turns.map(\.end), focus: focus.title,
                           focusProgress: summary.rated ? share(focus, summary.sub) : phoneRhythm)
        data.turnStarts = turns.map(\.start)
        if summary.rated, turns.contains(where: { $0.quality != nil }) {
            data.scores = ScoreLine.turnScores(at: points.map(\.t), turns: turns)
        }
        let made = Rendering(video: video, sync: measured, summary: run.summaryData, turns: run.turns.map(\.metricsData).sorted { $0.lexicographicallyPrecedes($1) },
                             focus: focus.title)
        do {
            let file: KeptFile<Rendering>
            if let rendered, rendered.holds(made) {
                file = rendered
            } else {
                rendered = nil
                file = KeptFile(try await VideoOverlay.render(video: video, sync: measured, data: data) { p in progress = p }, made: made)
                rendered = file
            }
            if sharing {
                if full {
                    shared = SharedFile(url: file.url)
                } else {
                    message = "The video was not shared because Video Coach was closed. You can save it to Photos here."
                }
            } else {
                try await VideoOverlay.saveToPhotos(file.url)
                message = "Done. The video is in Photos."
            }
        } catch {
            // the finished video is kept: the next try saves it without rendering again
            message = error.localizedDescription + (rendered?.holds(made) == true ? " The video is ready, saving again does not render it again." : "")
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

/// The rules for filming, above every button that records or imports a video.
struct FilmingGuideText: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(FilmingGuide.title).font(MosFont.of(15, .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(FilmingGuide.rules, id: \.self) { rule in
                Text("• " + rule).font(MosFont.of(13)).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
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
                    copy = try? ExportFiles.shared.copy(url, stem: "video", kind: .video)     // nil is reported by the caller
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
