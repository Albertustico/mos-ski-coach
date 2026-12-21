import AVFoundation
import Observation
import Speech

@MainActor @Observable
final class VoiceCommandEngine {
    private(set) var listening = false
    private(set) var message = ""
    private let audio = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var hasTap = false
    private var transcript = ""
    private var answer: ((String) -> Void)?
    private var silence: Task<Void,Never>?

    func begin(_ callback: @escaping (String) -> Void) {
        if listening { finish(); return }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            message = "Deutsche Offline-Spracherkennung fehlt. Nutze die Tasten."
            return
        }
        generation += 1
        let token = generation
        transcript = ""
        answer = callback
        listening = true
        message = "Mikrofon wird vorbereitet …"
        Task {
            let auth = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard token == generation else { return }
            guard auth == .authorized, await AVAudioApplication.requestRecordPermission() else {
                if token == generation { finish(error: "Mikrofon und Spracherkennung in iOS erlauben.") }
                return
            }
            guard token == generation else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord,mode: .measurement,options: [.allowBluetooth,.defaultToSpeaker])
                try session.setActive(true)
                let input = audio.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    finish(error: "Kein Mikrofon verfügbar."); return
                }
                let req = SFSpeechAudioBufferRecognitionRequest()
                req.requiresOnDeviceRecognition = true
                req.shouldReportPartialResults = true
                req.contextualStrings = ["Kantenwinkel","Symmetrie","Flow Modus","letzter Run","Rhythmus"]
                request = req
                input.installTap(onBus: 0,bufferSize: 1024,format: format) { buffer,_ in req.append(buffer) }
                hasTap = true
                task = recognizer.recognitionTask(with: req) { [weak self] result,error in
                    let text = result?.bestTranscription.formattedString
                    let final = result?.isFinal == true
                    let failed = error != nil
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        if let text {
                            self.transcript = text
                            self.message = text
                            self.silence?.cancel()
                            self.silence = Task {
                                try? await Task.sleep(for: .milliseconds(1300))
                                if !Task.isCancelled && self.generation == token { self.finish() }
                            }
                        }
                        if final || failed { self.finish() }
                    }
                }
                audio.prepare()
                try audio.start()
                message = "Ich höre zu …"
                try? await Task.sleep(for: .seconds(6))
                if generation == token { finish() }
            } catch { finish(error: "Offline-Erkennung nicht verfügbar.") }
        }
    }

    func finish(error: String? = nil, cancel: Bool = false) {
        guard listening else { return }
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
        try? AVAudioSession.sharedInstance().setActive(false,options: .notifyOthersOnDeactivation)
        let callback = answer
        answer = nil
        message = cancel ? "" : error ?? (transcript.isEmpty ? "Keine Frage erkannt. Bitte erneut tippen." : "")
        if !cancel && error == nil && !transcript.isEmpty { callback?(transcript) }
        transcript = ""
    }
}
