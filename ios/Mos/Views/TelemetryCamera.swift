import AVFoundation
import MosFusion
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

    var body: some View {
        ZStack {
            CameraFeed(session:camera.session).ignoresSafeArea()
            VStack {
                HStack {
                    IQDial(score:model.live.quality?.iq,size:72)
                    if !model.usesPhone {
                        Value(title:"L / R",value:"\(Show.int(model.live.edgeLeft))° \(Show.int(model.live.edgeRight))°",size:18)
                    }
                    Value(title:"km/h",value:Show.int(model.live.speed*3.6),size:18)
                    Value(title:"G",value:Show.decimal(model.live.g),size:18)
                }.padding().instrumentCard()
                Spacer()
                Text(message.isEmpty ? "Live-HUD · Video ohne Ton" : message)
                    .padding(12).instrumentCard()
                if let original { ShareLink("Original sichern",item:original).buttonStyle(BigButtonStyle()) }
                Button(recording ? "Aufnahme beenden" : "Video starten") {
                    if recording { finish() }
                    else {
                        points=[]; scores=[]; ends=[]; message=""; original=nil
                        started=Date(); recording=true; sample(); camera.start()
                    }
                }.buttonStyle(BigButtonStyle(filled:true)).disabled(!ready || processing || !model.active)
                Button("Zurück") { dismiss() }.buttonStyle(BigButtonStyle()).disabled(recording || processing)
            }.padding()
        }
        .interactiveDismissDisabled(recording || processing)
        .onChange(of:model.live.t) { _,_ in if recording { sample() } }
        .onChange(of:model.live.turnsTotal) { _,_ in if recording { ends.append(Date().timeIntervalSince(started)) } }
        .onChange(of:model.active) { _,active in if !active && recording { finish() } }
        .task {
            guard await AVCaptureDevice.requestAccess(for:.video) else { message="Kein Kamerazugriff"; return }
            camera.finished = { url,error in
                recording=false
                guard let url else { processing=false; message=error ?? "Aufnahme fehlgeschlagen"; return }
                original=url
                Task { await burn(url) }
            }
            camera.prepare { ok in ready=ok; if !ok { message="Kamera nicht verfügbar" } }
        }
        .onDisappear { camera.finished=nil; camera.stop(close:true) }
    }
    private func sample() {
        let l = model.live
        points.append(TrackPoint(t:Date().timeIntervalSince(started),lat:0,lon:0,speed:l.speed,alt:0,
                                 edgeLeft:l.edgeLeft,edgeRight:l.edgeRight,g:l.g))
        scores.append(l.quality?.iq)
    }
    private func finish() {
        sample(); processing=true; recording=false; message="Video wird gesichert"; camera.stop()
    }
    private func burn(_ url:URL) async {
        processing=true
        defer { processing=false }
        var hud = HUDData(track:points,turnEnds:ends,t0:0,start:started,msi:nil,focus:model.mode.rawValue,focusProgress:0)
        hud.scores=scores
        do {
            let duration = try await AVURLAsset(url:url).load(.duration).seconds
            let offset = max(0,(points.last?.t ?? 0)-duration)
            let result = try await VideoOverlay.render(video:url,recorded:started,offset:offset,data:hud) { p in
                message="HUD · \(Int(p*100)) %"
            }
            defer { try? FileManager.default.removeItem(at:result) }
            try await VideoOverlay.saveToPhotos(result)
            message="Video mit HUD in Fotos gesichert"
        } catch { message=error.localizedDescription }
    }
}
