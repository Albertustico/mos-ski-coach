#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer
import MosCoachCore

/// Plays announcements. The audio session is active only while speaking, so music gets quieter and louder again.
@MainActor
public final class MosVoice: NSObject {
    public var muted = false { didSet { if muted { stop() } } }
    public var onMuteToggle: (() -> Void)?
    /// The app has one owner of the audio session. Without these hooks the voice manages the session itself.
    public var acquireSession: (() throws -> Void)?
    public var releaseSession: (() -> Void)?
    public var isSpeaking: Bool { speaking }

    private let folder: URL
    private let book: PhraseBook
    private var queue: [Cue] = []
    private var clips: [URL] = []
    private var player: AVAudioPlayer?
    private var next: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var speaking = false
    private var holdsSession = false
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

    public func say(_ cues: [Cue]) {
        guard !muted, !cues.isEmpty else { return }
        queue += cues
        if !speaking {
            speaking = true
            activate(attempt: 0, generation: generation)
        }
    }

    public func stop() {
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
            if let acquireSession {
                try acquireSession()
            } else {
                // no .allowBluetooth: it would switch AirPods to the poor call quality
                try s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
                try s.setActive(true)
            }
            holdsSession = true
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
        guard holdsSession else { return }
        holdsSession = false
        if let releaseSession { releaseSession() } else { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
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
        if let files, !files.isEmpty, files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) {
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

    private func speakFallback(_ text: String) {
        guard !text.isEmpty else {
            playNextCue()
            return
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "de-DE")
        synthesizer.speak(u)
    }

    // MARK: AirPods tap, best effort

    /// Works only while iOS treats this app as the "now playing" app.
    public func enableRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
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
        for command in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand] { command.removeTarget(nil) }
    }
}

extension MosVoice: AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    nonisolated public func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(finished)
        DispatchQueue.main.async { [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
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
