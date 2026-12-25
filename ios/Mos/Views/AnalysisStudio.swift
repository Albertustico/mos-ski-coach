import AVFoundation
import MosCoachCore
import MosFusion
import MosMapCore
import MosVideo
import SwiftUI
import UniformTypeIdentifiers
import Vision

private struct PoseFrame: Sendable {
    var size: CGSize
    var segments: [[CGPoint]]
    var hip, shoulders, knees: Int
    var time: Double
}

/// Vision and the player use the same presentation orientation and aspect fit.
private actor PoseReader {
    private let generator: AVAssetImageGenerator
    init(_ url: URL) {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 720,height: 720)
        g.requestedTimeToleranceBefore = CMTime(value: 1,timescale: 30)
        g.requestedTimeToleranceAfter = CMTime(value: 1,timescale: 30)
        generator = g
    }

    func read(_ time: Double) async -> PoseFrame? {
        guard let frame = try? await generator.image(at: CMTime(seconds: time,preferredTimescale: 600)) else { return nil }
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: frame.image,options: [:])
        guard (try? handler.perform([request])) != nil,
              // with two people nothing says which one is the rider: no lines rather than lines that change the person
              let people = request.results, people.count == 1, let pose = people.first else { return nil }
        let size = CGSize(width: CGFloat(frame.image.width),height: CGFloat(frame.image.height))
        func point(_ key: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let p = try? pose.recognizedPoint(key), p.confidence >= 0.35 else { return nil }
            return CGPoint(x: p.location.x*size.width,y: (1-p.location.y)*size.height)
        }
        guard let ls = point(.leftShoulder), let rs = point(.rightShoulder),
              let lh = point(.leftHip), let rh = point(.rightHip),
              let lk = point(.leftKnee), let rk = point(.rightKnee),
              let la = point(.leftAnkle), let ra = point(.rightAnkle) else { return nil }
        func mid(_ a: CGPoint,_ b: CGPoint) -> CGPoint { CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2) }
        func angle(_ a: CGPoint,_ b: CGPoint) -> Double { atan2(Double(b.y-a.y),Double(b.x-a.x))*180/Double.pi }
        func difference(_ a: Double,_ b: Double) -> Int {
            let d = abs(a-b).truncatingRemainder(dividingBy: 180)
            return Int(min(d,180-d).rounded())
        }
        let hips = mid(lh,rh)
        return PoseFrame(size: size,segments: [[ls,rs],[lh,rh],[ls,lh,lk,la],[rs,rh,rk,ra],[mid(ls,rs),hips]],
                         hip: difference(angle(mid(ls,rs),hips),angle(hips,mid(lk,rk))),
                         shoulders: difference(angle(ls,rs),0),
                         knees: difference(angle(lk,la),angle(rk,ra)),time: frame.actualTime.seconds)
    }
}

private final class FilmLayer: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var film: AVPlayerLayer { layer as! AVPlayerLayer }
}
private struct Film: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> FilmLayer {
        let view = FilmLayer()
        view.film.videoGravity = .resizeAspect
        view.film.player = player
        return view
    }
    func updateUIView(_ view: FilmLayer,context: Context) { view.film.player = player }
}

private struct Clip: Identifiable {
    let id = UUID()
    let url: URL
    let player: AVPlayer
    let reader: PoseReader
    let duration: Double
    /// Size of the picture as it is shown, turned the right way up.
    let picture: CGSize
    /// When each picture is shown.
    let clock: FrameClock
    init(_ url: URL,duration: Double,picture: CGSize,clock: FrameClock) {
        self.url = url
        self.duration = duration
        self.picture = picture
        self.clock = clock
        reader = PoseReader(url)
        player = AVPlayer(url: url)
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = false
    }
}

/// Reference lines on the picture itself, not on the black bars or the labels around it.
private struct PictureMarkup: View {
    @Binding var points: [CGPoint]
    let picture: CGSize
    var body: some View {
        GeometryReader { geo in
            let fit: CGRect = PictureFit.rect(picture: picture, in: geo.size)
            Markup(points: $points).frame(width: fit.width, height: fit.height).position(x: fit.midX, y: fit.midY)
        }
    }
}

private struct PosePane: View {
    let clip: Clip
    let enabled: Bool
    /// Lines of the picture on screen, nil while the video runs.
    var lines: Binding<[CGPoint]>? = nil
    var drawing = false
    @State private var pose: PoseFrame?
    var body: some View {
        VStack(spacing: 6) {
            Film(player: clip.player)
                .background(.black)
                .overlay {
                    if enabled, let pose {
                        Canvas { context,size in
                            let scale = min(size.width/pose.size.width,size.height/pose.size.height)
                            let dx = (size.width-pose.size.width*scale)/2
                            let dy = (size.height-pose.size.height*scale)/2
                            for (i,line) in pose.segments.enumerated() {
                                var path = Path()
                                for (j,p) in line.enumerated() {
                                    let q = CGPoint(x: p.x*scale+dx,y: p.y*scale+dy)
                                    if j == 0 { path.move(to: q) } else { path.addLine(to: q) }
                                    context.fill(Path(ellipseIn: CGRect(x:q.x-3,y:q.y-3,width:6,height:6)),with:.color(.white))
                                }
                                context.stroke(path,with:.color(.black.opacity(0.65)),lineWidth: 5)
                                context.stroke(path,with:.color(i == 0 ? MosColor.mint : .white),lineWidth: 2.5)
                            }
                        }
                    }
                }
                .overlay { if let lines { PictureMarkup(points: lines, picture: clip.picture).allowsHitTesting(drawing) } }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .frame(height: enabled ? 270 : 350)
            if enabled {
                if let pose {
                    Text("Hips \(pose.hip)°\nShoulders \(pose.shoulders)°\nKnee axes Δ \(pose.knees)°")
                        .font(MosFont.number(14)).foregroundStyle(MosColor.text)
                    Text("Estimated from the picture, not measured by the sensors").font(MosFont.of(11)).foregroundStyle(MosColor.secondary)
                } else {
                    Text("No reliable pose. Lines need exactly one person in the picture.").font(MosFont.of(14))
                }
            }
        }
        .task(id: enabled) {
            guard enabled else { pose = nil; return }
            var last = -1.0
            while !Task.isCancelled {
                let t = clip.player.currentTime().seconds
                if t.isFinite && abs(t-last) > 0.025 {
                    last = t
                    let next = await clip.reader.read(t)
                    guard !Task.isCancelled else { return }
                    pose = next.flatMap { abs($0.time-clip.player.currentTime().seconds) < 0.3 ? $0 : nil }
                }
                try? await Task.sleep(for: .milliseconds(65))
            }
        }
    }
}

private struct Capture: UIViewControllerRepresentable {
    let done: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController,context: Context) {}
    final class Coordinator: NSObject,UIImagePickerControllerDelegate,UINavigationControllerDelegate {
        let done: (URL?) -> Void
        init(_ done: @escaping (URL?) -> Void) { self.done = done }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
        func imagePickerController(_ picker: UIImagePickerController,didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey:Any]) {
            guard let url = info[.mediaURL] as? URL else { done(nil); return }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
            do { try FileManager.default.copyItem(at: url,to: copy); done(copy) }
            catch { done(nil) }
        }
    }
}

struct AnalysisStudio: View {
    var markers: [Double] = []
    var telemetry: [TrackPoint] = []
    var origin = 0.0
    @State private var curve: [TracePoint] = []
    /// The telemetry on the clock of the markers.
    @State private var track: [TrackPoint] = []
    @State private var sync = 0.0
    @State private var anchors: [VideoSync.Anchor] = []
    @State private var turn = 0
    @State private var confirmed = false
    /// Reference lines by the number of the picture of video A they were drawn on.
    @State private var marks: [Int: [CGPoint]] = [:]
    /// Counts up with every new position, so that an older seek does not start the videos.
    @State private var seeks = 0
    @State private var drawing = false
    @State private var first: Clip?
    @State private var second: Clip?
    @State private var picking = false
    @State private var filming = false
    @State private var compare = false
    @State private var overlay = true
    @State private var playing = false
    @State private var loading = false
    @State private var rate: Float = 0.5
    @State private var time = 0.0
    @State private var offset = 0.0
    @State private var message = ""
    @Environment(\.scenePhase) private var phase

    /// Edge angles are tied to the picture only after clip, run and two turns are confirmed.
    private var measured: VideoSync? { VideoSync.measuring(anchors: anchors, runConfirmed: confirmed) }
    /// Position on the run's clock in ms, nil where this picture has no confirmed time.
    private var stamped: Int? { measured.flatMap { $0.covers(time) ? Int(($0.trackTime(time) * 1000).rounded()) : nil } }
    /// Edge angle of this picture, nil in a gap and where the picture may belong to two turns.
    private var edge: Double? {
        guard let measured else { return nil }
        let row = VideoTelemetry(frames: [time], sync: measured, track: track, turnStarts: markers, turnEnds: []).rows.first
        return row?.oneTurn == true ? row?.point?.strongestEdge() : nil
    }
    private var syncNote: String {
        if anchors.isEmpty { return "Mark the start of two different turns to see the edge angle of a picture." }
        do {
            if try VideoSync(anchors: anchors).span == nil { return "One turn marked. Mark a second, different turn." }
        } catch { return "The marked turns contradict each other. A slow-motion video cannot be matched." }
        if !confirmed { return "Confirm that this video shows this run." }
        return "No values here. They show only between your first and last marked turn."
    }

    /// The time both videos show. nil without a video and when the offset leaves no common moment.
    private var window: CompareWindow? {
        first.flatMap { CompareWindow(first: $0.duration, other: second?.duration, offset: offset) }
    }
    private var picture: Int? { first.map { $0.clock.index(at: time) } }
    private var lines: Binding<[CGPoint]>? {
        guard !playing, let picture else { return nil }
        return Binding(get: { marks[picture] ?? [] }, set: { marks[picture] = $0 })
    }
    var body: some View {
        Screen(title: "Video studio") {
            if let first {
                HStack(alignment: .top,spacing: 8) {
                    PosePane(clip: first,enabled: overlay,lines: lines,drawing: drawing).id(first.id)
                    if let second { PosePane(clip: second,enabled: overlay).id(second.id) }
                }
                controls
                Toggle("Draw reference lines",isOn:$drawing).frame(minHeight:48)
                    .onChange(of:drawing) { _,on in if on { freeze() } }
                if drawing {
                    Text("Set three points each on the picture. The second one is the corner. Lines stay with this picture.")
                    Button("Delete lines") { if let picture { marks[picture] = nil } }.buttonStyle(BigButtonStyle())
                }
                if let other = marks.keys.sorted().first(where: { marks[$0]?.isEmpty == false }), marks[picture ?? -1] == nil {
                    Button("Go to the picture with lines") { seek(first.clock.middle(of: other)) }.frame(minHeight: 44)
                }
                if !markers.isEmpty {
                    if curve.count > 1 {
                        let stamp = stamped
                        Text("Edge angle, stronger side").font(.headline)
                        TraceChart(title:"Edge",points:curve,cursor:stamp).frame(height:90)
                            .scrub { share in
                                guard let a = curve.first?.id, let b = curve.last?.id else { return }
                                let target: Double = (Double(a)+share*Double(b-a))/1000+sync
                                if window?.contains(target) == true { seek(target) }
                            }
                            .accessibilityElement().accessibilityLabel("Edge angle").accessibilityHint("Tap to jump to this moment in the video")
                        if stamp != nil {
                            Text(edge.map { Show.int($0)+"° at this frame" } ?? "Edge angle at this frame: --").font(.footnote.monospacedDigit())
                        } else {
                            Text(syncNote).font(.footnote)
                        }
                    }
                    Toggle("This video shows this run", isOn: $confirmed).frame(minHeight: 48)
                    Stepper("Turn \(turn + 1)", value: $turn, in: 0...max(markers.count - 1, 0)).frame(minHeight: 48)
                    Button("Turn \(turn + 1) starts in this picture") { mark() }.buttonStyle(BigButtonStyle())
                    ForEach(anchors) { a in
                        HStack {
                            Text("\(markers.firstIndex(of: a.track).map { "Turn \($0 + 1)" } ?? "Turn") at \(Show.decimal(a.video)) s").font(MosFont.number(16))
                            Spacer()
                            Button("Remove") { anchors.removeAll { $0 == a } }.frame(minHeight: 44)
                        }
                    }
                    Text("Rough position \(Show.decimal(sync)) s")
                    Slider(value:$sync,in:(-(markers.last ?? 1))...first.duration,step:0.05)
                        .accessibilityLabel("Rough position of the run in the video")
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(markers.indices,id:\.self) { i in
                                let target = markers[i]+sync
                                Button("↦ \(i+1)") { pause(); seek(target) }.buttonStyle(BigButtonStyle())
                                    .disabled(window?.contains(target) != true)
                            }
                        }
                    }
                }
                if second != nil {
                    Text("Offset B: \(Show.decimal(offset)) s").font(MosFont.number(16))
                    Slider(value: $offset,in: (-min(5,first.duration*0.8))...min(5,(second?.duration ?? 1)*0.8),step: 0.05)
                        .onChange(of: offset) { _,_ in seek(time) }
                    Button("Close comparison") { pause(); if let url = second?.url { drop(url) }; second = nil; offset = 0; seek(time) }.buttonStyle(BigButtonStyle())
                } else {
                    Button("Compare a second run") { compare = true; pause(); picking = true }.buttonStyle(BigButtonStyle())
                }
                ShareLink(item: first.url) { Label("Save or share video",systemImage:"square.and.arrow.up") }
                    .buttonStyle(BigButtonStyle())
            } else {
                Card {
                    Image(systemName: "figure.skiing.downhill").font(.system(size: 54)).foregroundStyle(MosColor.text)
                    Text("Compare your turns").font(MosFont.of(23,.bold))
                    Text("Choose a local video with one person visible from shoulders to ski boots.")
                }
            }
            Card { FilmingGuideText() }
            if loading { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(MosColor.warning) }
            HStack {
                Button(first == nil ? "Import" : "Replace") { compare = false; pause(); picking = true }
                    .buttonStyle(BigButtonStyle(filled: true))
                Button("Film") { compare = false; pause(); filming = true }.buttonStyle(BigButtonStyle())
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
            }.disabled(loading)
            Text("Angles are measured in the flat picture, so perspective changes the result. Save new recordings before you leave.")
                .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }
        .task {
            track = telemetry.map { var p = $0; p.t -= origin; return p }
            curve = telemetry.compactMap { p in
                p.strongestEdge().map { TracePoint(id:Int(((p.t-origin)*1000).rounded()),value:$0) }
            }
            if !curve.contains(where:{ $0.value>0 }) { curve = [] }
            #if DEBUG
            if let film = await ReviewSeed.clip() { load(film) }
            #endif
        }
        .sheet(isPresented: $picking) { VideoPicker { url,_ in picking = false; load(url) } }
        .fullScreenCover(isPresented: $filming) { Capture { url in filming = false; load(url) }.ignoresSafeArea() }
        .onDisappear { pause() }
        .onChange(of: phase) { _,p in if p != .active { pause() } }
        // the marks name turns of one run in one revision
        .onChange(of: markers) { _,_ in anchors = []; confirmed = false; turn = 0 }
        .task(id: playing) {
            while playing && !Task.isCancelled {
                guard let first else { return }
                let t = first.player.currentTime().seconds
                if t.isFinite { time = t }
                guard let window else { pause(); return }
                if time >= window.upper-0.04 { pause(); return }
                if let b = second, abs(b.player.currentTime().seconds-time-offset) > 0.12 {
                    _ = await b.player.seek(to: stamp(time+offset),toleranceBefore: .zero,toleranceAfter: .zero)
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Toggle("Body lines",isOn: $overlay).frame(minHeight: 52)
            if let window {
                Slider(value: Binding(get: { time },set: { seek($0) }),in: window.lower...window.upper)
                    .accessibilityLabel("Position in the video")
            } else {
                Text("With this offset the two videos have no moment in common.").font(MosFont.of(14)).foregroundStyle(MosColor.warning)
            }
            HStack(spacing: 6) {
                Button { playing ? freeze() : play() } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                    .buttonStyle(BigButtonStyle(filled: true))
                    .accessibilityLabel(playing ? "Pause" : "Play")
                    .disabled(window == nil)
                ForEach(RunGeometry.playbackRates,id: \.self) { r in
                    Button(r == 1 ? "1×" : r == 0.5 ? "0.5×" : "0.25×") {
                        rate = r
                        if playing { first?.player.rate = r; second?.player.rate = r }
                    }.buttonStyle(BigButtonStyle(filled: rate == r))
                }
            }
        }
    }
    private func mark() {
        guard markers.indices.contains(turn) else { return }
        if playing { freeze() }
        let a = VideoSync.Anchor(video: time, track: markers[turn])
        anchors.removeAll { $0.track == a.track || $0.video == a.video }
        anchors.append(a)
        anchors.sort { $0.video < $1.video }
        sync = time - markers[turn]
    }
    private func stamp(_ t: Double) -> CMTime { CMTime(seconds: t,preferredTimescale: 600) }
    private func pause() { seeks += 1; playing = false; first?.player.pause(); second?.player.pause() }
    /// Stops on a whole picture, so that lines and marks belong to what is on screen.
    private func freeze() {
        pause()
        guard let first else { return }
        let t: Double = first.player.currentTime().seconds
        guard t.isFinite else { return }
        seek(first.clock.middle(of: first.clock.index(at: t)))
    }
    /// The videos start only after both show the wanted moment and nothing else was asked for in between.
    private func seek(_ t: Double,thenPlay: Bool = false) {
        pause()
        guard let first, let window else { return }
        time = window.clamp(t)
        let request = seeks
        let a: AVPlayer = first.player
        let b: AVPlayer? = second?.player
        let here: CMTime = stamp(time)
        let there: CMTime = stamp(time+offset)
        Task {
            var done: Bool = await a.seek(to: here,toleranceBefore: .zero,toleranceAfter: .zero)
            if let b {
                let other: Bool = await b.seek(to: there,toleranceBefore: .zero,toleranceAfter: .zero)
                done = done && other
            }
            guard thenPlay, done, request == seeks else { return }
            a.playImmediately(atRate: rate)
            b?.playImmediately(atRate: rate)
            playing = true
        }
    }
    private func play() {
        guard let window else { return }
        seek(time >= window.upper-0.05 ? window.lower : time,thenPlay: true)
    }
    private func load(_ url: URL?) {
        guard let url else { message = "No local video was imported."; return }
        loading = true
        let isB = compare
        Task {
            defer { loading = false }
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.seconds.isFinite,
                  duration.seconds > 0.1, let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first,
                  let natural = try? await track.load(.naturalSize), let turned = try? await track.load(.preferredTransform),
                  let clock = (try? await VideoOverlay.frames(of: url)) ?? FrameClock(gridFor: duration.seconds) else {
                message = "The video could not be read."
                drop(url)
                return
            }
            let shown: CGSize = natural.applying(turned)
            let size = CGSize(width: abs(shown.width),height: abs(shown.height))
            let clip = Clip(url,duration: duration.seconds,picture: size,clock: clock)
            let replaced = isB ? [second] : [first, second]
            if isB { second = clip }
            else { first = clip; second = nil; anchors = []; marks = [:]; confirmed = false; sync = 0; turn = 0 }
            offset = 0
            message = ""
            seek(0)
            for old in replaced { if let old { drop(old.url) } }
        }
    }
    /// Removes Alto's own copy of an imported video that is no longer shown. Camera recordings and originals stay.
    private func drop(_ url: URL) {
        guard ExportFiles.shared.owns(url) else { return }
        do { try ExportFiles.shared.remove(url) } catch { message = error.localizedDescription }
    }
}
