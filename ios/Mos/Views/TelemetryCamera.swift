import AVFoundation
import MosFusion
import MosMapCore
import MosVideo
import SwiftUI

private final class CameraSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private struct CameraFeed: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context:Context) -> CameraSurface {
        let v = CameraSurface()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView:CameraSurface,context:Context) {}
}

private final class MovieCapture: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label:"ski.film")
    private let output = AVCaptureMovieFileOutput()
    var finished: (@MainActor (URL?,String?) -> Void)?
    var began: (@MainActor (Date) -> Void)?
    func prepare(_ ready:@escaping @MainActor (Bool)->Void) {
        queue.async { [self] in
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back),
                  let input = try? AVCaptureDeviceInput(device:camera),session.canAddInput(input) else {
                DispatchQueue.main.async { ready(false) }; return
            }
            session.addInput(input)
            guard session.canAddOutput(output) else { DispatchQueue.main.async { ready(false) }; return }
            session.addOutput(output)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            if let c = output.connection(with:.video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            session.startRunning()
            DispatchQueue.main.async { ready(true) }
        }
    }
    func start() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mov")
        queue.async { [self] in output.startRecording(to:url,recordingDelegate:self) }
    }
    func stop(close:Bool = false) {
        queue.async { [self] in
            if output.isRecording { output.stopRecording() }
            if close { session.stopRunning() }
        }
    }
    func fileOutput(_ output:AVCaptureFileOutput,didStartRecordingTo url:URL,from connections:[AVCaptureConnection]) {
        let now = Date()
        DispatchQueue.main.async { [weak self] in self?.began?(now) }
    }
    func fileOutput(_ output:AVCaptureFileOutput,didFinishRecordingTo url:URL,from connections:[AVCaptureConnection],error:Error?) {
        let message = error?.localizedDescription
        DispatchQueue.main.async { [weak self] in self?.finished?(message == nil ? url : nil,message) }
    }
}

struct TelemetryCamera: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var camera = MovieCapture()
    @State private var ready = false
    @State private var recording = false
    @State private var processing = false
    @State private var message = ""
    @State private var points: [TrackPoint] = []
    @State private var scores: [Int?] = []
    @State private var ends: [Double] = []
    @State private var original: URL?
    @State private var started = Date()
    /// When the first picture was written. The button is pressed a moment earlier.
    @State private var firstPicture: Date?
    /// The same moment on the clock of the run.
    @State private var recordedFrom: Double?

    private func degrees(_ v: Double?) -> String { v.map { Show.int($0)+"°" } ?? "–" }

    var body: some View {
        ZStack {
            CameraFeed(session:camera.session).ignoresSafeArea()
            VStack {
                HStack {
                    if !model.hidesScores { IQDial(score:score,size:72) }
                    if !model.usesPhone {
                        Value(title:"L / R",value:degrees(now.edges().left)+" "+degrees(now.edges().right),size:18)
                    }
                    Value(title:"km/h",value:model.live.knownSpeed.map { Show.int($0*3.6) } ?? "–",size:18)
                    Value(title:"G",value:model.live.stale ? "–" : Show.decimal(model.live.g),size:18)
                }.padding().instrumentCard()
                Spacer()
                if !recording && !processing && original == nil {
                    FilmingGuideText().padding(12).instrumentCard()
                }
                Text(message.isEmpty ? "Live HUD · Video without sound" : message)
                    .padding(12).instrumentCard()
                if let original { ShareLink("Save original",item:original).buttonStyle(BigButtonStyle()) }
                Button(recording ? "Stop recording" : "Start video") {
                    if recording { finish() }
                    else {
                        points=[]; scores=[]; ends=[]; message=""; original=nil; firstPicture=nil; recordedFrom=nil
                        started=Date(); recording=true; sample(); camera.start()
                    }
                }.buttonStyle(BigButtonStyle(filled:true)).disabled(!ready || processing || !model.active)
                Button("Back") { dismiss() }.buttonStyle(BigButtonStyle()).disabled(recording || processing)
            }.padding()
        }
        .interactiveDismissDisabled(recording || processing)
        .onChange(of:model.live.t) { _,_ in if recording { sample() } }
        .onChange(of:model.live.turnsTotal) { _,_ in if recording { ends.append(Date().timeIntervalSince(started)) } }
        .onChange(of:model.active) { _,active in if !active && recording { finish() } }
        .task {
            guard await AVCaptureDevice.requestAccess(for:.video) else { message="No access to the camera"; return }
            camera.finished = { url,error in
                recording=false
                guard let url else { processing=false; message=error ?? "Recording failed"; return }
                original=url
                Task { await burn(url) }
            }
            camera.began = { firstPicture=$0; recordedFrom=model.live.t }
            camera.prepare { ok in ready=ok; if !ok { message="Camera not available" } }
        }
        .onDisappear { camera.finished=nil; camera.began=nil; camera.stop(close:true) }
    }
    /// The camera needs no place, so the position stays empty. Old boot values are left out, the speed comes from GPS.
    private var now: TrackPoint {
        let l = model.live
        return TrackPoint(t:Date().timeIntervalSince(started),lat:0,lon:0,speed:l.knownSpeed ?? -1,alt:0,
                          edgeLeft:l.stale ? .nan : l.edgeLeft,edgeRight:l.stale ? .nan : l.edgeRight,g:l.stale ? .nan : l.g)
    }
    /// The focus mode keeps it out of the film too, because that can be watched before the recording ends.
    private var score: Int? { model.live.stale || model.hidesScores ? nil : model.live.score?.value }
    private func sample() {
        points.append(now)
        // nothing is burned in while the focus mode hides scores
        scores.append(score == nil ? nil : VideoLabel.windowScore(model.live.score,recordedFrom:recordedFrom))
    }
    private func finish() {
        sample(); processing=true; recording=false; message="Saving video"; camera.stop()
    }
    private func burn(_ url:URL) async {
        processing=true
        defer { processing=false }
        var hud = HUDData(track:points,turnEnds:ends,focus:model.mode.rawValue,focusProgress:nil)
        hud.scores=scores
        hud.scoreTitle=VideoLabel.window
        do {
            let duration = try await AVURLAsset(url:url).load(.duration).seconds
            let byEnd = max(0,(points.last?.t ?? 0)-duration)
            let offset = firstPicture.map { max(0,$0.timeIntervalSince(started)) } ?? byEnd
            let result = try await VideoOverlay.render(video:url,sync:VideoSync(offset:offset,uncertainty:abs(offset-byEnd)),data:hud) { p in
                message="HUD · \(Int(p*100)) %"
            }
            defer { try? FileManager.default.removeItem(at:result) }
            try await VideoOverlay.saveToPhotos(result)
            message="Video with HUD saved to Photos"
        } catch { message=error.localizedDescription }
    }
}
