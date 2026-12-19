import AVFoundation
import CoreImage
import MosCore
import Observation
import SwiftUI
import Vision

/// Body points of one picture, with the angles that the screens need.
struct Pose: Sendable {
    enum J: String, CaseIterable, Sendable { case nose, neck, root, ls, rs, le, re, lw, rw, lh, rh, lk, rk, la, ra }
    var points: [J: JointPoint] = [:]
    var aspect = 1.0        // width / height
    static let bones: [(J, J)] = [(.nose, .neck), (.neck, .ls), (.neck, .rs), (.ls, .le), (.le, .lw), (.rs, .re), (.re, .rw), (.neck, .root), (.root, .lh), (.root, .rh), (.lh, .lk), (.lk, .la), (.rh, .rk), (.rk, .ra)]
    private static let names: [J: VNHumanBodyPoseObservation.JointName] = [.nose: .nose, .neck: .neck, .root: .root, .ls: .leftShoulder, .rs: .rightShoulder, .le: .leftElbow, .re: .rightElbow, .lw: .leftWrist, .rw: .rightWrist, .lh: .leftHip, .rh: .rightHip, .lk: .leftKnee, .rk: .rightKnee, .la: .leftAnkle, .ra: .rightAnkle]

    init() {}
    init(_ o: VNHumanBodyPoseObservation, aspect: Double) {
        self.aspect = aspect
        guard let all = try? o.recognizedPoints(.all) else { return }
        for (j, n) in Self.names { if let p = all[n], p.confidence > 0.1 { points[j] = JointPoint(p.location.x, p.location.y, Double(p.confidence)) } }
    }
    func angle(_ a: J, _ b: J, _ c: J) -> Double? { BodyMath.angle(points[a], points[b], points[c], aspect: aspect) }
    /// The side that is seen better counts.
    private func best(_ l: (J, J, J), _ r: (J, J, J)) -> Double? {
        func q(_ t: (J, J, J)) -> Double { [t.0, t.1, t.2].map { points[$0]?.confidence ?? 0 }.min() ?? 0 }
        return q(l) >= q(r) ? angle(l.0, l.1, l.2) : angle(r.0, r.1, r.2)
    }
    var knee: Double? { best((.lh, .lk, .la), (.rh, .rk, .ra)) }
    var hip: Double? { best((.ls, .lh, .lk), (.rs, .rh, .rk)) }
    var elbow: Double? { best((.ls, .le, .lw), (.rs, .re, .rw)) }
    var shoulder: Double? { best((.lh, .ls, .le), (.rh, .rs, .re)) }
    /// Share of the body points that are seen well.
    var quality: Double { Double(points.values.filter { $0.confidence > 0.4 }.count) / Double(J.allCases.count) }
    var hipY: Double? { points[.root]?.y ?? points[.lh]?.y ?? points[.rh]?.y }
}

enum PoseReader {
    static func read(_ b: CVPixelBuffer, orientation: CGImagePropertyOrientation = .up) -> Pose? {
        let r = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cvPixelBuffer: b, orientation: orientation).perform([r])
        guard let o = r.results?.max(by: { $0.confidence < $1.confidence }) else { return nil }
        let w = Double(CVPixelBufferGetWidth(b)), h = Double(CVPixelBufferGetHeight(b))
        let turned = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        return Pose(o, aspect: turned ? h / w : w / h)
    }
}

/// Camera for all live functions. Frames go to `onFrame` on the camera queue, at most one at a time.
@MainActor
@Observable
final class CameraFeed: NSObject {
    enum State: Equatable { case off, running, denied, failed(String) }
    private(set) var state = State.off
    private(set) var recording = false
    private(set) var front = false
    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored fileprivate let queue = DispatchQueue(label: "mos.camera")
    @ObservationIgnored private let out = AVCaptureVideoDataOutput()
    @ObservationIgnored private let movie = AVCaptureMovieFileOutput()
    @ObservationIgnored private let relay = FrameRelay()
    @ObservationIgnored private var recorded: ((URL) -> Void)?
    @ObservationIgnored private var movies = false

    func start(front f: Bool = false, movies m: Bool = false, onFrame: @escaping @Sendable (CVPixelBuffer, Double) -> Void) async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { state = .denied; return }
        relay.set(onFrame)
        front = f; movies = m
        do { try configure() } catch { state = .failed(error.localizedDescription); return }
        let s = session
        queue.async { s.startRunning() }
        state = .running
    }

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        for i in session.inputs { session.removeInput(i) }
        for o in session.outputs { session.removeOutput(o) }
        session.automaticallyConfiguresApplicationAudioSession = false     // AudioHub owns the audio
        session.sessionPreset = .hd1280x720
        guard let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back) else {
            throw NSError(domain: "Mos", code: 4, userInfo: [NSLocalizedDescriptionKey: "Auf diesem Gerät ist keine passende Kamera verfügbar."])
        }
        let i = try AVCaptureDeviceInput(device: d)
        guard session.canAddInput(i) else { throw NSError(domain: "Mos", code: 5, userInfo: [NSLocalizedDescriptionKey: "Die Kamera wird gerade von einer anderen App benutzt."]) }
        session.addInput(i)
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(relay, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        if movies, session.canAddOutput(movie) { session.addOutput(movie) }
        for c in [out.connection(with: .video), movie.connection(with: .video)].compactMap({ $0 }) {
            if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = front }
        }
    }
    func flip() { front.toggle(); do { try configure() } catch { state = .failed(error.localizedDescription) } }
    func stop() {
        if recording { movie.stopRecording() }
        relay.set { _, _ in }
        let s = session
        queue.async { s.stopRunning() }
        if state == .running { state = .off }
    }
    func record(_ done: @escaping (URL) -> Void) {
        guard movies, !recording, session.outputs.contains(movie) else { return }
        recorded = done
        recording = true
        movie.startRecording(to: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov"), recordingDelegate: self)
    }
    func stopRecording() { movie.stopRecording() }
}

extension CameraFeed: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.recording = false
            let f = self.recorded
            self.recorded = nil
            if FileManager.default.fileExists(atPath: url.path) { f?(url) }
        }
    }
}

final class FrameRelay: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var f: @Sendable (CVPixelBuffer, Double) -> Void = { _, _ in }
    func set(_ g: @escaping @Sendable (CVPixelBuffer, Double) -> Void) { lock.withLock { f = g } }
    func captureOutput(_ output: AVCaptureOutput, didOutput b: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let p = CMSampleBufferGetImageBuffer(b) else { return }
        let g = lock.withLock { f }
        g(p, CMSampleBufferGetPresentationTimeStamp(b).seconds)
    }
}

struct CameraPreview: UIViewRepresentable {
    var session: AVCaptureSession
    final class V: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }    // safe: layerClass above
    }
    func makeUIView(context: Context) -> V {
        let v = V()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: V, context: Context) {
        if let c = v.preview.connection, c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
    }
}

struct Skeleton: View {
    var pose: Pose
    var body: some View {
        let line = MosColor.mint, weak = MosColor.warning
        Canvas { ctx, size in
            func at(_ p: JointPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
            for (a, b) in Pose.bones {
                guard let p = pose.points[a], let q = pose.points[b] else { continue }
                var l = Path(); l.move(to: at(p)); l.addLine(to: at(q))
                ctx.stroke(l, with: .color(min(p.confidence, q.confidence) > 0.4 ? line : weak.opacity(0.6)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            for p in pose.points.values { let c = at(p); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.white)) }
        }
        .aspectRatio(pose.aspect, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Picture of the camera with the skeleton on top, plus the message if the camera is not available.
struct CameraStage<Overlay: View>: View {
    var feed: CameraFeed
    @ViewBuilder var overlay: Overlay
    var body: some View {
        switch feed.state {
        case .denied: ErrorNote(text: "Die Kamera ist nicht erlaubt.", settings: true)
        case .failed(let t): ErrorNote(text: t)
        default:
            ZStack { Color.black; CameraPreview(session: feed.session); overlay }
                .aspectRatio(9.0 / 16, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(maxWidth: .infinity)
        }
    }
}

struct PoseView: View {
    @Environment(\.modelContext) private var context
    @State private var feed = CameraFeed()
    @State private var pose: Pose?
    @State private var saved: String?

    var body: some View {
        Screen(title: "Bewegungskamera") {
            CameraStage(feed: feed) { if let pose { Skeleton(pose: pose) } }
            if let p = pose {
                Card {
                    StatGrid(stats: [Stat("Knie", deg(p.knee)), Stat("Hüfte", deg(p.hip)), Stat("Ellbogen", deg(p.elbow)), Stat("Schulter", deg(p.shoulder)), Stat("Erkennung", "\(Show.int(p.quality * 100)) %")])
                    if p.quality < 0.6 { Hint("Stell das iPhone so auf, dass dein ganzer Körper zu sehen ist.") }
                }
            }
            HStack {
                Button { feed.flip() } label: { Label("Kamera wechseln", systemImage: "arrow.triangle.2.circlepath.camera") }.buttonStyle(SmallButtonStyle())
                Button {
                    if feed.recording { feed.stopRecording() } else {
                        saved = nil
                        feed.record { u in
                            guard let name = try? Files.adopt(u) else { saved = "Das Video ließ sich nicht speichern."; return }
                            let i = Item(.video, title: "Aufnahme \(Show.date(Date())) \(Show.clock(Date()))")
                            i.file = name
                            context.add(i)
                            try? FileManager.default.removeItem(at: u)
                            saved = "Gespeichert. Auswerten kannst du es in der Video-Analyse."
                        }
                    }
                } label: { Label(feed.recording ? "Stopp" : "Aufnehmen", systemImage: feed.recording ? "stop.fill" : "record.circle") }
                .buttonStyle(SmallButtonStyle(filled: true)).disabled(feed.state != .running)
            }
            if let saved { Text(saved).font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
            Hint("Die Winkel sind aus einem einzelnen Bild geschätzt. Sie stimmen am besten, wenn du genau von der Seite gefilmt wirst.")
        }
        .task { await feed.start(movies: true) { b, _ in
            let p = PoseReader.read(b)
            DispatchQueue.main.async { pose = p }
        } }
        .onDisappear { feed.stop() }
    }
    private func deg(_ v: Double?) -> String { v.map { "\(Show.int($0))°" } ?? "–" }
}

struct RepCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Suite.self) private var suite
    var exercise: RepCounter.Exercise
    var done: (RepCounter) -> Void
    @State private var feed = CameraFeed()
    @State private var pose: Pose?
    @State private var counter: RepCounter

    init(exercise e: RepCounter.Exercise, done d: @escaping (RepCounter) -> Void) { exercise = e; done = d; _counter = State(initialValue: RepCounter(e)) }

    var body: some View {
        Screen(title: exercise.title) {
            CameraStage(feed: feed) {
                if let pose { Skeleton(pose: pose) }
                VStack { Text("\(counter.count)").font(MosFont.number(90)).foregroundStyle(.white).shadow(radius: 6); Spacer() }.padding()
            }
            HStack {
                Button("−1") { counter.correct(by: -1) }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Eine Wiederholung abziehen")
                Button("+1") { counter.correct(by: 1) }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Eine Wiederholung dazu")
                Button("Kamera wechseln") { feed.flip() }.buttonStyle(SmallButtonStyle())
            }
            if let r = counter.reps.last { Text("Tiefster Winkel \(Show.int(r.minAngle))°, \(Show.decimal(r.duration)) s").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
            Hint("Stell das iPhone seitlich auf. Gezählt wird nur eine volle Bewegung mit gut sichtbaren Gelenken. Zähler stimmt nicht? Korrigiere mit plus und minus.")
            Button("Fertig") { done(counter); dismiss() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .padding(.top, 12)
        .background(MosColor.background)
        .task { await feed.start(front: true) { b, t in
            let p = PoseReader.read(b)
            DispatchQueue.main.async {
                pose = p
                let angle = exercise == .pushup ? p?.elbow : p?.knee
                if counter.add(angle: angle, t: t) {
                    Haptic.tap()
                    if counter.count % 5 == 0 { suite.speaker.say("\(counter.count)", .coaching, key: "rep", expires: 2) }
                }
            }
        } }
        .onDisappear { feed.stop() }
    }
}
