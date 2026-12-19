import Accelerate
import AVFoundation
import MosCore
import Observation
import SwiftData
import SwiftUI

/// Magnitude spectrum with a Hann window, in dBFS.
final class Spectrum: @unchecked Sendable {
    let size: Int
    private let half: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup?
    private var window: [Float]
    init(size n: Int = 4096) {
        size = n; half = n / 2
        log2n = vDSP_Length(log2(Float(n)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
    }
    deinit { if let setup { vDSP_destroy_fftsetup(setup) } }

    /// `x` needs at least `size` values.
    func run(_ x: [Float]) -> [Float] {
        guard let setup, x.count >= size else { return [] }
        var w = [Float](repeating: 0, count: size)
        vDSP_vmul(x, 1, window, 1, &w, 1, vDSP_Length(size))
        var re = [Float](repeating: 0, count: half), im = re, mag = re
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                guard let rb = r.baseAddress, let ib = i.baseAddress else { return }
                var s = DSPSplitComplex(realp: rb, imagp: ib)
                w.withUnsafeBufferPointer { p in
                    p.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &s, 1, vDSP_Length(half)) }
                }
                vDSP_fft_zrip(setup, &s, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&s, 1, &mag, 1, vDSP_Length(half))
            }
        }
        // 1/N for the packed real transform, the Hann window is already normalised
        var scale = 1 / Float(size)
        vDSP_vsmul(mag, 1, &scale, &mag, 1, vDSP_Length(half))
        return mag.map { max(20 * log10(max($0, 1e-7)), -120) }
    }
}

/// Microphone with analysis. Used by the lab and by the tuner.
@MainActor
@Observable
final class Meter {
    private(set) var running = false
    private(set) var spectrum: [Float] = []
    private(set) var wave: [Float] = []
    private(set) var rms = -120.0
    private(set) var peak = -120.0
    private(set) var hold = -120.0
    private(set) var pitch: Double?
    private(set) var rate = 48000.0
    private(set) var rows: [[Float]] = []          // spectrogram, newest last, 48 bands
    private(set) var levels: [Double] = []
    private(set) var problem: String?
    private(set) var file: URL?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var writer: Writer?

    private final class Work: @unchecked Sendable {
        let fft = Spectrum()
        var ring: [Float] = []
    }

    func start(record: Bool = false) async {
        guard !running else { return }
        guard await AudioHub.microphone() else { problem = "Das Mikrofon ist nicht erlaubt."; return }
        problem = nil; file = nil; rows = []; levels = []; hold = -120
        do {
            try AudioHub.shared.acquire(.measure)
            let node = engine.inputNode, f = node.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { AudioHub.shared.release(.measure); problem = "Kein Mikrofon verfügbar."; return }
            rate = f.sampleRate
            if record {
                let u = Files.temporary("Messung.m4a")
                writer = Writer(try AVAudioFile(forWriting: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: f.channelCount]))
                file = u
            }
            let work = Work(), w = writer, rate = f.sampleRate
            Tap.install(node, size: 2048) { [weak self] b in
                w?.write(b)
                guard let c = b.floatChannelData?[0] else { return }
                let x = Array(UnsafeBufferPointer(start: c, count: Int(b.frameLength)))
                work.ring.append(contentsOf: x)
                if work.ring.count > work.fft.size { work.ring.removeFirst(work.ring.count - work.fft.size) }
                let s = work.fft.run(work.ring), top = Double(x.map(abs).max() ?? 0), r = Tap.level(b)
                let p = r > 0.003 ? AudioMath.pitch(work.ring.suffix(4096).map { $0 }, rate: rate) : nil
                let small = stride(from: 0, to: x.count, by: max(x.count / 256, 1)).map { x[$0] }
                DispatchQueue.main.async { self?.show(s, small, r, top, p) }
            }
            engine.prepare()
            try engine.start()
            running = true
        } catch {
            AudioHub.shared.release(.measure)
            problem = error.localizedDescription
        }
    }

    private func show(_ s: [Float], _ w: [Float], _ r: Double, _ p: Double, _ f: Double?) {
        guard running else { return }
        rms = AudioMath.dbfs(r); peak = AudioMath.dbfs(p); hold = max(hold, peak)
        wave = w; pitch = f
        levels.append(rms)
        if levels.count > 600 { levels.removeFirst() }
        guard !s.isEmpty else { return }
        spectrum = s
        rows.append(Self.bands(s, rate: rate, count: 48))
        if rows.count > 120 { rows.removeFirst() }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer?.close(); writer = nil
        AudioHub.shared.release(.measure)
    }

    /// Bands with equal musical width from 40 Hz to 18 kHz, loudest value in each.
    nonisolated static func bands(_ s: [Float], rate: Double, count: Int) -> [Float] {
        let hz = rate / 2 / Double(max(s.count, 1)), lo = log(40.0), hi = log(min(18000, rate / 2))
        return (0..<count).map { i in
            let a = Int(exp(lo + (hi - lo) * Double(i) / Double(count)) / hz), b = Int(exp(lo + (hi - lo) * Double(i + 1) / Double(count)) / hz)
            let r = min(a, s.count - 1)...min(max(a, b), s.count - 1)
            return s[r].max() ?? -120
        }
    }
    var loudest: Double? { spectrum.indices.max { spectrum[$0] < spectrum[$1] }.map { Double($0) * rate / 2 / Double(spectrum.count) } }
}

struct AudioLabView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Activity> { $0.kind == "level" }, sort: \Activity.start, order: .reverse) private var old: [Activity]
    @State private var m = Meter()
    @State private var record = false
    @State private var began = Date()

    var body: some View {
        Screen(title: "Audio-Labor") {
            if let p = m.problem { ErrorNote(text: p, settings: true) }
            Card {
                Text("Spektrum").font(MosFont.of(16, .semibold))
                bars(Meter.bands(m.spectrum.isEmpty ? [Float](repeating: -120, count: 2048) : m.spectrum, rate: m.rate, count: 48)).frame(height: 160)
                HStack { Text("40 Hz"); Spacer(); Text("850 Hz"); Spacer(); Text("18 kHz") }.font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
                StatGrid(stats: [Stat("Pegel", "\(Show.int(m.rms)) dBFS"), Stat("Spitze", "\(Show.int(m.peak)) dBFS"), Stat("Maximum", "\(Show.int(m.hold)) dBFS"), Stat("Stärkste Frequenz", m.loudest.map { "\(Show.int($0)) Hz" } ?? "–"),
                                  Stat("Grundton", m.pitch.map { "\(AudioMath.note($0).name) · \(Show.int($0)) Hz" } ?? "–")], size: 18)
            }
            Card { Text("Wellenform").font(MosFont.of(16, .semibold)); LiveLine(values: m.wave.map(Double.init), range: -0.5...0.5).frame(height: 90) }
            Card { Text("Spektrogramm").font(MosFont.of(16, .semibold)); spectrogram.frame(height: 150) }
            Card { Text("Pegelverlauf").font(MosFont.of(16, .semibold)); LiveLine(values: m.levels, range: -80...0).frame(height: 70) }
            Toggle("Dabei aufnehmen", isOn: $record).font(MosFont.of(16)).disabled(m.running)
            Button(m.running ? "Messung beenden" : "Messung starten") { m.running ? finish() : start() }.buttonStyle(BigButtonStyle(filled: true))
            if let f = m.file, !m.running { ShareLink(item: f) { Label("Aufnahme teilen", systemImage: "square.and.arrow.up") }.buttonStyle(SmallButtonStyle()) }
            Hint("dBFS ist der Pegel im Gerät. Ohne geeichtes Mikrofon lässt sich daraus kein Schalldruck in dB(A) angeben.")
            if !old.isEmpty {
                SectionTitle("Frühere Messungen")
                ForEach(old.prefix(10)) { a in Text("\(Show.due(a.start)) \(Show.clock(a.start)) · \(a.title)").font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
                ExportButton("Messungen als CSV") { try Files.write("Zeit;Dauer_s;Mittel_dBFS;Notiz\n" + old.map { CSV.line([ISO8601DateFormatter().string(from: $0.start), Show.int($0.duration), Show.decimal($0.value), $0.title]) }.joined(separator: "\n"), as: "Messungen.csv") }
            }
        }
        .onDisappear { if m.running { finish() } }
    }
    private func start() { began = Date(); let r = record; Task { await m.start(record: r) } }
    private func finish() {
        let l = m.levels, top = m.hold
        m.stop()
        guard !l.isEmpty else { return }
        let mean = l.reduce(0, +) / Double(l.count)
        context.add(Activity(kind: "level", title: "Mittel \(Show.int(mean)) dBFS, Spitze \(Show.int(top)) dBFS", start: began, duration: -began.timeIntervalSinceNow, value: mean))
    }
    private func bars(_ b: [Float]) -> some View {
        let c = MosColor.mint
        return Canvas { ctx, s in
            let w = s.width / CGFloat(b.count)
            for (i, v) in b.enumerated() {
                let h = CGFloat(min(max((v + 100) / 100, 0), 1)) * s.height
                ctx.fill(Path(CGRect(x: CGFloat(i) * w + 1, y: s.height - h, width: w - 2, height: h)), with: .color(c))
            }
        }.accessibilityLabel("Frequenzspektrum")
    }
    private var spectrogram: some View {
        let r = m.rows, c = MosColor.mint
        return Canvas { ctx, s in
            guard let n = r.first?.count else { return }
            let w = s.width / 120, h = s.height / CGFloat(n)
            for (x, row) in r.enumerated() {
                for (y, v) in row.enumerated() where v > -90 {
                    ctx.fill(Path(CGRect(x: CGFloat(x) * w, y: s.height - CGFloat(y + 1) * h, width: w + 0.5, height: h + 0.5)), with: .color(c.opacity(Double(min((v + 90) / 70, 1)))))
                }
            }
        }.accessibilityLabel("Spektrogramm")
    }
}

// MARK: hearing monitor

/// Microphone to headphones. Only with headphones, otherwise there is feedback.
@MainActor
@Observable
final class HearingMonitor {
    private(set) var running = false
    private(set) var level = -120.0
    private(set) var problem: String?
    var gain = 1.0 { didSet { update() } }
    var speech = false { didSet { update() } }
    var bass = 0.0 { didSet { update() } }
    var treble = 0.0 { didSet { update() } }
    var gate = -70.0
    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private let eq = AVAudioUnitEQ(numberOfBands: 4)
    @ObservationIgnored private let mixer = AVAudioMixerNode()
    @ObservationIgnored private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))

    func start() async {
        guard !running else { return }
        guard await AudioHub.microphone() else { problem = "Das Mikrofon ist nicht erlaubt."; return }
        problem = nil
        do {
            try AudioHub.shared.acquire(.monitor)
            guard AudioHub.shared.headphones else {
                AudioHub.shared.release(.monitor)
                problem = "Verbinde zuerst Kopfhörer. Über den Lautsprecher würde es pfeifen."
                return
            }
            engine = AVAudioEngine()
            let node = engine.inputNode, f = node.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { AudioHub.shared.release(.monitor); problem = "Kein Mikrofon verfügbar."; return }
            for n in [eq, mixer, limiter] as [AVAudioNode] { engine.attach(n) }
            engine.connect(node, to: eq, format: f)
            engine.connect(eq, to: mixer, format: f)
            engine.connect(mixer, to: limiter, format: f)
            engine.connect(limiter, to: engine.mainMixerNode, format: f)
            engine.mainMixerNode.outputVolume = 0.8
            update()
            Tap.install(node, size: 1024) { [weak self] b in
                let l = AudioMath.dbfs(Tap.level(b))
                DispatchQueue.main.async { self?.heard(l) }
            }
            engine.prepare()
            try engine.start()
            AudioHub.shared.headphonesLost["monitor"] = { [weak self] in self?.stop(); self?.problem = "Kopfhörer getrennt, deshalb gestoppt." }
            AudioHub.shared.interruptions["monitor"] = { [weak self] ended in if !ended { self?.stop() } }
            running = true
        } catch { AudioHub.shared.release(.monitor); problem = error.localizedDescription }
    }
    private func heard(_ l: Double) {
        guard running else { return }
        level = l
        // noise gate: quiet sounds fade out
        mixer.outputVolume = l < gate ? max(mixer.outputVolume - 0.15, 0) : Float(gain)
    }
    private func update() {
        let set: [(AVAudioUnitEQFilterType, Float, Float, Bool)] = [(.highPass, 180, 0, !speech), (.parametric, 2500, speech ? 6 : 0, !speech), (.lowShelf, 200, Float(bass), bass == 0), (.highShelf, 5000, Float(treble), treble == 0)]
        for (b, s) in zip(eq.bands, set) { b.filterType = s.0; b.frequency = s.1; b.gain = s.2; b.bandwidth = 1.2; b.bypass = s.3 }
        mixer.outputVolume = Float(gain)
    }
    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        for n in [eq, mixer, limiter] as [AVAudioNode] { engine.detach(n) }
        AudioHub.shared.headphonesLost["monitor"] = nil
        AudioHub.shared.interruptions["monitor"] = nil
        AudioHub.shared.release(.monitor)
        level = -120
    }
}

struct MonitorView: View {
    @State private var m = HearingMonitor()
    var body: some View {
        Screen(title: "Hörmonitor") {
            if let p = m.problem { ErrorNote(text: p) }
            Button(m.running ? "Sofort stoppen" : "Starten") { m.running ? m.stop() : { Task { await m.start() } }() }.buttonStyle(BigButtonStyle(filled: !m.running))
            Card {
                Value(title: "Eingang", value: "\(Show.int(m.level)) dBFS", size: 30)
                ProgressView(value: min(max((m.level + 90) / 90, 0), 1))
                line("Verstärkung", $m.gain, 0...4, "\(Show.decimal(m.gain))×")
                Toggle("Sprache hervorheben", isOn: $m.speech)
                line("Tiefen", $m.bass, -12...12, "\(Show.int(m.bass)) dB")
                line("Höhen", $m.treble, -12...12, "\(Show.int(m.treble)) dB")
                line("Rauschsperre", $m.gate, -100 ... -30, "\(Show.int(m.gate)) dBFS")
            }
            .font(MosFont.of(16))
            Hint("Beginne leise. Ein Begrenzer fängt laute Spitzen ab, schützt aber nicht sicher vor Lärm. MO'S ist kein Hörgerät. Über Bluetooth kommt der Ton deutlich verzögert.")
            Hint("Höre niemanden heimlich ab. Die Funktion läuft nur, solange diese Seite offen ist, und speichert nichts.")
        }
        .onDisappear { m.stop() }
    }
    private func line(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ s: String) -> some View {
        VStack(alignment: .leading) { HStack { Text(t); Spacer(); Text(s).font(MosFont.number(15)) }; Slider(value: v, in: r).accessibilityLabel(t) }
    }
}

// MARK: voice studio

enum VoiceEffect: String, CaseIterable { case none = "Ohne", echo = "Echo", hall = "Halle", radio = "Funkgerät", robot = "Roboter" }

/// Records the own voice and renders it with effects. Nothing imitates other people.
@MainActor
@Observable
final class VoiceStudio {
    private(set) var recording = false
    private(set) var busy = false
    private(set) var original: String?
    private(set) var result: String?
    private(set) var problem: String?
    private(set) var level = 0.0
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var writer: Writer?

    func record() async {
        guard await AudioHub.microphone() else { problem = "Das Mikrofon ist nicht erlaubt."; return }
        problem = nil
        do {
            try AudioHub.shared.acquire(.record)
            let node = engine.inputNode, f = node.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { AudioHub.shared.release(.record); problem = "Kein Mikrofon verfügbar."; return }
            discard()
            let name = UUID().uuidString + ".caf"
            let w = Writer(try AVAudioFile(forWriting: Files.url(name), settings: f.settings))
            writer = w; original = name
            Tap.install(node, size: 2048) { [weak self] b in
                w.write(b)
                let l = Tap.level(b)
                DispatchQueue.main.async { self?.level = l }
            }
            engine.prepare(); try engine.start()
            recording = true
        } catch { AudioHub.shared.release(.record); problem = error.localizedDescription }
    }
    func stop() {
        guard recording else { return }
        recording = false
        engine.inputNode.removeTap(onBus: 0); engine.stop()
        writer?.close(); writer = nil
        AudioHub.shared.release(.record)
    }
    func discard() { Files.delete(original); Files.delete(result); original = nil; result = nil }

    func render(pitch: Double, tempo: Double, bass: Double, treble: Double, effect: VoiceEffect) async {
        guard let original else { return }
        busy = true; problem = nil
        let from = Files.url(original), name = UUID().uuidString + ".m4a"
        do {
            try await Task.detached { try Self.render(from, Files.url(name), pitch, tempo, bass, treble, effect) }.value
            Files.delete(result)
            result = name
        } catch { problem = "Der Effekt ließ sich nicht berechnen: \(error.localizedDescription)" }
        busy = false
    }

    nonisolated private static func render(_ from: URL, _ to: URL, _ pitch: Double, _ tempo: Double, _ bass: Double, _ treble: Double, _ effect: VoiceEffect) throws {
        let file = try AVAudioFile(forReading: from), f = file.processingFormat
        let e = AVAudioEngine(), player = AVAudioPlayerNode(), shift = AVAudioUnitTimePitch(), eq = AVAudioUnitEQ(numberOfBands: 2)
        shift.pitch = Float(pitch * 100); shift.rate = Float(tempo)
        for (b, x) in zip(eq.bands, [(AVAudioUnitEQFilterType.lowShelf, Float(200), Float(bass)), (.highShelf, 4500, Float(treble))]) { b.filterType = x.0; b.frequency = x.1; b.gain = x.2; b.bypass = false }
        var chain: [AVAudioNode] = [player, shift, eq]
        switch effect {
        case .none: break
        case .echo: let d = AVAudioUnitDelay(); d.delayTime = 0.28; d.feedback = 35; d.wetDryMix = 35; chain.append(d)
        case .hall: let r = AVAudioUnitReverb(); r.loadFactoryPreset(.largeHall2); r.wetDryMix = 40; chain.append(r)
        case .radio: let d = AVAudioUnitDistortion(); d.loadFactoryPreset(.speechRadioTower); d.wetDryMix = 55; chain.append(d)
        case .robot: let d = AVAudioUnitDistortion(); d.loadFactoryPreset(.speechCosmicInterference); d.wetDryMix = 45; chain.append(d)
        }
        for n in chain { e.attach(n) }
        for (a, b) in zip(chain, chain.dropFirst()) { e.connect(a, to: b, format: f) }
        if let last = chain.last { e.connect(last, to: e.mainMixerNode, format: f) }
        try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
        try e.start()
        player.scheduleFile(file, at: nil)
        player.play()
        guard let buffer = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 4096) else { throw CocoaError(.fileWriteUnknown) }
        let out = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: f.channelCount])
        let total = AVAudioFramePosition(Double(file.length) / tempo + f.sampleRate * (effect == .none ? 0.2 : 1.5))
        while e.manualRenderingSampleTime < total {
            let n = AVAudioFrameCount(min(4096, total - e.manualRenderingSampleTime))
            switch try e.renderOffline(n, to: buffer) {
            case .success: try out.write(from: buffer)
            case .error: throw CocoaError(.fileWriteUnknown)
            default: continue
            }
        }
        player.stop(); e.stop()
    }
}

struct StudioView: View {
    @Environment(\.modelContext) private var context
    @State private var s = VoiceStudio()
    @State private var player = FilePlayer()
    @State private var pitch = 0.0
    @State private var tempo = 1.0
    @State private var bass = 0.0
    @State private var treble = 0.0
    @State private var effect = VoiceEffect.none
    @State private var saved = false

    var body: some View {
        Screen(title: "Stimmenstudio") {
            if let p = s.problem { ErrorNote(text: p) }
            Button(s.recording ? "Aufnahme beenden" : s.original == nil ? "Stimme aufnehmen" : "Neu aufnehmen") { s.recording ? s.stop() : { player.stop(); saved = false; Task { await s.record() } }() }.buttonStyle(BigButtonStyle(filled: true))
            if s.recording { ProgressView(value: min(s.level * 4, 1)) }
            if let o = s.original, !s.recording {
                Card {
                    slider("Tonhöhe", $pitch, -12...12, "\(Show.int(pitch)) Halbtöne")
                    slider("Tempo", $tempo, 0.5...2, "\(Show.decimal(tempo))×")
                    slider("Tiefen", $bass, -12...12, "\(Show.int(bass)) dB")
                    slider("Höhen", $treble, -12...12, "\(Show.int(treble)) dB")
                    Chips(options: VoiceEffect.allCases, title: { $0.rawValue }, selection: $effect)
                }
                Button(s.busy ? "Wird berechnet" : "Effekt anwenden") { saved = false; Task { await s.render(pitch: pitch, tempo: tempo, bass: bass, treble: treble, effect: effect) } }.buttonStyle(BigButtonStyle(filled: true)).disabled(s.busy)
                HStack {
                    Button(player.playing && player.name == o ? "Stopp" : "Vorher") { player.toggle(o) }.buttonStyle(SmallButtonStyle())
                    if let r = s.result {
                        Button(player.playing && player.name == r ? "Stopp" : "Nachher") { player.toggle(r) }.buttonStyle(SmallButtonStyle())
                        ShareLink(item: Files.url(r)) { Image(systemName: "square.and.arrow.up") }.buttonStyle(SmallButtonStyle()).accessibilityLabel("Teilen")
                        Button(saved ? "Im Archiv" : "Ins Archiv") {
                            if let copy = try? Files.adopt(Files.url(r)) { context.add(Doc(title: "Stimme \(Show.clock(Date()))", type: "audio", file: copy, source: "Stimmenstudio")); saved = true }
                        }.buttonStyle(SmallButtonStyle()).disabled(saved)
                    }
                }
            }
            Hint("Nimm nur deine eigene Stimme auf oder frage vorher. Gib dich mit einer veränderten Stimme nicht als jemand anderes aus.")
        }
        .onDisappear { s.stop(); player.stop(); s.discard() }
    }
    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ x: String) -> some View {
        VStack(alignment: .leading) { HStack { Text(t); Spacer(); Text(x).font(MosFont.number(15)) }; Slider(value: v, in: r).accessibilityLabel(t) }.font(MosFont.of(16))
    }
}

// MARK: music

struct MusicView: View {
    @State private var part = 0
    var body: some View {
        Screen(title: "Musiktraining") {
            Picker("Bereich", selection: $part) { Text("Metronom").tag(0); Text("Stimmgerät").tag(1); Text("Üben").tag(2) }.pickerStyle(.segmented)
            switch part {
            case 0: MetronomeView()
            case 1: TunerView()
            default: LoopView()
            }
        }
    }
}

/// Beats are scheduled on the audio clock, so they do not depend on the screen.
@MainActor
@Observable
final class Metronome {
    private(set) var running = false
    private(set) var beat = 0
    var bpm = 100.0
    var bar = 4
    @ObservationIgnored private var high: AVAudioPlayer?
    @ObservationIgnored private var low: AVAudioPlayer?
    @ObservationIgnored private var pool: [AVAudioPlayer] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    func start() {
        guard !running, (try? AudioHub.shared.acquire(.playback)) != nil else { return }
        // several players, because a player cannot be planned again while it sounds
        pool = (0..<4).flatMap { _ in [Tone.player(1600, seconds: 0.04), Tone.player(1000, seconds: 0.04)].compactMap { $0 } }
        guard let clock = pool.first, pool.count == 8 else { AudioHub.shared.release(.playback); return }
        running = true
        task = Task {
            var next = clock.deviceCurrentTime + 0.15, n = 0
            while !Task.isCancelled {
                let p = pool[(n % 4) * 2 + (n % max(bar, 1) == 0 ? 0 : 1)]
                p.currentTime = 0
                p.play(atTime: next)
                let wait = next - clock.deviceCurrentTime
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                beat = n % max(bar, 1)
                n += 1
                next += 60 / bpm
            }
        }
    }
    func stop() { guard running else { return }; running = false; task?.cancel(); pool.forEach { $0.stop() }; pool = []; AudioHub.shared.release(.playback) }
}

struct MetronomeView: View {
    @State private var m = Metronome()
    @State private var taps: [Double] = []
    var body: some View {
        Card {
            Text("\(Show.int(m.bpm)) BPM").font(MosFont.number(48)).foregroundStyle(MosColor.mint)
            HStack { ForEach(0..<m.bar, id: \.self) { i in Circle().fill(m.running && m.beat == i ? MosColor.mint : MosColor.elevated).frame(width: 22, height: 22) } }.accessibilityHidden(true)
            Slider(value: $m.bpm, in: 40...220, step: 1).accessibilityLabel("Tempo")
            Stepper("\(m.bar) Schläge pro Takt", value: $m.bar, in: 1...7).font(MosFont.of(16))
            Button(m.running ? "Stopp" : "Start") { m.running ? m.stop() : m.start() }.buttonStyle(BigButtonStyle(filled: true))
            Button("Tempo tippen") {
                let t = ProcessInfo.processInfo.systemUptime
                if let l = taps.last, t - l > 2.5 { taps = [] }
                taps.append(t); if taps.count > 8 { taps.removeFirst() }
                if let b = AudioMath.tempo(taps: taps) { m.bpm = min(max(b.rounded(), 40), 220) }
            }.buttonStyle(BigButtonStyle())
        }
        .onDisappear { m.stop() }
    }
}

struct TunerView: View {
    @State private var m = Meter()
    var body: some View {
        Card {
            if let p = m.problem { ErrorNote(text: p) }
            if let f = m.pitch {
                let n = AudioMath.note(f)
                Text(n.name).font(MosFont.number(72)).foregroundStyle(abs(n.cents) < 5 ? MosColor.mint : MosColor.text).frame(maxWidth: .infinity)
                Text("\(Show.decimal(f)) Hz · \(n.cents >= 0 ? "+" : "")\(Show.int(n.cents)) Cent").font(MosFont.number(17)).frame(maxWidth: .infinity)
                GeometryReader { g in
                    ZStack { Capsule().fill(MosColor.elevated); Rectangle().fill(MosColor.secondary).frame(width: 2); Circle().fill(MosColor.mint).frame(width: 16).offset(x: g.size.width / 2 * n.cents / 50) }
                }.frame(height: 18)
            } else { Text(m.running ? "Spiel oder sing einen Ton" : "Bereit").font(MosFont.of(20, .semibold)).frame(maxWidth: .infinity, minHeight: 110) }
            Button(m.running ? "Stopp" : "Stimmgerät starten") { m.running ? m.stop() : { Task { await m.start() } }() }.buttonStyle(BigButtonStyle(filled: true))
        }
        .onDisappear { m.stop() }
    }
}

/// Practise with own files: slower without changing the pitch, A-B loop.
@MainActor
@Observable
final class Looper {
    private(set) var playing = false
    private(set) var name: String?
    private(set) var length = 0.0
    private(set) var problem: String?
    var a = 0.0
    var b = 0.0
    var rate = 1.0 { didSet { shift.rate = Float(rate) } }
    var pitch = 0.0 { didSet { shift.pitch = Float(pitch * 100) } }
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let player = AVAudioPlayerNode()
    @ObservationIgnored private let shift = AVAudioUnitTimePitch()
    @ObservationIgnored private var file: AVAudioFile?
    init() { engine.attach(player); engine.attach(shift) }

    func open(_ u: URL) {
        stop()
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        do {
            let copy = Files.temporary("loop." + u.pathExtension)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: u, to: copy)
            let f = try AVAudioFile(forReading: copy)
            file = f
            length = Double(f.length) / f.processingFormat.sampleRate
            a = 0; b = length; name = u.lastPathComponent; problem = nil
            engine.connect(player, to: shift, format: f.processingFormat)
            engine.connect(shift, to: engine.mainMixerNode, format: f.processingFormat)
        } catch { problem = "Diese Datei lässt sich nicht abspielen. Geschützte Musik aus Apple Music geht nicht." }
    }
    func play() {
        guard let f = file, !playing else { return }
        do { try AudioHub.shared.acquire(.playback) } catch { problem = error.localizedDescription; return }
        do { try engine.start() } catch { AudioHub.shared.release(.playback); problem = error.localizedDescription; return }
        playing = true
        loop(f); loop(f)        // one part ahead, so there is no gap
        player.play()
    }
    private func loop(_ f: AVAudioFile) {
        let r = f.processingFormat.sampleRate, from = AVAudioFramePosition(min(a, b) * r), n = AVAudioFrameCount(max(abs(b - a), 0.3) * r)
        let count = min(n, AVAudioFrameCount(max(f.length - from, 0)))
        guard count > 0 else { stop(); return }
        player.scheduleSegment(f, startingFrame: from, frameCount: count, at: nil) { DispatchQueue.main.async { [weak self] in if let self, self.playing { self.loop(f) } } }
    }
    func stop() { guard playing else { return }; playing = false; player.stop(); engine.stop(); AudioHub.shared.release(.playback) }
}

struct LoopView: View {
    @State private var l = Looper()
    @State private var pick = false
    var body: some View {
        Card {
            Button("Eigene Audiodatei wählen") { pick = true }.buttonStyle(BigButtonStyle(filled: l.name == nil))
            if let p = l.problem { ErrorNote(text: p) }
            if let n = l.name {
                Text(n).font(MosFont.of(16, .semibold))
                row("Tempo", "\(Show.int(l.rate * 100)) %"); Slider(value: $l.rate, in: 0.4...1.5).accessibilityLabel("Tempo")
                row("Tonhöhe", "\(Show.int(l.pitch)) Halbtöne"); Slider(value: $l.pitch, in: -7...7, step: 1).accessibilityLabel("Tonhöhe")
                row("Anfang", Show.time(l.a)); Slider(value: $l.a, in: 0...max(l.length, 1)).accessibilityLabel("Anfang")
                row("Ende", Show.time(l.b)); Slider(value: $l.b, in: 0...max(l.length, 1)).accessibilityLabel("Ende")
                Button(l.playing ? "Stopp" : "Schleife spielen") { l.playing ? l.stop() : l.play() }.buttonStyle(BigButtonStyle(filled: true))
            }
        }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.audio]) { if case .success(let u) = $0 { l.open(u) } }
        .onDisappear { l.stop() }
    }
    private func row(_ a: String, _ b: String) -> some View { HStack { Text(a).font(MosFont.of(15)); Spacer(); Text(b).font(MosFont.number(15)) } }
}
