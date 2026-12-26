#if os(iOS)
import AVFoundation
import Foundation
import MosCoachCore

@MainActor
final class IOSDucking {
    private let audio = AVAudioSession.sharedInstance()
    private var engine = AVAudioEngine()
    private var music = AVAudioPlayerNode()
    private var bell = AVAudioPlayerNode()
    private var chime: AVAudioPlayer?
    private let format = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
    private var style = 0
    private var ticket = 0
    /// Headphones gone or a call: the own beat stays off as well.
    var blocked = false { didSet { if blocked { ticket += 1; bell.stop(); chime?.stop(); music.stop(); engine.stop() } } }

    init() { connect() }

    /// After a restart of the media services all audio objects are dead. The own beat stays off until somebody chooses it again.
    func rebuild() {
        engine = AVAudioEngine()
        music = AVAudioPlayerNode()
        bell = AVAudioPlayerNode()
        chime = nil
        ticket += 1
        connect()
        style = 0
    }

    private func connect() {
        for node in [music,bell] {
            engine.attach(node)
            engine.connect(node,to:engine.mainMixerNode,format:format)
        }
    }

    /// Music gets quieter. While the coach speaks, a podcast pauses instead of talking at the same time.
    func duck(speech: Bool = true) throws {
        music.volume = 0.18
        try audio.setCategory(.playback,mode:.voicePrompt,
                              options:speech ? [.duckOthers,.interruptSpokenAudioAndMixWithOthers] : .duckOthers)
        try audio.setActive(true)
    }

    func restore() {
        music.volume = 1
        // the microphone has taken over the session, switching it off would cut the question
        guard audio.category != .playAndRecord else { return }
        if style == 0 || blocked {
            engine.stop()
            try? audio.setActive(false,options:.notifyOthersOnDeactivation)
        } else {
            try? audio.setCategory(.playback,mode:.default,options:.mixWithOthers)
            try? audio.setActive(true)
            if !engine.isRunning { try? engine.start() }
            if engine.isRunning && !music.isPlaying { schedule(); music.play() }
        }
    }

    func setMusic(_ index: Int) {
        music.stop()
        style = BeatTrack(rawValue:index)?.rawValue ?? 0
        restore()
    }

    private func schedule() {
        guard let loop = BeatTrack(rawValue:style)?.loop else { return }
        music.stop()
        guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(loop.count)),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for (i,value) in loop.enumerated() { samples[i] = value }
        music.scheduleBuffer(buffer,at:nil,options:.loops)
    }

    func cancelPing() {
        guard bell.isPlaying || chime?.isPlaying == true else { return }
        ticket += 1
        bell.stop()
        chime?.stop()
        restore()
    }

    /// The recorded tone for a hit, only made quieter. false: the file cannot be played.
    /// `current`: asked again when the audio is ours, because that can take a moment.
    func play(_ url: URL, volume: Float, while current: () -> Bool) -> Bool {
        if chime?.url != url { chime = try? AVAudioPlayer(contentsOf:url) }
        guard let chime else { return false }
        do { try duck(speech:false) } catch { restore(); return true }        // a call has the audio
        guard current() else { restore(); return true }
        ticket += 1
        let id = ticket
        bell.stop()
        chime.currentTime = 0
        chime.volume = volume
        guard chime.play() else { restore(); return false }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(chime.duration+0.1))
            guard let self, self.ticket == id else { return }
            chime.stop()
            self.restore()
        }
        return true
    }

    /// Always the same pitch: it must not reward more edge angle.
    func ping(while current: () -> Bool) {
        guard let b = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:6174),
              let samples = b.floatChannelData?[0] else { return }
        b.frameLength = b.frameCapacity
        for i in 0..<Int(b.frameLength) {
            let t = Double(i)/44100
            let p = 2*Double.pi*(720+45*7.0)*t
            samples[i] = Float(0.21*(sin(p)+0.24*sin(2.01*p))*min(1,t*400)*exp(-38*t))
        }
        do {
            try duck(speech:false)
            if !engine.isRunning { try engine.start() }
            guard current() else { restore(); return }
            ticket += 1
            let id = ticket
            bell.scheduleBuffer(b,at:nil,options:.interrupts,completionCallbackType:.dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.ticket == id else { return }
                    self.cancelPing()
                }
            }
            bell.play()
        } catch { restore() }
    }
}
#endif
