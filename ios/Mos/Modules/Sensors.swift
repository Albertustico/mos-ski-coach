import ARKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMotion
import MosCore
import Observation
import SceneKit
import SwiftData
import SwiftUI
import Vision

/// Motion sensors for the HUD, the sensor lab and the motion alarm.
@MainActor
@Observable
final class MotionFeed {
    struct Sample: Sendable { var t, ax, ay, az, gx, gy, gz, mx, my, mz, roll, pitch, yaw, grx, gry, grz: Double }
    private(set) var running = false
    private(set) var last: Sample?
    private(set) var recent: [Sample] = []
    private(set) var recorded: [Sample] = []
    private(set) var magnetic = -1
    var recording = false
    @ObservationIgnored private let m = CMMotionManager()
    @ObservationIgnored var onSample: ((Sample) -> Void)?
    var available: Bool { m.isDeviceMotionAvailable }

    func start(hz: Double = 50) {
        guard available, !running else { return }
        running = true
        m.deviceMotionUpdateInterval = 1 / hz
        let frame: CMAttitudeReferenceFrame = CMMotionManager.availableAttitudeReferenceFrames().contains(.xArbitraryCorrectedZVertical) ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical
        m.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] d, _ in
            guard let d else { return }
            let s = Sample(t: d.timestamp, ax: d.userAcceleration.x, ay: d.userAcceleration.y, az: d.userAcceleration.z, gx: d.rotationRate.x, gy: d.rotationRate.y, gz: d.rotationRate.z,
                           mx: d.magneticField.field.x, my: d.magneticField.field.y, mz: d.magneticField.field.z, roll: d.attitude.roll, pitch: d.attitude.pitch, yaw: d.attitude.yaw, grx: d.gravity.x, gry: d.gravity.y, grz: d.gravity.z)
            let q = Int(d.magneticField.accuracy.rawValue)
            MainActor.assumeIsolated { self?.add(s, q) }
        }
    }
    private func add(_ s: Sample, _ q: Int) {
        last = s; magnetic = q
        recent.append(s); if recent.count > 250 { recent.removeFirst() }
        if recording, recorded.count < 360_000 { recorded.append(s) }
        onSample?(s)
    }
    func clear() { recorded = [] }
    func stop() { guard running else { return }; running = false; recording = false; m.stopDeviceMotionUpdates() }
}

extension MotionFeed.Sample {
    /// Total load on the device in g. At rest it is 1.
    var load: Double { ((ax + grx) * (ax + grx) + (ay + gry) * (ay + gry) + (az + grz) * (az + grz)).squareRoot() }
}

struct HUDView: View {
    @Environment(Suite.self) private var suite
    @Query(filter: #Predicate<Activity> { $0.kind == "hud" }, sort: \Activity.start, order: .reverse) private var old: [Activity]
    @State private var motion = MotionFeed()
    @State private var maxG = 1.0
    @State private var announcer = SpeedAnnouncer()
    @AppStorage("hudSpeech") private var speech = false
    @State private var big = false
    private var t: Tracker { suite.tracker }
    private var on: Bool { t.active && t.mode == .hud }

    var body: some View {
        let p = suite.locator.point, v = (p?.speed ?? -1) >= 0 ? p?.speed : nil
        Screen(title: "Speed-HUD") {
            if suite.locator.denied { ErrorNote(text: "Ohne Standort gibt es kein Tempo.", settings: true) }
            Button { big = true } label: {
                Card { HStack(alignment: .firstTextBaseline) { Text(v.map { Show.int($0 * 3.6) } ?? "–").font(MosFont.number(96)).foregroundStyle(MosColor.mint).contentTransition(.numericText()); Text("km/h").font(MosFont.of(22)) }.frame(maxWidth: .infinity) }
            }.buttonStyle(.plain).accessibilityHint("Öffnet die große Anzeige")
            Card {
                StatGrid(stats: [Stat("Top", on ? Show.speed(t.stats.top) : "–"), Stat("Schnitt", on && t.elapsed > 1 ? Show.speed(t.stats.distance / t.elapsed) : "–"), Stat("Strecke", on ? Show.metres(t.stats.distance) : "–"), Stat("Änderung", on ? "\(Show.decimal(change)) m/s²" : "–"), Stat("G am Gerät", motion.last.map { String(format: "%.2f", locale: Locale(identifier: "de_DE"), $0.load) } ?? "–"), Stat("Höchste G", String(format: "%.2f", locale: Locale(identifier: "de_DE"), maxG))], size: 20)
                if on { LiveLine(values: t.speeds.map { $0 * 3.6 }).frame(height: 90) }
                if let p { Text("GPS ±\(Show.int(p.accuracy)) m").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            }
            if on {
                ElevationProfile(points: ActivityDetail.profile(t.points), axis: "Meter")
                Button("Beenden und speichern") { t.stop() }.buttonStyle(BigButtonStyle(filled: true))
            } else { Button("Aufzeichnung starten") { maxG = 1; t.start(.hud) }.buttonStyle(BigButtonStyle(filled: true)).disabled(t.active) }
            HStack { Button("G-Maximum zurücksetzen") { maxG = 1 }.buttonStyle(SmallButtonStyle()) }
            Toggle("Tempo ansagen", isOn: $speech).font(MosFont.of(16))
            Hint("Nur als Mitfahrer oder fest montiert benutzen. Es gibt keine Höchstwert-Wettbewerbe. Halte dich an die Regeln und dein Können.")
            if !old.isEmpty { SectionTitle("Archiv"); ForEach(old.prefix(15)) { ActivityRow(activity: $0) } }
        }
        .onAppear { suite.locator.start("hudview"); motion.onSample = { s in if s.load > maxG { maxG = s.load } }; motion.start(hz: 25) }
        .onDisappear { suite.locator.stop("hudview"); motion.stop() }
        .onChange(of: p?.time) { _, _ in if speech, on, let p, let s = announcer.update(speed: p.speed, accuracy: p.accuracy, t: p.time) { suite.speaker.say(s, .low, key: "speed", cooldown: 20, expires: 5) } }
        .fullScreenCover(isPresented: $big) {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack { Text(suite.locator.point.flatMap { $0.speed >= 0 ? Show.int($0.speed * 3.6) : nil } ?? "–").font(.system(size: 220, weight: .bold, design: .rounded).monospacedDigit()).minimumScaleFactor(0.3).lineLimit(1).foregroundStyle(.white); Text("km/h").font(.title).foregroundStyle(.white.opacity(0.7)) }
            }
            .onTapGesture { big = false }.accessibilityAction { big = false }.persistentSystemOverlays(.hidden)
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }.onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }
    private var change: Double { let s = t.speeds.suffix(3); guard s.count == 3, let a = s.first, let b = s.last else { return 0 }; return (b - a) / 2 }
}

struct SensorLabView: View {
    @Environment(Suite.self) private var suite
    @State private var m = MotionFeed()
    @State private var hz = 50.0
    var body: some View {
        Screen(title: "Sensorlabor") {
            if !m.available { ErrorNote(text: "Dieses Gerät hat keine Bewegungssensoren oder du bist im Simulator.") }
            Text("\(Show.int(hz)) Messungen pro Sekunde").font(MosFont.of(16))
            Slider(value: $hz, in: 10...100, step: 10).disabled(m.running).accessibilityLabel("Abtastrate")
            Button(m.running ? "Stopp" : "Start") { m.running ? m.stop() : m.start(hz: hz) }.buttonStyle(BigButtonStyle(filled: true)).disabled(!m.available)
            let r = m.recent, l = m.last
            chart("Beschleunigung ohne Schwerkraft in g", [r.map(\.ax), r.map(\.ay), r.map(\.az)], -2...2, l.map { [$0.ax, $0.ay, $0.az] })
            chart("Drehrate in Grad pro Sekunde", [r.map { $0.gx * 57.3 }, r.map { $0.gy * 57.3 }, r.map { $0.gz * 57.3 }], -360...360, l.map { [$0.gx * 57.3, $0.gy * 57.3, $0.gz * 57.3] })
            chart("Schwerkraft in g", [r.map(\.grx), r.map(\.gry), r.map(\.grz)], -1...1, l.map { [$0.grx, $0.gry, $0.grz] })
            chart("Magnetfeld in µT", [r.map(\.mx), r.map(\.my), r.map(\.mz)], -100...100, l.map { [$0.mx, $0.my, $0.mz] })
            Card {
                StatGrid(stats: [Stat("Rollen", l.map { "\(Show.int($0.roll * 57.3))°" } ?? "–"), Stat("Neigen", l.map { "\(Show.int($0.pitch * 57.3))°" } ?? "–"), Stat("Drehen", l.map { "\(Show.int($0.yaw * 57.3))°" } ?? "–"),
                                  Stat("Kompass", suite.locator.heading.map { "\(Show.int($0.magneticHeading))°" } ?? "–"), Stat("GPS", suite.locator.point.map { "±\(Show.int($0.accuracy)) m" } ?? "–"), Stat("Magnet", ["nicht kalibriert", "niedrig", "mittel", "hoch"][min(max(m.magnetic + 1, 0), 3)])], size: 18)
                if let l { Image(systemName: "ruler").font(.system(size: 60)).rotationEffect(.radians(atan2(l.grx, -l.gry))).frame(maxWidth: .infinity).foregroundStyle(MosColor.mint).accessibilityHidden(true) }
            }
            Card {
                Toggle("Rohdaten aufnehmen", isOn: $m.recording).disabled(!m.running)
                Text("\(m.recorded.count) Messungen").font(MosFont.number(16))
                if !m.recorded.isEmpty {
                    ExportButton("Als CSV exportieren") {
                        var s = "t;ax_g;ay_g;az_g;gx_rad_s;gy_rad_s;gz_rad_s;mx_uT;my_uT;mz_uT;roll;pitch;yaw;grav_x;grav_y;grav_z\n"
                        for x in m.recorded { s += [x.t, x.ax, x.ay, x.az, x.gx, x.gy, x.gz, x.mx, x.my, x.mz, x.roll, x.pitch, x.yaw, x.grx, x.gry, x.grz].map { String(format: "%.5f", $0) }.joined(separator: ";") + "\n" }
                        return try Files.write(s, as: "Sensordaten.csv")
                    }
                    Button("Aufnahme verwerfen") { m.clear() }.buttonStyle(SmallButtonStyle())
                }
            }.font(MosFont.of(16))
            Hint("iOS kalibriert die Sensoren selbst. Die Werte hier sind bereits mit der Fusion von iOS bereinigt.")
        }
        .onAppear { suite.locator.start("sensors") }
        .onDisappear { m.stop(); suite.locator.stop("sensors") }
    }
    private func chart(_ t: String, _ v: [[Double]], _ r: ClosedRange<Double>, _ now: [Double]?) -> some View {
        let c = [MosColor.mint, MosColor.violet, MosColor.warning]
        return Card {
            Text(t).font(MosFont.of(15, .semibold))
            ZStack { ForEach(0..<3, id: \.self) { i in LiveLine(values: v[i], range: r, color: c[i]) } }.frame(height: 80)
            HStack { ForEach(0..<3, id: \.self) { i in Text("\(["x", "y", "z"][i]) \(now.map { String(format: "%.2f", locale: Locale(identifier: "de_DE"), $0[i]) } ?? "–")").font(MosFont.number(14)).foregroundStyle(c[i]).frame(maxWidth: .infinity) } }
        }
    }
}

// MARK: picture lab

enum Look: String, CaseIterable, Sendable { case normal = "Normal", bright = "Aufhellen", contrast = "Kontrast", edges = "Konturen" }

/// Works on the camera queue only.
final class FrameLab: @unchecked Sendable {
    private let ctx = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var look = Look.normal, amount = 0.5
    private var seed: CGRect?
    private var request: VNTrackObjectRequest?
    private var handler = VNSequenceRequestHandler()
    private var last = 0.0

    func set(_ l: Look, _ a: Double) { lock.withLock { look = l; amount = a } }
    func track(_ r: CGRect?) { lock.withLock { seed = r; request = nil; handler = VNSequenceRequestHandler() } }

    func run(_ b: CVPixelBuffer, _ t: Double) -> (UIImage, CGRect?)? {
        let (l, a, s) = lock.withLock { let x = (look, amount, seed); seed = nil; return x }
        if let s { request = VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: s)); request?.trackingLevel = .fast }
        var box: CGRect?
        if let r = request {
            try? handler.perform([r], on: b)
            if let o = r.results?.first as? VNDetectedObjectObservation, o.confidence > 0.3 { r.inputObservation = o; box = o.boundingBox } else { request = nil }
        }
        guard t - last > 1.0 / 20 else { return nil }
        last = t
        var i = CIImage(cvPixelBuffer: b)
        let e = i.extent
        switch l {
        case .normal: break
        case .bright:
            let f = CIFilter.highlightShadowAdjust(); f.inputImage = i; f.shadowAmount = Float(a); i = f.outputImage ?? i
            let g = CIFilter.gammaAdjust(); g.inputImage = i; g.power = Float(1 - a * 0.6); i = g.outputImage ?? i
            let n = CIFilter.noiseReduction(); n.inputImage = i; n.noiseLevel = 0.03; n.sharpness = 0.4; i = n.outputImage ?? i
        case .contrast:
            let f = CIFilter.colorControls(); f.inputImage = i; f.contrast = Float(1 + a); f.saturation = 1; f.brightness = 0; i = f.outputImage ?? i
        case .edges:
            let f = CIFilter.edges(); f.inputImage = i; f.intensity = Float(1 + a * 8); i = f.outputImage ?? i
        }
        guard let c = ctx.createCGImage(i, from: e) else { return nil }
        return (UIImage(cgImage: c), box)
    }
}

struct VisionLabView: View {
    @Environment(\.modelContext) private var context
    @State private var feed = CameraFeed()
    @State private var lab = FrameLab()
    @State private var image: UIImage?
    @State private var box: CGRect?
    @State private var look = Look.normal
    @State private var amount = 0.5
    @State private var width = "20"
    @State private var away = "100"
    @State private var scale: Double?         // seen width * distance / real width
    @State private var path: [(t: Double, x: Double, y: Double)] = []
    @State private var message: String?

    var body: some View {
        Screen(title: "Bildlabor") {
            switch feed.state {
            case .denied: ErrorNote(text: "Die Kamera ist nicht erlaubt.", settings: true)
            case .failed(let t): ErrorNote(text: t)
            default:
                GeometryReader { g in
                    ZStack(alignment: .topLeading) {
                        Color.black
                        if let image { Image(uiImage: image).resizable() }
                        if let box {
                            let r = CGRect(x: box.minX * g.size.width, y: (1 - box.maxY) * g.size.height, width: box.width * g.size.width, height: box.height * g.size.height)
                            RoundedRectangle(cornerRadius: 6).stroke(MosColor.mint, lineWidth: 3).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { p in
                        let s = 0.16, a = g.size.width / g.size.height
                        path = []
                        lab.track(CGRect(x: p.x / g.size.width - s / 2, y: 1 - p.y / g.size.height - s * a / 2, width: s, height: s * a).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
                    }
                }
                .aspectRatio(9.0 / 16, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityLabel("Kamerabild. Tippe auf ein Objekt, um es zu verfolgen.")
            }
            Chips(options: Look.allCases, title: { $0.rawValue }, selection: $look)
            if look != .normal { Slider(value: $amount, in: 0...1).accessibilityLabel("Stärke") }
            HStack {
                Button("Analyse speichern") { save() }.buttonStyle(SmallButtonStyle(filled: true)).disabled(image == nil)
                Button("Verfolgung beenden") { lab.track(nil); box = nil; path = [] }.buttonStyle(SmallButtonStyle()).disabled(box == nil)
            }
            if let message { Text(message).font(MosFont.of(15)) }
            Card {
                Text("Entfernung und Tempo schätzen").font(MosFont.of(17, .semibold))
                Text("Tippe ein Objekt an, dessen Breite du kennst, und miss einmal den Abstand nach.").font(MosFont.of(15))
                HStack { Field("Breite in cm", text: $width, keyboard: .decimalPad); Field("Abstand in cm", text: $away, keyboard: .decimalPad) }
                Button("Kalibrieren") { if let box, let w = MoneyText.number(width), let d = MoneyText.number(away), w > 0, d > 0 { scale = box.width * d / w } }.buttonStyle(SmallButtonStyle()).disabled(box == nil)
                if let scale, let box, let w = MoneyText.number(width), w > 0, box.width > 0 {
                    StatGrid(stats: [Stat("Abstand etwa", "\(Show.int(scale * w / box.width)) cm"), Stat("Tempo quer etwa", speed(w / box.width).map { "\(Show.decimal($0 * 0.036)) km/h" } ?? "–")], size: 22)
                }
                Hint("Grobe Schätzung. Sie stimmt nur, wenn der Rahmen das Objekt genau umschließt und es sich quer zur Kamera bewegt.")
            }
            Hint("Die Filter hellen ein normales Kamerabild auf. Das ist keine Nachtsicht und keine Wärmebildkamera.")
        }
        .task {
            let l = lab
            await feed.start { b, t in
                guard let r = l.run(b, t) else { return }
                DispatchQueue.main.async {
                    image = r.0; box = r.1
                    if let x = r.1 { path.append((t, x.midX, x.midY)); if path.count > 20 { path.removeFirst() } }
                }
            }
        }
        .onChange(of: look) { _, _ in lab.set(look, amount) }
        .onChange(of: amount) { _, _ in lab.set(look, amount) }
        .onDisappear { feed.stop() }
    }
    /// cm/s. `full` = width of the whole picture in cm at this distance.
    private func speed(_ full: Double) -> Double? {
        guard path.count > 8, let a = path.first, let b = path.last, b.t > a.t else { return nil }
        let dx = (b.x - a.x) * full, dy = (b.y - a.y) * full * 16 / 9
        return (dx * dx + dy * dy).squareRoot() / (b.t - a.t)
    }
    private func save() {
        guard let image else { return }
        let pic = UIGraphicsImageRenderer(size: image.size).image { c in
            image.draw(at: .zero)
            if let box { UIColor.systemTeal.setStroke(); c.cgContext.setLineWidth(6); c.cgContext.stroke(CGRect(x: box.minX * image.size.width, y: (1 - box.maxY) * image.size.height, width: box.width * image.size.width, height: box.height * image.size.height)) }
        }
        guard let f = try? Files.save(PDFMaker.make([pic]), ext: "pdf") else { message = "Speichern hat nicht geklappt."; return }
        context.add(Doc(title: "Bildanalyse \(Show.clock(Date()))", type: "pdf", file: f, source: "Bildlabor, Filter \(look.rawValue)", folder: "Bildlabor"))
        message = "In den Dokumenten gespeichert."
    }
}

// MARK: AR measuring

struct MeasureView: View {
    @State private var ar = ARMeasure()
    @State private var copied = false
    var body: some View {
        Screen(title: "AR-Messen") {
            if !ARWorldTrackingConfiguration.isSupported { EmptyNote(icon: "ruler", title: "AR ist hier nicht verfügbar", text: "Das Messen braucht ein echtes iPhone oder iPad mit Kamera.") } else {
                ARMeasureStage(model: ar).aspectRatio(3.0 / 4, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).overlay { Image(systemName: "plus").font(.system(size: 30, weight: .light)).foregroundStyle(.white).shadow(radius: 3) }
                Text(ar.hint).font(MosFont.of(15)).foregroundStyle(MosColor.secondary)
                HStack {
                    Button("Punkt setzen") { ar.add() }.buttonStyle(BigButtonStyle(filled: true))
                    Button("Neu") { ar.clear() }.buttonStyle(BigButtonStyle())
                }
                if !ar.lengths.isEmpty {
                    Card {
                        ForEach(Array(ar.lengths.enumerated()), id: \.offset) { i, l in HStack { Text("Strecke \(i + 1)"); Spacer(); Text("\(Show.decimal(l * 100)) cm").font(MosFont.number(20)) }.font(MosFont.of(16)) }
                        if ar.lengths.count > 1 { HStack { Text("Zusammen"); Spacer(); Text(String(format: "%.2f m", locale: Locale(identifier: "de_DE"), ar.lengths.reduce(0, +))).font(MosFont.number(20)) }.font(MosFont.of(16)) }
                        if let a = ar.area { HStack { Text("Fläche, wenn geschlossen"); Spacer(); Text(String(format: "%.2f m²", locale: Locale(identifier: "de_DE"), a)).font(MosFont.number(20)) }.font(MosFont.of(16)) }
                    }
                }
                Hint("Ohne LiDAR schätzt die Kamera die Tiefe. Rechne mit einigen Zentimetern Fehler, bei glatten oder dunklen Flächen mit mehr. Zum Sägen oder Bohren nimm ein Maßband.")
            }
        }
    }
}

@MainActor
@Observable
final class ARMeasure: NSObject {
    private(set) var points: [SIMD3<Float>] = []
    private(set) var hint = "Bewege das iPhone langsam, damit es Flächen erkennt."
    @ObservationIgnored fileprivate weak var view: ARSCNView?
    @ObservationIgnored private var nodes: [SCNNode] = []
    var lengths: [Double] { zip(points, points.dropFirst()).map { Double(simd_distance($0, $1)) } }
    /// Area of the polygon on the floor.
    var area: Double? {
        guard points.count > 2 else { return nil }
        var s: Float = 0
        for i in points.indices { let a = points[i], b = points[(i + 1) % points.count]; s += a.x * b.z - b.x * a.z }
        return Double(abs(s) / 2)
    }
    func add() {
        guard let view else { return }
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let q = view.raycastQuery(from: c, allowing: .estimatedPlane, alignment: .any), let r = view.session.raycast(q).first else { hint = "Hier ist noch keine Fläche erkannt. Bewege das iPhone langsam weiter."; return }
        let p = SIMD3<Float>(r.worldTransform.columns.3.x, r.worldTransform.columns.3.y, r.worldTransform.columns.3.z)
        points.append(p)
        let n = SCNNode(geometry: SCNSphere(radius: 0.008))
        n.geometry?.firstMaterial?.diffuse.contents = UIColor.systemTeal
        n.simdPosition = p
        view.scene.rootNode.addChildNode(n); nodes.append(n)
        if points.count > 1 {
            let a = points[points.count - 2], d = simd_distance(a, p)
            let l = SCNNode(geometry: SCNCylinder(radius: 0.003, height: CGFloat(d)))
            l.geometry?.firstMaterial?.diffuse.contents = UIColor.white
            l.simdPosition = (a + p) / 2
            if d > 0.001 { l.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(p - a)) }
            view.scene.rootNode.addChildNode(l); nodes.append(l)
        }
        hint = points.count == 1 ? "Ziele auf den nächsten Punkt." : "Weitere Punkte ergeben einen Streckenzug."
        Haptic.tap()
    }
    func clear() { points = []; nodes.forEach { $0.removeFromParentNode() }; nodes = [] }
}

struct ARMeasureStage: UIViewRepresentable {
    var model: ARMeasure
    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView()
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal, .vertical]
        v.session.run(c)
        v.autoenablesDefaultLighting = true
        model.view = v
        return v
    }
    func updateUIView(_ v: ARSCNView, context: Context) {}
    static func dismantleUIView(_ v: ARSCNView, coordinator: ()) { v.session.pause() }
}
