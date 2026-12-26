import AVFoundation
import Observation
import Speech
import MosCoach
import MosCoachCore

private final class NoiseWindow: @unchecked Sendable {
    // Only the input tap updates this counter.
    private var loud = 0.0
    func sustained(_ b:AVAudioPCMBuffer) -> Bool {
        guard let x = b.floatChannelData?[0], b.frameLength > 0 else { return false }
        let count = Int(b.frameLength)
        var energy:Float = 0
        for i in stride(from:0,to:count,by:8) { energy += x[i]*x[i] }
        let dt = Double(count)/b.format.sampleRate
        loud = max(0,loud + (energy*8/Float(count) > 0.025 ? dt : -dt*2))
        return loud > 1.2
    }
}

@MainActor @Observable
final class VoiceCommandEngine {
    private(set) var listening = false
    private(set) var armed = false
    private var running = false
    private var retry = Date.distantPast
    private var deadline:Task<Void,Never>?
    @ObservationIgnored private var bell = AVAudioPlayerNode()
    private let tone = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
    @ObservationIgnored private var connected = false
    init() {
        // a call stops the microphone, and other headphones have another input format
        for name in [AVAudioSession.interruptionNotification,.AVAudioEngineConfigurationChange,AVAudioSession.mediaServicesWereResetNotification] {
            NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] n in
                if name == .AVAudioEngineConfigurationChange {
                    let changed = (n.object as? AVAudioEngine).map(ObjectIdentifier.init)
                    MainActor.assumeIsolated { if let self, changed == ObjectIdentifier(self.audio), self.audio.isRunning == false { self.finish(cancel:true) } }
                } else {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.finish(cancel:true)
                        if name == AVAudioSession.mediaServicesWereResetNotification {
                            self.audio = AVAudioEngine()
                            self.bell = AVAudioPlayerNode()
                            self.connected = false
                        }
                    }
                }
            }
        }
    }
    /// Only when the microphone is needed: it waits for the audio service of iOS, and the start of the app must not depend on that.
    private func connect() {
        guard !connected else { return }
        connected = true
        audio.attach(bell)
        audio.connect(bell,to:audio.mainMixerNode,format:tone)
    }
    private func confirm() {
        guard audio.isRunning, let b = AVAudioPCMBuffer(pcmFormat:tone,frameCapacity:4410),
              let p = b.floatChannelData?[0] else { return }
        b.frameLength = 4410
        for i in 0..<4410 {
            let t = Double(i)/44100
            p[i] = Float(0.13*sin(2*Double.pi*880*t)*exp(-45*t))
        }
        bell.scheduleBuffer(b)
        bell.play()
    }
    func update(_ enabled:Bool,answer:@escaping(String)->Void) {
        if !enabled {
            if armed { finish(cancel:true) }
        } else if !running && Date() >= retry {
            begin(wake:true,answer)
        }
    }
    private func timeout(_ seconds:Int,_ token:Int) {
        deadline?.cancel()
        deadline = Task {
            try? await Task.sleep(for:.seconds(seconds))
            if !Task.isCancelled && generation == token { finish(cancel:armed) }
        }
    }
    private(set) var message = ""
    @ObservationIgnored private var audio = AVAudioEngine()
    /// The coach listens in the language it speaks. If the iPhone does not know that one offline, the other one is used: the
    /// phrases of both are understood, and a coach that does not listen at all would be worse.
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var language = [String]()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var hasTap = false
    private var ear = Listening(wake:false)
    private var answer: ((String) -> Void)?
    private var silence: Task<Void,Never>?

    func begin(wake:Bool = false,_ callback: @escaping (String) -> Void) {
        if listening { finish(); return }
        if armed { finish(cancel:true) }
        retry = Date().addingTimeInterval(30)
        // a new one only for another language, not for every question
        let wanted = MosVoice.language.recognizers
        if recognizer == nil || language != wanted {
            language = wanted
            recognizer = wanted.lazy.compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }.first(where: \.supportsOnDeviceRecognition)
        }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            message = "Offline speech recognition isn't installed. Use the buttons."
            return
        }
        generation += 1
        let token = generation
        ear = Listening(wake:wake)
        answer = callback
        running = true
        armed = wake
        listening = !wake
        message = "Getting the microphone ready…"
        Task {
            let auth = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard token == generation else { return }
            guard auth == .authorized, await AVAudioApplication.requestRecordPermission() else {
                if token == generation { finish(error: "Allow Microphone and Speech Recognition in iOS Settings.") }
                return
            }
            guard token == generation else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord,mode: .measurement,options: [.allowBluetooth,.defaultToSpeaker,.mixWithOthers])
                try session.setActive(true)
                connect()
                let input = audio.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    finish(error: "No microphone available."); return
                }
                let req = SFSpeechAudioBufferRecognitionRequest()
                req.requiresOnDeviceRecognition = true
                req.shouldReportPartialResults = true
                req.contextualStrings = ["Hey Coach","Active Coach","edge angle","symmetry","flow mode","last run","rhythm","next drill",
                                         "Kantenwinkel","letzte Abfahrt","Rhythmus","Schwünge","Höhenmeter"]
                request = req
                let noise = NoiseWindow()
                input.installTap(onBus: 0,bufferSize: 1024,format: format) { [weak self] buffer,_ in
                    req.append(buffer)
                    if wake && noise.sustained(buffer) {
                        Task { @MainActor in
                            guard let self, self.generation == token, self.armed else { return }
                            self.finish(cancel:true)
                            self.retry = Date().addingTimeInterval(10)
                        }
                    }
                }
                hasTap = true
                task = recognizer.recognitionTask(with: req) { [weak self] result,error in
                    let text = result?.bestTranscription.formattedString
                    let final = result?.isFinal == true
                    let failed = error != nil
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        for step in self.ear.hear(text,final:final,failed:failed) {
                            switch step {
                            case .cancel: self.finish(cancel:true)
                            case .woke:
                                self.armed = false
                                self.listening = true
                                self.message = "Listening…"
                                self.confirm()
                                self.timeout(Listening.patience,token)
                            case .heard(let words):
                                self.message = words
                                self.silence?.cancel()
                                self.silence = Task {
                                    try? await Task.sleep(for: .seconds(Listening.pause))
                                    if !Task.isCancelled && self.generation == token { self.finish() }
                                }
                            case .finish: self.finish()
                            }
                        }
                    }
                }
                audio.prepare()
                try audio.start()
                message = wake ? "Hey Coach · on" : "Listening…"
                timeout(wake ? Listening.wait : Listening.patience,token)
            } catch { finish(error: "On-device recognition isn't available.") }
        }
    }

    func finish(error: String? = nil, cancel: Bool = false) {
        guard running else { return }
        running = false
        armed = false
        deadline?.cancel()
        if connected { bell.stop() }
        retry = Date().addingTimeInterval(error == nil ? 1 : 60)
        generation += 1
        listening = false
        silence?.cancel()
        silence = nil
        audio.stop()
        if hasTap { audio.inputNode.removeTap(onBus: 0); hasTap = false }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        // the coach may have started to speak meanwhile, then the session is no longer ours
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord { try? session.setActive(false,options: .notifyOthersOnDeactivation) }
        let callback = answer, question = ear.question
        answer = nil
        ear = Listening(wake:false)         // before the answer, which may open the microphone again
        message = cancel ? "" : error ?? (question.isEmpty ? "Didn't catch a question. Tap to try again." : "")
        if !cancel && error == nil && !question.isEmpty { callback?(question) }
    }
}
