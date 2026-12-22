#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer
import MosCoachCore

/// Plays announcements. The audio session is active only while speaking, so music gets quieter and louder again.
@MainActor
public final class MosVoice: NSObject {
    public var muted = false { didSet { if muted { stop() } } }
    public var onSpoken: ((String) -> Void)?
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
    private var queue: [Cue] = []
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private let mix = IOSDucking()
    private var currentSpeech: AVSpeechUtterance?
    private var fallback = ""
    private let english: [String:String]
    public private(set) var speaking = false
    private var history = RecentCueHistory()
    public func newSession() { history = RecentCueHistory() }
    public func contextual(_ themes:[String])->Cue? {
        for theme in themes.shuffled() {
            let pool = english.filter { $0.key.hasPrefix("mx_"+theme+"_") }
            if let text = history.fresh(Array(pool.values)), let key = pool.first(where: { $0.value == text })?.key {
                return Cue(key)
            }
        }
        return nil
    }
    public func newLine(_ options:[String])->String? { history.fresh(options) }
    private var generation = 0      // invalidates delayed steps after stop()

    public init(folder: URL) {
        self.folder = folder
        english = (try? JSONDecoder().decode([String:String].self,from:Data(contentsOf:folder.appendingPathComponent("english.json")))) ?? [:]
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
        // a phone call stops the players without a callback
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    public func text(for cue: Cue) -> String { cue.spoken ?? english[cue.id] ?? cue.id.replacingOccurrences(of:"_",with:" ") }

    public func music(_ index: Int) { stop(); mix.setMusic(index) }
    public func ping(angle: Double) {
        guard !muted, !speaking else { return }
        mix.ping(angle)
    }

    public func say(_ cues: [Cue]) {
        guard !muted, !cues.isEmpty else { return }
        mix.cancelPing()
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
        mix.restore()
    }

    public func stop() {
        stopBeat()
        mix.cancelPing()
        generation += 1
        queue = []
        player?.stop()
        player = nil
        currentSpeech = nil
        synthesizer.stopSpeaking(at: .immediate)
        if speaking { release() }
    }

    // MARK: session

    private func activate(attempt: Int, generation g: Int) {
        do {
            // no .allowBluetooth: it would switch AirPods to the poor call quality
            try mix.duck()
            playNextCue()
        } catch {
            guard attempt < 3 else {
                queue = []
                release()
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
        mix.restore()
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
        fallback = text(for:cue)
        let url = folder.appendingPathComponent(cue.id + ".mp3")
        if english[cue.id] != nil, let clip = try? AVAudioPlayer(contentsOf:url) {
            player = clip
            clip.delegate = self
            if clip.play() { history.played(fallback); onSpoken?(fallback); return }
            player = nil
        }
        speakFallback(fallback)
    }

    private var selectedVoice: AVSpeechSynthesisVoice? {
        guard let id = UserDefaults.standard.string(forKey:"voiceID"), !id.isEmpty else { return nil }
        let voice = AVSpeechSynthesisVoice(identifier:id)
        return voice?.language == "en-US" ? voice : nil
    }

    private func speakFallback(_ text: String) {
        guard !text.isEmpty else {
            playNextCue()
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = selectedVoice ?? AVSpeechSynthesisVoice(language: "en-US")
        currentSpeech = u
        synthesizer.speak(u)
        history.played(text); onSpoken?(text)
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
            guard let current = self.player, ObjectIdentifier(current) == id else { return }
            self.player = nil
            if flag { self.playNextCue() } else { self.speakFallback(self.fallback) }
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speaking, let current = self.currentSpeech, ObjectIdentifier(current) == id else { return }
            self.currentSpeech = nil
            self.playNextCue()
        }
    }
}
#endif
