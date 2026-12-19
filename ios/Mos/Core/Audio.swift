import AVFoundation
import MediaPlayer
import MosCore
import NaturalLanguage
import Observation
import UIKit

/// The only place that changes the audio session. Every user of sound asks here, so nobody switches off the sound of somebody else.
@MainActor
@Observable
final class AudioHub {
    enum Use: String, CaseIterable {
        case announce = "Ansage", playback = "Wiedergabe", record = "Aufnahme", measure = "Messung", monitor = "Hörmonitor", alarm = "Alarm"
    }
    static let shared = AudioHub()
    private(set) var uses: [Use: Int] = [:]
    private(set) var route = ""
    private(set) var headphones = false
    /// false = interruption began (call), true = it ended and playing may go on
    @ObservationIgnored var interruptions: [String: (Bool) -> Void] = [:]
    @ObservationIgnored var headphonesLost: [String: () -> Void] = [:]

    private init() {
        let n = NotificationCenter.default
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let ended = type == AVAudioSession.InterruptionType.ended.rawValue
            let resume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            MainActor.assumeIsolated {
                guard let self, !ended || resume else { return }
                if ended { try? self.apply() }
                for f in self.interruptions.values { f(ended) }
            }
        }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let lost = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated {
                self?.readRoute()
                if lost { self?.headphonesLost.values.forEach { $0() } }
            }
        }
        readRoute()
    }

    var active: [Use] { Use.allCases.filter { uses[$0, default: 0] > 0 } }

    func acquire(_ u: Use) throws {
        uses[u, default: 0] += 1
        do { try apply() } catch {
            uses[u, default: 1] -= 1
            throw error
        }
    }

    func release(_ u: Use) {
        guard uses[u, default: 0] > 0 else { return }
        uses[u, default: 1] -= 1
        if active.isEmpty {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } else { try? apply() }
    }

    private func apply() throws {
        let s = AVAudioSession.sharedInstance()
        let on = Set(active)
        guard !on.isEmpty else { return }
        // A2DP only: the headset profile would lower the sound of AirPods to call quality
        if on.contains(.monitor) {
            try s.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP])
        } else if on.contains(.measure) && on.count == 1 {
            try s.setCategory(.record, mode: .measurement)
        } else if on.contains(.record) || on.contains(.measure) {
            try s.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .defaultToSpeaker, .duckOthers])
        } else if on.contains(.alarm) || on.contains(.playback) {
            try s.setCategory(.playback, mode: .default, options: [.duckOthers])
        } else {
            try s.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        }
        try s.setActive(true)
        readRoute()
    }

    private func readRoute() {
        let o = AVAudioSession.sharedInstance().currentRoute.outputs
        route = o.map(\.portName).joined(separator: ", ")
        headphones = o.contains { [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio].contains($0.portType) }
    }

    static func microphone() async -> Bool { await AVAudioApplication.requestRecordPermission() }
}

struct VoiceSettings: Codable, Equatable {
    var voice = ""
    var rate = 0.5
    var pitch = 0.95
    var volume = 1.0
    var detailed = false
    var speakFinance = false    // private numbers are not read aloud by default
}

/// JARVIS speaks. Priorities and cooldowns are decided by AnnouncementQueue.
@MainActor
@Observable
final class Speaker: NSObject {
    var settings: VoiceSettings {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "voice") }
    }
    var muted: Bool { didSet { queue.muted = muted; UserDefaults.standard.set(muted, forKey: "jarvisMuted"); if muted { stop() } } }
    private(set) var speaking = false
    private(set) var log: [(date: Date, text: String)] = []
    /// The ski coach plays own clips. Announcements wait until it is silent.
    @ObservationIgnored var coachSpeaks: () -> Bool = { false }
    @ObservationIgnored var onBegin: () -> Void = {}
    @ObservationIgnored var onIdle: () -> Void = {}
    @ObservationIgnored private var queue = AnnouncementQueue()
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var holdsSession = false

    override init() {
        settings = UserDefaults.standard.data(forKey: "voice").flatMap { try? JSONDecoder().decode(VoiceSettings.self, from: $0) } ?? VoiceSettings()
        muted = UserDefaults.standard.bool(forKey: "jarvisMuted")
        super.init()
        queue.muted = muted
        synthesizer.delegate = self
        AudioHub.shared.interruptions["speaker"] = { [weak self] ended in if !ended { self?.stop() } }
    }

    static var germanVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("de") }
            .sorted { ($0.gender == .male ? 1 : 0, $0.quality.rawValue) > ($1.gender == .male ? 1 : 0, $1.quality.rawValue) }
    }
    /// Chosen voice, otherwise the best male German voice that is installed.
    var voice: AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice(identifier: settings.voice) ?? Self.germanVoices.first ?? AVSpeechSynthesisVoice(language: "de-DE")
    }
    var minimum: AnnouncementPriority { get { queue.minimum } set { queue.minimum = newValue } }

    func say(_ text: String, _ priority: AnnouncementPriority = .normal, key: String? = nil, cooldown: Double = 0, expires: Double? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        let a = Announcement(text, priority: priority, key: key, cooldown: cooldown, expires: expires, created: now)
        switch queue.add(a, now: now) {
        case .rejected(.duplicate): break       // the waiting one was replaced
        case .rejected: return
        case .interrupt: synthesizer.stopSpeaking(at: .immediate)
        case .queued: break
        }
        if !speaking { next() }
    }

    func stop() {
        queue.clear()
        synthesizer.stopSpeaking(at: .immediate)
        end()
    }

    private func next() {
        if coachSpeaks() {
            speaking = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.next()
            }
            return
        }
        guard let a = queue.next(now: ProcessInfo.processInfo.systemUptime) else { end(); return }
        if !holdsSession {
            do {
                try AudioHub.shared.acquire(.announce)
                holdsSession = true
                onBegin()
            } catch {
                // no audio in the background: the message must not get lost
                Notifier.now(title: "JARVIS", text: a.text)
                end()
                return
            }
        }
        speaking = true
        log.append((Date(), a.text))
        if log.count > 50 { log.removeFirst() }
        synthesizer.speak(utterance(a.text))
    }

    private func end() {
        queue.finished()
        speaking = false
        guard holdsSession else { return }
        holdsSession = false
        AudioHub.shared.release(.announce)
        onIdle()
    }

    private func utterance(_ text: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: Self.spoken(text))
        u.voice = voice
        u.rate = Float(settings.rate)
        u.pitchMultiplier = Float(settings.pitch)
        u.volume = Float(settings.volume)
        return u
    }

    /// Words that system voices read wrongly.
    static func spoken(_ t: String) -> String {
        var s = t
        for (a, b) in [("JARVIS", "Dscharwis"), ("MSI", "M S I"), ("GPS", "G P S"), ("CSV", "C S V"), ("AGB", "A G B"), ("km/h", "Kilometer pro Stunde"),
                       ("Hm", "Höhenmeter"), ("Nr.", "Nummer"), ("S. ", "Seite "), ("MO'S", "Mos"), ("−", "minus ")] { s = s.replacingOccurrences(of: a, with: b) }
        return s
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { proceed() }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { proceed() }
    nonisolated private func proceed() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speaking, !self.synthesizer.isSpeaking else { return }
            self.next()
        }
    }
}

/// Reads documents aloud, sentence by sentence, with a queue. Pauses for announcements and goes on afterwards.
@MainActor
@Observable
final class Reader: NSObject {
    private(set) var doc: Doc?
    private(set) var sentences: [String] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var problem: String?
    var rate: Double { didSet { UserDefaults.standard.set(rate, forKey: "readerRate"); if playing { speak() } } }
    var voice: String { didSet { UserDefaults.standard.set(voice, forKey: "readerVoice"); if playing { speak() } } }
    @ObservationIgnored var nextDocument: (Doc) -> Doc? = { _ in nil }
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var current: ObjectIdentifier?
    @ObservationIgnored private var held = false
    @ObservationIgnored private var resumeLater = false

    override init() {
        let d = UserDefaults.standard
        rate = d.object(forKey: "readerRate") as? Double ?? 0.5
        voice = d.string(forKey: "readerVoice") ?? ""
        super.init()
        synthesizer.delegate = self
        AudioHub.shared.interruptions["reader"] = { [weak self] ended in
            guard let self else { return }
            if ended { if self.resumeLater { self.resumeLater = false; self.play() } } else if self.playing { self.pause(); self.resumeLater = true }
        }
        AudioHub.shared.headphonesLost["reader"] = { [weak self] in self?.pause() }
    }

    func open(_ d: Doc, play now: Bool = true) {
        if playing { pause() }
        doc = d
        sentences = SentenceSplitter.split(d.text)
        index = min(d.position, max(sentences.count - 1, 0))
        problem = sentences.isEmpty ? "In diesem Dokument ist kein Text. Starte zuerst die Texterkennung." : nil
        if now, !sentences.isEmpty { play() }
    }

    func play() {
        guard !sentences.isEmpty, !playing else { return }
        if index >= sentences.count { index = 0 }
        do { try AudioHub.shared.acquire(.playback) } catch {
            problem = "Die Audioausgabe ist gerade nicht verfügbar."
            return
        }
        held = true
        playing = true
        commands(true)
        speak()
    }

    func pause() {
        guard playing else { return }
        playing = false
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        doc?.position = index
        if held { held = false; AudioHub.shared.release(.playback) }
        info()
    }

    func jump(to i: Int) {
        index = min(max(i, 0), max(sentences.count - 1, 0))
        doc?.position = index
        if playing { speak() }
    }
    func close() { pause(); commands(false); doc = nil; sentences = [] }

    /// Called by the speaker before and after an announcement.
    func hold(_ on: Bool) {
        if on, playing { current = nil; synthesizer.stopSpeaking(at: .immediate) } else if !on, playing { speak() }
    }

    private func speak() {
        synthesizer.stopSpeaking(at: .immediate)
        guard sentences.indices.contains(index) else { return }
        let text = sentences[index]
        let u = AVSpeechUtterance(string: text)
        let language = Self.language(of: text) ?? "de-DE"
        let chosen = AVSpeechSynthesisVoice(identifier: voice)
        u.voice = chosen?.language.prefix(2) == language.prefix(2) ? chosen : AVSpeechSynthesisVoice(language: language)
        u.rate = Float(rate)
        u.postUtteranceDelay = 0.12
        current = ObjectIdentifier(u)
        synthesizer.speak(u)
        info()
    }

    /// Short sentences are read in the language of the whole document.
    static func language(of t: String) -> String? {
        guard t.count > 25, let l = NLLanguageRecognizer.dominantLanguage(for: t) else { return nil }
        return ["de": "de-DE", "en": "en-US", "fr": "fr-FR", "es": "es-ES", "it": "it-IT", "nl": "nl-NL", "pl": "pl-PL", "tr": "tr-TR"][l.rawValue]
    }

    private func advance() {
        guard playing else { return }
        if index + 1 < sentences.count {
            index += 1
            if index % 5 == 0 { doc?.position = index }
            speak()
        } else if let d = doc {
            d.position = 0
            pause()
            d.position = 0
            d.queued = nil
            if let n = nextDocument(d) { open(n) }
        }
    }

    private func info() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = doc.map {
            [MPMediaItemPropertyTitle: $0.title, MPMediaItemPropertyArtist: "MO'S Vorleser", MPNowPlayingInfoPropertyPlaybackRate: playing ? 1 : 0]
        }
    }

    private func commands(_ on: Bool) {
        let c = MPRemoteCommandCenter.shared()
        let list: [(MPRemoteCommand, (Reader) -> Void)] = [
            (c.playCommand, { $0.play() }), (c.pauseCommand, { $0.pause() }), (c.togglePlayPauseCommand, { $0.playing ? $0.pause() : $0.play() }),
            (c.nextTrackCommand, { $0.jump(to: $0.index + 1) }), (c.previousTrackCommand, { $0.jump(to: $0.index - 1) }),
        ]
        for (command, action) in list {
            command.removeTarget(nil)
            guard on else { continue }
            command.addTarget { [weak self] _ in
                DispatchQueue.main.async { if let self { action(self) } }
                return .success
            }
        }
    }
}

extension Reader: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        let id = ObjectIdentifier(u)
        DispatchQueue.main.async { [weak self] in if self?.current == id { self?.advance() } }
    }
}

/// Plays one audio file. Used by memos, talks and the voice studio.
@MainActor
@Observable
final class FilePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playing = false
    private(set) var name: String?
    var time: Double { player?.currentTime ?? 0 }
    var length: Double { player?.duration ?? 0 }
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var held = false

    func toggle(_ file: String, at t: Double? = nil, rate: Float = 1) {
        if playing, name == file, t == nil { stop(); return }
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: Files.url(file)), (try? AudioHub.shared.acquire(.playback)) != nil else { return }
        held = true
        p.delegate = self
        p.enableRate = true
        p.rate = rate
        if let t { p.currentTime = min(t, p.duration) }
        p.play()
        player = p
        name = file
        playing = true
    }
    func stop() {
        player?.stop()
        playing = false
        if held { held = false; AudioHub.shared.release(.playback) }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in self?.stop() }
    }
}

/// Short tones made in memory: metronome, reaction test, alarm.
enum Tone {
    static func player(_ hz: Double, seconds: Double, volume: Double = 0.5, pulses: Double = 0) -> AVAudioPlayer? {
        let rate = 44100.0, n = Int(seconds * rate)
        var samples = [Int16]()
        samples.reserveCapacity(n)
        for i in 0..<n {
            let t = Double(i) / rate
            let fade = min(1, t / 0.004, (seconds - t) / 0.01)      // without it there is a click
            let pulse = pulses > 0 && (t * pulses).truncatingRemainder(dividingBy: 1) > 0.5 ? 0.0 : 1.0
            samples.append(Int16(sin(2 * .pi * hz * t) * fade * pulse * volume * 32000))
        }
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); u32(36 + n * 2); d.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(44100); u32(88200); u16(2); u16(16); d.append(Data("data".utf8)); u32(n * 2)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        let p = try? AVAudioPlayer(data: d)
        p?.prepareToPlay()
        return p
    }
}
