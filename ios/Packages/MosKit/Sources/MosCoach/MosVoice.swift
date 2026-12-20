#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer
import MosCoachCore

/// Plays announcements. The audio session is active only while speaking, so music gets quieter and louder again.
@MainActor
public final class MosVoice: NSObject {
    public var muted = false { didSet { if muted { stop() } } }
    public var onMarker: (() -> Void)?
    public var onMode: (() -> Void)?
    public func media(title: String, mode: String) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle:title, MPMediaItemPropertyArtist:mode,
            MPNowPlayingInfoPropertyIsLiveStream:true, MPNowPlayingInfoPropertyPlaybackRate: muted ? 0.0 : 1.0
        ]
    }
    public var onMuteToggle: (() -> Void)?

    private let folder: URL
    private let book: PhraseBook
    private var queue: [Cue] = []
    private var clips: [URL] = []
    private var player: AVAudioPlayer?
    private var next: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var tone: AVAudioPlayer?
    private var speaking = false
    private var generation = 0      // invalidates delayed steps after stop()

    public init(folder: URL) {
        self.folder = folder
        let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        book = data.flatMap { try? PhraseBook(json: $0) } ?? .empty
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
        // a phone call stops the players without a callback
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    public func text(for cue: Cue) -> String { book.text(for: cue) }

    // Short mono PCM tone. The ping never requests ducking or interrupts speech.
    public func ping(angle: Double) {
        guard !muted, !speaking, tone == nil else { return }
        let hz = 520 + min(55, max(0, angle - 20)) * 10
        let rate = 24000, frames = 2160
        var wav = Data()
        func ascii(_ text: String) { wav.append(contentsOf: text.utf8) }
        func word<T: FixedWidthInteger>(_ x: T) {
            var n = x.littleEndian
            withUnsafeBytes(of: &n) { wav.append(contentsOf: $0) }
        }
        ascii("RIFF"); word(UInt32(36 + frames*2)); ascii("WAVEfmt ")
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1))
        word(UInt32(rate)); word(UInt32(rate*2)); word(UInt16(2)); word(UInt16(16))
        ascii("data"); word(UInt32(frames*2))
        for i in 0..<frames {
            let time = Double(i)/Double(rate)
            let envelope = min(1, time*200) * exp(-42*time) * min(1, Double(frames-i)/180)
            word(Int16(5200 * envelope * sin(2 * Double.pi * hz * time)))
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let sound = try AVAudioPlayer(data: wav)
            sound.delegate = self
            tone = sound
            if !sound.play() { endTone() }
        } catch {
            tone = nil
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func endTone() {
        guard let tone else { return }
        tone.stop()
        self.tone = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    public func say(_ cues: [Cue]) {
        guard !muted, !cues.isEmpty else { return }
        endTone()
        queue += cues
        if !speaking {
            speaking = true
            activate(attempt: 0, generation: generation)
        }
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var beatActive = false

    public func latest(_ text: String) {
        stop()
        say([.speech(text)])
    }

    /// The player clock schedules one target ahead. A missing turn never creates an endless click.
    public func beat(after seconds: Double) {
        guard !muted, seconds > 0, !speaking else { return }
        let audio = AVAudioSession.sharedInstance()
        guard let format = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:2500) else { return }
        do {
            if !beatActive {
                try audio.setCategory(.playback,mode:.default,options:.mixWithOthers)
                try audio.setActive(true)
                if node.engine == nil {
                    engine.attach(node)
                    engine.connect(node,to:engine.mainMixerNode,format:format)
                }
                try engine.start()
                beatActive = true
            }
            buffer.frameLength = 2500
            for i in 0..<2500 {
                let t = Double(i)/44100
                buffer.floatChannelData?[0][i] = Float(0.13*sin(2*Double.pi*880*t)*exp(-65*t))
            }
            let delay = max(0.005, seconds-audio.outputLatency-audio.ioBufferDuration)
            let when = AVAudioTime(hostTime:mach_absolute_time()+AVAudioTime.hostTime(forSeconds:delay))
            node.scheduleBuffer(buffer,at:when,options:[],completionHandler:nil)
            node.play()
        } catch { stopBeat() }
    }

    public func stopBeat() {
        guard beatActive else { return }
        node.stop()
        engine.stop()
        beatActive = false
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }

    public func stop() {
        stopBeat()
        endTone()
        generation += 1
        queue = []
        clips = []
        player?.stop()
        player = nil
        next = nil
        synthesizer.stopSpeaking(at: .immediate)
        if speaking { release() }
    }

    // MARK: session

    private func activate(attempt: Int, generation g: Int) {
        let s = AVAudioSession.sharedInstance()
        do {
            // no .allowBluetooth: it would switch AirPods to the poor call quality
            try s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
            try s.setActive(true)
            playNextCue()
        } catch {
            guard attempt < 3 else {
                queue = []
                speaking = false
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.generation == g else { return }
                self.activate(attempt: attempt + 1, generation: g)
            }
        }
    }

    private func release() {
        speaking = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: playback

    private func playNextCue() {
        guard !queue.isEmpty else {
            let g = generation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.generation == g, self.speaking else { return }
                if self.queue.isEmpty { self.release() } else { self.playNextCue() }
            }
            return
        }
        let cue = queue.removeFirst()
        let files = book.clips(for: cue)?.map { folder.appendingPathComponent($0 + ".m4a") }
        if selectedVoice == nil, let files, !files.isEmpty, files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) {
            clips = files
            player = nil
            next = nil
            playNextClip()
        } else {
            speakFallback(book.text(for: cue))
        }
    }

    private func load() -> AVAudioPlayer? {
        while !clips.isEmpty {
            if let p = try? AVAudioPlayer(contentsOf: clips.removeFirst()) {
                p.delegate = self
                p.prepareToPlay()
                return p
            }
        }
        return nil
    }

    private func playNextClip() {
        player = next ?? load()
        guard let player else {
            playNextCue()
            return
        }
        player.play()
        next = load()       // prepared early, so there is no gap
    }

    private var selectedVoice: AVSpeechSynthesisVoice? {
        guard let id = UserDefaults.standard.string(forKey:"voiceID"), !id.isEmpty else { return nil }
        return AVSpeechSynthesisVoice(identifier:id)
    }

    private func speakFallback(_ text: String) {
        guard !text.isEmpty else {
            playNextCue()
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = selectedVoice ?? AVSpeechSynthesisVoice(language: "de-DE")
        synthesizer.speak(u)
    }

    // MARK: AirPods tap, best effort

    /// Works only while iOS treats this app as the "now playing" app.
    public func enableRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        for command in [c.nextTrackCommand,c.previousTrackCommand] {
            command.isEnabled = true
            command.removeTarget(nil)
            let marker = command === c.nextTrackCommand
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async {
                    if marker { self?.onMarker?() } else { self?.onMode?() }
                }
                return .success
            }
        }
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand] {
            command.removeTarget(nil)
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async { self?.onMuteToggle?() }
                return .success
            }
        }
    }

    public func disableRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for command in [c.playCommand,c.pauseCommand,c.togglePlayPauseCommand,c.nextTrackCommand,c.previousTrackCommand] { command.removeTarget(nil) }
    }
}

extension MosVoice: AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    nonisolated public func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(finished)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let tone = self.tone, ObjectIdentifier(tone) == id { self.endTone(); return }
            guard let current = self.player, ObjectIdentifier(current) == id else { return }
            self.playNextClip()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speaking else { return }
            self.playNextCue()
        }
    }
}
#endif
