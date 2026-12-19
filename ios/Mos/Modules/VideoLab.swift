import AVKit
import Charts
import MosCore
import PhotosUI
import SwiftData
import SwiftUI
import Vision

struct MovieFile: Transferable {
    var name: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { MovieFile(name: try Files.adopt($0.file)) }
    }
}

/// Result of one analysed video. Everything comes from the pictures, nothing is added.
struct VideoResult: Codable, Sendable {
    struct Sample: Codable, Sendable { var t: Double; var hip: Double?; var knee: Double?; var hipAngle: Double?; var shoulder: Double?; var wristY: Double? }
    struct Ball: Codable, Sendable, Identifiable { var id = UUID(); var points: [JointPoint]; var start: Double; var confidence: Double }
    var fps: Double
    var samples: [Sample]
    var jumps: [JumpFinder.Jump]
    var balls: [Ball]
    var seen: Double        // share of the pictures with a person
}

enum VideoAnalyser {
    static func run(_ url: URL, ball: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> VideoResult {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw NSError(domain: "Mos", code: 6, userInfo: [NSLocalizedDescriptionKey: "In dieser Datei ist kein Video."]) }
        let fps = Double(try await track.load(.nominalFrameRate)), length = try await asset.load(.duration).seconds
        let turn = try await track.load(.preferredTransform)
        let o: CGImagePropertyOrientation = turn.b == 1 && turn.c == -1 ? .right : turn.b == -1 && turn.c == 1 ? .left : turn.a == -1 ? .down : .up
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var samples: [VideoResult.Sample] = [], balls: [UUID: VideoResult.Ball] = [:], n = 0
        let flight = VNDetectTrajectoriesRequest(frameAnalysisSpacing: .zero, trajectoryLength: 8)
        flight.objectMinimumNormalizedRadius = 0.005
        flight.objectMaximumNormalizedRadius = 0.12
        while let b = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let image = CMSampleBufferGetImageBuffer(b) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
            autoreleasepool {
                let p = PoseReader.read(image, orientation: o)
                samples.append(.init(t: t, hip: p?.hipY, knee: p?.knee, hipAngle: p?.hip, shoulder: p?.shoulder, wristY: max(p?.points[.lw]?.y ?? 0, p?.points[.rw]?.y ?? 0)))
                if ball {
                    try? VNImageRequestHandler(cmSampleBuffer: b, orientation: o).perform([flight])
                    for r in flight.results ?? [] where r.confidence > 0.6 {
                        let pts = r.detectedPoints.map { JointPoint($0.x, $0.y, Double(r.confidence)) }
                        if pts.count > (balls[r.uuid]?.points.count ?? 0) { balls[r.uuid] = .init(points: pts, start: t, confidence: Double(r.confidence)) }
                    }
                }
            }
            n += 1
            if n % 10 == 0 { progress(min(t / max(length, 0.1), 1)) }
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let hips = samples.compactMap { s in s.hip.map { (t: s.t, y: $0) } }
        return VideoResult(fps: fps, samples: samples, jumps: JumpFinder.find(hips), balls: balls.values.sorted { $0.start < $1.start }, seen: samples.isEmpty ? 0 : Double(hips.count) / Double(samples.count))
    }
}

struct VideoLabView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Item> { $0.kind == "video" }, sort: \Item.created, order: .reverse) private var videos: [Item]
    @State private var pick: PhotosPickerItem?
    @State private var open: Item?
    @State private var problem: String?
    @State private var loading = false
    @State private var compare = false
    @State private var drill = false

    var body: some View {
        Screen(title: "Video-Analyse") {
            Text("Sprünge, Angriffsschläge und Bewegungen aus einem Video messen. Alles bleibt auf dem iPhone.").font(MosFont.of(16)).foregroundStyle(MosColor.secondary)
            PhotosPicker(selection: $pick, matching: .videos) { Label(loading ? "Video wird geladen" : "Video aus Fotos wählen", systemImage: "video.badge.plus") }.buttonStyle(BigButtonStyle(filled: true)).disabled(loading)
            if let problem { ErrorNote(text: problem) }
            HStack {
                Button("Zwei Videos vergleichen") { compare = true }.buttonStyle(SmallButtonStyle()).disabled(videos.count < 2)
                Button("Volleyball-Reaktion") { drill = true }.buttonStyle(SmallButtonStyle())
            }
            JumpHistory()
            if videos.isEmpty { EmptyNote(icon: "figure.volleyball", title: "Noch kein Video", text: "Filme einen Sprung von der Seite, am besten in Zeitlupe und mit ruhigem iPhone. Kopf bis Füße müssen im Bild bleiben.") }
            ForEach(videos) { v in
                Button { open = v } label: { Card { Row(icon: "play.rectangle.fill", title: v.title, detail: v["result"].isEmpty ? "Noch nicht ausgewertet" : v["result"], tint: Module.athlete.tint) } }.buttonStyle(.plain)
            }
        }
        .onChange(of: pick) { _, p in
            guard let p else { return }
            loading = true; problem = nil
            Task {
                do {
                    if let m = try await p.loadTransferable(type: MovieFile.self) {
                        let i = Item(.video, title: "Video \(Show.date(Date())) \(Show.clock(Date()))")
                        i.file = m.name
                        context.add(i)
                        open = i
                    }
                } catch { problem = "Das Video ließ sich nicht laden: \(error.localizedDescription)" }
                loading = false; pick = nil
            }
        }
        .sheet(item: $open) { VideoDetail(item: $0) }
        .sheet(isPresented: $compare) { VideoCompare(videos: videos) }
        .sheet(isPresented: $drill) { VolleyDrill() }
    }
}

struct JumpHistory: View {
    @Query(filter: #Predicate<Activity> { $0.kind == "jump" }, sort: \Activity.start) private var jumps: [Activity]
    var body: some View {
        if !jumps.isEmpty {
            Card {
                Text("Sprunghöhe").font(MosFont.of(18, .semibold))
                Chart(jumps) { PointMark(x: .value("Tag", $0.start), y: .value("cm", $0.value)).foregroundStyle(MosColor.mint) }.frame(height: 130)
                StatGrid(stats: [Stat("Bester", "\(Show.int(jumps.map(\.value).max() ?? 0)) cm"), Stat("Letzter", "\(Show.int(jumps.last?.value ?? 0)) cm"), Stat("Sprünge", "\(jumps.count)")], size: 20)
            }
        }
    }
}

struct VideoDetail: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: Item
    @State private var player: AVPlayer?
    @State private var result: VideoResult?
    @State private var progress: Double?
    @State private var ball = false
    @State private var problem: String?
    @State private var note = ""
    @State private var speed: Float = 1
    @State private var task: Task<Void, Never>?
    @State private var confirm = false
    @State private var factor = 1.0

    var body: some View {
        Screen(title: item.title) {
            if let player { VideoPlayer(player: player).aspectRatio(9.0 / 16, contentMode: .fit).frame(maxHeight: 460).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            HStack {
                Button { step(-1) } label: { Image(systemName: "backward.frame.fill") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Ein Bild zurück")
                ForEach([0.1, 0.25, 0.5, 1] as [Float], id: \.self) { s in Button(s == 1 ? "1×" : "\(Show.decimal(Double(s)))×") { speed = s; player?.playImmediately(atRate: s) }.buttonStyle(SmallButtonStyle(filled: speed == s)) }
                Button { step(1) } label: { Image(systemName: "forward.frame.fill") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Ein Bild vor")
            }
            Toggle("Auch Ballflugbahn suchen", isOn: $ball).font(MosFont.of(16))
            Picker("Das Video ist", selection: $factor) { Text("in Echtzeit").tag(1.0); Text("4-fache Zeitlupe").tag(4.0); Text("8-fache Zeitlupe").tag(8.0) }.font(MosFont.of(16))
            if let progress {
                ProgressView(value: progress)
                Button("Abbrechen") { task?.cancel() }.buttonStyle(SmallButtonStyle())
            } else { Button(result == nil ? "Auswerten" : "Neu auswerten") { analyse() }.buttonStyle(BigButtonStyle(filled: true)) }
            if let problem { ErrorNote(text: problem) }
            if let result { results(result) }
            Field("Notiz", text: $note, lines: 5)
            if let f = item.file { ShareLink(item: Files.url(f)) { Label("Video teilen", systemImage: "square.and.arrow.up") }.buttonStyle(SmallButtonStyle()) }
            Button("Video löschen", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
            Button("Fertig") { item.text = note; try? context.save(); dismiss() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear {
            if let f = item.file { player = AVPlayer(url: Files.url(f)); player?.isMuted = true }
            note = item.text
            factor = Double(item["factor"]) ?? 1
            result = Data(base64Encoded: item["data"]).flatMap { try? JSONDecoder().decode(VideoResult.self, from: $0) }
        }
        .onDisappear { task?.cancel(); player?.pause() }
        .confirmationDialog("Video endgültig löschen?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { Files.delete(item.file); context.delete(item); try? context.save(); dismiss() }
        }
    }

    private func step(_ n: Int) { player?.pause(); player?.currentItem?.step(byCount: n) }

    private func analyse() {
        guard let f = item.file else { return }
        progress = 0; problem = nil
        let withBall = ball
        task = Task {
            do {
                let r = try await VideoAnalyser.run(Files.url(f), ball: withBall) { p in DispatchQueue.main.async { if progress != nil { progress = p } } }
                result = r
                // the samples are thinned out so that the entry stays small
                var small = r
                let s = max(r.samples.count / 600, 1)
                small.samples = stride(from: 0, to: r.samples.count, by: s).map { r.samples[$0] }
                item["data"] = (try? JSONEncoder().encode(small))?.base64EncodedString() ?? ""
                item["factor"] = "\(factor)"
                item["result"] = r.jumps.isEmpty ? "Kein Sprung erkannt" : "\(r.jumps.count) Sprünge, bester \(height(r.jumps, r).map { "\(Show.int($0)) cm" } ?? "–")"
                try? context.save()
            } catch is CancellationError { problem = "Abgebrochen." } catch { problem = error.localizedDescription }
            progress = nil
        }
    }
    private func height(_ j: [JumpFinder.Jump], _ r: VideoResult) -> Double? { j.compactMap { BodyMath.jumpHeight(flightTime: $0.flight / factor) }.max().map { $0 * 100 } }

    @ViewBuilder private func results(_ r: VideoResult) -> some View {
        Card {
            Text("Ergebnis").font(MosFont.of(18, .semibold))
            StatGrid(stats: [Stat("Bilder/s", Show.int(r.fps)), Stat("Person erkannt", "\(Show.int(r.seen * 100)) %"), Stat("Sprünge", "\(r.jumps.count)")], size: 20)
            if r.seen < 0.7 { Hint("Die Person war oft nicht gut zu sehen. Die Werte sind deshalb unsicher.") }
        }
        ForEach(Array(r.jumps.enumerated()), id: \.offset) { i, j in
            let flight = j.flight / factor
            Card {
                Text("Sprung \(i + 1) bei \(Show.decimal(j.takeoff)) s").font(MosFont.of(17, .semibold))
                if let h = BodyMath.jumpHeight(flightTime: flight) {
                    let e = BodyMath.jumpError(flightTime: flight, fps: r.fps * factor)
                    let before = r.samples.filter { $0.t < j.takeoff && $0.t > j.takeoff - 1 * factor }, after = r.samples.filter { $0.t >= j.landing && $0.t < j.landing + 0.4 * factor }, air = r.samples.filter { $0.t >= j.takeoff && $0.t <= j.landing }
                    StatGrid(stats: [Stat("Höhe", "\(Show.int(h * 100)) cm"), Stat("Flugzeit", "\(Show.int(flight * 1000)) ms"), Stat("Knie Absprung", deg(before.compactMap(\.knee).min())), Stat("Hüfte Absprung", deg(before.compactMap(\.hipAngle).min())), Stat("Knie Landung", deg(after.compactMap(\.knee).min())),
                                      Stat("Höchste Hand", air.max { ($0.wristY ?? 0) < ($1.wristY ?? 0) }.map { "\(Show.int(($0.t - j.takeoff) / max(j.flight, 0.01) * 100)) % der Flugzeit" } ?? "–")], size: 20)
                    Text("Geschätzt aus der Flugzeit, Messfehler etwa ±\(Show.int(max(e * 100, 1))) cm.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
                    if let k = after.compactMap(\.knee).min(), k > 150 { Hint("Du landest mit fast gestreckten Knien. Federe weicher ab.") }
                    Button("Ansehen") { player?.seek(to: CMTime(seconds: max(j.takeoff - 0.5, 0), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); player?.playImmediately(atRate: 0.25) }.buttonStyle(SmallButtonStyle())
                    Button("Ins Sportarchiv") { context.add(Activity(kind: "jump", title: "Sprung \(Show.int(h * 100)) cm", duration: flight, value: h * 100, count: 1, note: item.title)); Haptic.success() }.buttonStyle(SmallButtonStyle())
                } else { Text("Die Flugzeit passt nicht zu einem Sprung. Prüfe die Einstellung für Zeitlupe.").font(MosFont.of(15)) }
            }
        }
        let knees = r.samples.compactMap { s in s.knee.map { (s.t, $0) } }
        if knees.count > 5 {
            Card {
                Text("Kniewinkel").font(MosFont.of(16, .semibold))
                Chart(Array(knees.enumerated()), id: \.offset) { LineMark(x: .value("s", $0.element.0), y: .value("Grad", $0.element.1)).foregroundStyle(MosColor.mint) }.frame(height: 130)
            }
        }
        if !r.balls.isEmpty {
            Card {
                Text("Ballflug").font(MosFont.of(18, .semibold))
                BallMap(balls: r.balls)
                Hint("Gefundene Flugbahnen im Bild. Auch andere schnelle Objekte können dabei sein. Ein Tempo in km/h lässt sich ohne Entfernung nicht ehrlich angeben.")
            }
        } else if ball, result != nil { Hint("Keine Flugbahn gefunden. Das iPhone muss dafür ganz ruhig stehen.") }
    }
    private func deg(_ v: Double?) -> String { v.map { "\(Show.int($0))°" } ?? "–" }
}

/// Flight paths and the zones in which they ended.
struct BallMap: View {
    var balls: [VideoResult.Ball]
    var body: some View {
        let c = MosColor.mint, g = MosColor.secondary.opacity(0.3)
        Canvas { ctx, s in
            for i in 1..<3 {
                var l = Path()
                l.move(to: CGPoint(x: s.width * CGFloat(i) / 3, y: 0)); l.addLine(to: CGPoint(x: s.width * CGFloat(i) / 3, y: s.height))
                l.move(to: CGPoint(x: 0, y: s.height * CGFloat(i) / 3)); l.addLine(to: CGPoint(x: s.width, y: s.height * CGFloat(i) / 3))
                ctx.stroke(l, with: .color(g))
            }
            for b in balls {
                var p = Path()
                p.addLines(b.points.map { CGPoint(x: $0.x * s.width, y: (1 - $0.y) * s.height) })
                ctx.stroke(p, with: .color(c.opacity(b.confidence)), lineWidth: 3)
                if let e = b.points.last {
                    let x = CGFloat(e.x) * s.width, y = CGFloat(1 - e.y) * s.height
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), with: .color(c))
                }
            }
        }
        .frame(height: 200).background(MosColor.elevated, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel("\(balls.count) Flugbahnen")
    }
}

struct VideoCompare: View {
    @Environment(\.dismiss) private var dismiss
    var videos: [Item]
    @State private var a: Item?
    @State private var b: Item?
    @State private var pa = AVPlayer()
    @State private var pb = AVPlayer()
    @State private var offset = 0.0
    var body: some View {
        Screen(title: "Vergleich") {
            HStack { side($a, pa, "Links"); side($b, pb, "Rechts") }
            Text("Versatz rechts: \(Show.decimal(offset)) s").font(MosFont.of(15))
            Slider(value: $offset, in: -3...3).accessibilityLabel("Versatz")
            HStack {
                ForEach([0.25, 0.5, 1] as [Float], id: \.self) { s in
                    Button("\(Show.decimal(Double(s)))×") {
                        pa.seek(to: CMTime(seconds: max(-offset, 0), preferredTimescale: 600)); pb.seek(to: CMTime(seconds: max(offset, 0), preferredTimescale: 600))
                        pa.playImmediately(atRate: s); pb.playImmediately(atRate: s)
                    }.buttonStyle(SmallButtonStyle(filled: true))
                }
                Button("Pause") { pa.pause(); pb.pause() }.buttonStyle(SmallButtonStyle())
            }
            Button("Fertig") { dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onAppear { pa.isMuted = true; pb.isMuted = true; a = videos.first; b = videos.dropFirst().first }
        .onChange(of: a?.id) { _, _ in load(a, pa) }
        .onChange(of: b?.id) { _, _ in load(b, pb) }
        .onDisappear { pa.pause(); pb.pause() }
    }
    private func load(_ i: Item?, _ p: AVPlayer) { if let f = i?.file { p.replaceCurrentItem(with: AVPlayerItem(url: Files.url(f))) } }
    private func side(_ s: Binding<Item?>, _ p: AVPlayer, _ t: String) -> some View {
        VStack {
            VideoPlayer(player: p).aspectRatio(9.0 / 16, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 14))
            Picker(t, selection: s) { ForEach(videos) { v in Text(v.title).tag(Optional(v)) } }.labelsHidden()
        }
    }
}

/// Random calls to train the first step. The time between the calls cannot be predicted.
struct VolleyDrill: View {
    @Environment(Suite.self) private var suite
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var call = "Bereit?"
    @State private var rounds = 12
    @State private var done = 0
    @State private var task: Task<Void, Never>?
    private let calls = ["Links", "Rechts", "Block", "Kurz", "Lang", "Abwehr"]
    var body: some View {
        Screen(title: "Reaktion für Volleyball") {
            Text(call).font(MosFont.of(60, .bold)).foregroundStyle(MosColor.mint).frame(maxWidth: .infinity, minHeight: 260)
            Text("\(done) von \(rounds)").font(MosFont.number(20))
            if task == nil {
                Stepper("\(rounds) Ansagen", value: $rounds, in: 5...40).font(MosFont.of(17))
                Button("Starten") { start() }.buttonStyle(BigButtonStyle(filled: true))
            } else { Button("Stopp") { stop() }.buttonStyle(BigButtonStyle()) }
            Hint("Stell das iPhone laut oder nutze Kopfhörer. Mach genug Platz und wärme dich vorher auf.")
            Button("Fertig") { stop(); dismiss() }.buttonStyle(BigButtonStyle())
        }
        .padding(.top, 16).background(MosColor.background)
        .onDisappear { task?.cancel() }
    }
    private func start() {
        done = 0
        let begin = Date()
        task = Task {
            for _ in 0..<rounds {
                try? await Task.sleep(for: .seconds(Double.random(in: 2...5)))
                if Task.isCancelled { return }
                call = calls.randomElement() ?? "Links"
                done += 1
                Haptic.tap()
                suite.speaker.say(call, .coaching, expires: 1)
            }
            context.add(Activity(kind: "volleyball", title: "Reaktion: \(done) Ansagen", start: begin, duration: -begin.timeIntervalSinceNow, count: done))
            call = "Geschafft"
            task = nil
        }
    }
    private func stop() { task?.cancel(); task = nil }
}
