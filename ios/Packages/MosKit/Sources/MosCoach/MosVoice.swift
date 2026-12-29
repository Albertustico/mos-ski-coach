#if os(iOS)
import AVFoundation
import Foundation
import MediaPlayer
import MosCoachCore

/// Plays what `SpeechGate` allows. The audio session is active only while speaking, so music gets quieter and louder again.
@MainActor
public final class MosVoice: NSObject {
    public var muted = false {
        didSet {
            guard muted != oldValue else { return }
            if muted { stop(); perform(gate.hold(.muted, now: now)) }
            else {
                gate.release(.muted)
                headphonesBack()        // whoever switches the coach on again wants to hear it, also over the speaker
            }
        }
    }
    /// The mode without audio: nothing is spoken and no tone sounds, whoever asks.
    public var silent = false {
        didSet {
            guard silent != oldValue else { return }
            if silent { stop(); perform(gate.hold(.silentMode, now: now)) } else { gate.release(.silentMode) }
        }
    }
    /// A sentence begins. true: it is advice, see `VoiceEvent.isAdvice`.
    public var onSpoken: ((String, Bool) -> Void)?
    /// The sentence that began last has ended. true: it was played to the end.
    public var onSpokenEnd: ((Bool) -> Void)?
    private var sentence = false
    private var heard = false
    private func sentenceBegins(_ text: String) {
        sentenceEnds()
        sentence = true
        heard = false
        onSpoken?(text, advice)
    }
    private func sentenceEnds() {
        guard sentence else { return }
        let complete = heard
        sentence = false
        heard = false
        onSpokenEnd?(complete)
    }
    public var onHeadphonesLost: (() -> Void)?
    public var phoneSession = false
    public var onPhoneInterrupted: (() -> Void)?
    public var hasPrivateOutput: Bool {
        !waitsForHeadphones && Self.isPrivate(AVAudioSession.sharedInstance().currentRoute)
    }
    /// The media services were started again: the beat is off now.
    public var onAudioReset: (() -> Void)?
    public var onMarker: (() -> Void)?
    public var onMode: (() -> Void)?
    public func media(title: String, mode: String) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle:title, MPMediaItemPropertyArtist:mode,
            MPNowPlayingInfoPropertyIsLiveStream:true, MPNowPlayingInfoPropertyPlaybackRate: muted ? 0.0 : 1.0
        ]
    }
    public var onMuteToggle: (() -> Void)?

    /// The greeting says it, but only if an iOS voice speaks everything: a second voice in a recording sounds wrong.
    public var riderName = ""
    /// With the recordings the first review of a session says it: its numbers are read by an iOS voice anyway.
    private var nameDue = false
    private var addressed: String?
    /// The announcement that is about to be said begins the review of a run.
    public func address(_ cue: Cue?) {
        guard nameDue, !muted, selectedVoice == nil, let text = cue?.spoken else { return }
        nameDue = false
        addressed = text
    }

    private let folder: URL
    private var gate = SpeechGate()
    private var watcher: Task<Void, Never>?
    private var rest: [Cue] = []            // of the active announcement
    private var player: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private let mix = IOSDucking()
    private var currentSpeech: AVSpeechUtterance?
    private var fallback = ""
    private var advice = false              // of the current cue
    private let english: [String:String]
    private let german: GermanCoach
    public private(set) var speaking = false
    private var history = RecentCueHistory()
    public func newSession() {
        history = RecentCueHistory()
        nameDue = true; addressed = nil
        if Self.isPrivate(AVAudioSession.sharedInstance().currentRoute) { headphonesBack() }
    }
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
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Which recordings are on the phone, per pack: studio, p0, p1, p2, sfx.
    public private(set) var packs: [String: VoiceLibrary.Pack] = [:]
    /// Announcements that are held back because the headphones are gone.
    public private(set) var waitsForHeadphones = false
    private let catalog: VoiceCatalog
    private var files: [String: URL] = [:]
    private var triggerOf: [String: String] = [:]
    private var ledger = CueLedger()
    private static let ledgerKey = "voiceLedger.v1"
    private static var packFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("VoicePacks", isDirectory: true)
    }

    public init(folder: URL) {
        self.folder = folder
        english = (try? JSONDecoder().decode([String:String].self,from:Data(contentsOf:folder.appendingPathComponent("english.json")))) ?? [:]
        catalog = (try? VoiceCatalog(folder: folder)) ?? .empty
        let texts = catalog.clips.compactMapValues(\.text).merging(english) { $1 }
        german = (try? GermanCoach(json: Data(contentsOf: folder.appendingPathComponent("german.json")), english: texts)) ?? .empty
        super.init()
        for trigger in catalog.triggers.values { for clip in trigger.clips { triggerOf[clip] = trigger.id } }
        if let data = UserDefaults.standard.data(forKey: Self.ledgerKey) {
            ledger = (try? JSONDecoder().decode(CueLedger.self, from: data)) ?? CueLedger()
        }
        // the recordings of the app are usable at once, the check of all packs takes a moment
        for clip in catalog.clips.values where clip.pack == "studio" { files[clip.id] = folder.appendingPathComponent(clip.id + ".mp3") }
        Task { await refreshPacks() }
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
        observeSession()
    }

    private func refreshPacks() async {
        let catalog = catalog, folders = [folder, folder.appendingPathComponent("Packs"), Self.packFolder]
        let library = await Task.detached(priority: .utility) { VoiceLibrary(catalog: catalog, folders: folders) }.value
        files = library.files
        packs = library.packs
    }

    /// Adds the private recordings from an unzipped folder of the Files app. They stay on this phone.
    public func importPacks(from source: URL) async throws -> Int {
        let catalog = catalog, target = Self.packFolder
        let count = try await Task.detached(priority: .utility) { () throws -> Int in
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            return try VoiceLibrary.install(from: source, to: target, catalog: catalog)
        }.value
        await refreshPacks()
        return count
    }

    public func text(for cue: Cue) -> String {
        if catalog.clips[cue.id]?.isSound == true { return "" }
        return cue.spoken ?? english[cue.id] ?? catalog.clips[cue.id]?.text ?? cue.id.replacingOccurrences(of:"_",with:" ")
    }

    public func music(_ index: Int) { stop(); mix.setMusic(index) }
    /// One tone for a confirmed hit. Without the private recording it is the built-in one.
    public func reward(_ tone: RewardTone, live: LiveMoment) {
        guard !muted, !speaking, gate.allowsTone(now), left(live) > 0 else { return }
        let current = { self.left(live) > 0 }
        if let id = tone.clip(in: files), let url = files[id], mix.play(url, volume: catalog.clips[id]?.volume ?? 1, while: current) { return }
        mix.ping(while: current)
    }
    /// The optional marker at the apex. It says when, not how well, so it always sounds the same.
    public func markApex(_ live: LiveMoment) {
        guard !muted, !speaking, gate.allowsTone(now), left(live) > 0 else { return }
        mix.ping { self.left(live) > 0 }
    }
    /// The clock of the measurements. Without it nobody knows how old they are, and nothing live is heard.
    public var clock: (() -> Double)?
    private func left(_ live: LiveMoment) -> Double { clock.map { live.remaining($0()) } ?? 0 }

    // MARK: what to say

    /// Tell the coach where the skier is. Until the first call nothing is filtered and no event is announced.
    /// `uncertain` silences everything at once, also the reward tone and a beat that is already scheduled.
    public func enter(_ phase: VoicePhase) {
        perform(gate.enter(phase, now: now))
        quietIfUncertain()
    }

    /// The same from a new measurement. Call it with every live state of a recording: if none arrives for a moment,
    /// nobody knows any more whether the rider moves, and everything stops by itself.
    public func follow(_ moment: RideMoment) {
        perform(gate.follow(moment, now: now))
        quietIfUncertain()
        guard watcher == nil, gate.needsCheck else { return }
        watcher = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.perform(self.gate.check(self.now))
                self.quietIfUncertain()
                guard self.gate.needsCheck else { self.watcher = nil; return }
            }
        }
    }

    private func quietIfUncertain() {
        guard gate.phase == .uncertain else { return }
        mix.cancelPing()
        stopBeat()
    }

    /// Only for the button "Test voice". It also speaks at an unknown speed, see `RideMoment.allowsVoiceTest`.
    /// false: silent, because of a run, a lift ride, movement, the mute button, a call or missing headphones.
    @discardableResult public func test() -> Bool {
        guard !muted else { return false }
        perform(gate.test(now: now))
        return gate.active?.isTest == true
    }

    /// Announces an event with a recording that fits and was not heard for the longest time.
    /// false: silence, because of the phase, a cooldown, a missing pack or a more important announcement.
    /// `text` is spoken by the system voice if no recording is installed. `live`: what the event is about, if it was just measured.
    @discardableResult public func play(_ event: VoiceEvent, otherwise text: String? = nil, live: LiveMoment? = nil) -> Bool {
        guard !muted, !phoneSession || hasPrivateOutput, let trigger = catalog[event], let phase = gate.phase, trigger.phases.contains(phase) else { return false }
        let date = Date()
        var cue: Cue
        // a chosen iOS voice reads the text, so it does not need the recording
        let ready = selectedVoice == nil ? Set(files.keys) : Set(files.keys).union(trigger.clips.filter { words(Cue($0)) != nil })
        if let clip = ledger.choose(trigger, catalog: catalog, installed: ready, phase: phase, now: date) {
            cue = Cue(clip)
            if catalog.clips[clip]?.isSound == true && speaking { return false }
        } else {
            guard ledger.rested(trigger, now: date), let first = trigger.clips.first,
                  let line = text ?? (trigger.fallback == .speech ? self.text(for: Cue(first)) : nil) else { return false }
            cue = .speech(line)
        }
        guard gate.active?.cues != [cue], !gate.waiting.contains(where: { $0.cues == [cue] }) else { return false }
        // a hint about the last turn is worthless a few seconds later
        let step = gate.submit([cue], priority: trigger.priority, phases: trigger.phases,
                               patience: live.map(left) ?? (phase == .ride ? 3 : 60), live: live != nil, now: now)
        let accepted = gate.active?.cues == [cue] || gate.waiting.contains { $0.cues == [cue] }
        if accepted && cue.spoken != nil { remember(trigger.id, nil) }
        perform(step)
        return accepted
    }

    private func remember(_ trigger: String, _ clip: String?) {
        ledger.used(trigger, clip: clip, now: Date())
        UserDefaults.standard.set(try? JSONEncoder().encode(ledger), forKey: Self.ledgerKey)
    }

    public func say(_ cues: [Cue], live: LiveMoment? = nil) {
        guard !muted, !cues.isEmpty, !phoneSession || hasPrivateOutput else { return }
        // what was said standing or in the lift must not run on into the descent, and the other way round
        let phases: Set<VoicePhase>? = gate.phase.map { $0 == .ride ? [.ride] : [.lift, .stopped] }
        perform(gate.submit(cues, priority: .system, phases: phases, patience: live.map(left) ?? (gate.phase == .ride ? 4 : 60), live: live != nil, now: now))
    }

    public func latest(_ text: String, live: LiveMoment) {
        guard left(live) > 0 else { return }
        stop()
        say([.speech(text)], live: live)
    }

    // MARK: beat

    private var engine = AVAudioEngine()
    private var node = AVAudioPlayerNode()
    private var beatActive = false

    /// The player clock schedules one target ahead. A missing turn never creates an endless click.
    public func beat(after seconds: Double) {
        guard !muted, seconds > 0, !speaking, gate.allowsTone(now) else { return }
        let audio = AVAudioSession.sharedInstance()
        guard let format = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:2500) else { return }
        do {
            // a route change stops the engine, and playing on a stopped one would crash
            if !beatActive || !engine.isRunning {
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
        guard endBeat(), !speaking else { return }
        mix.restore()
    }
    @discardableResult private func endBeat() -> Bool {
        guard beatActive else { return false }
        node.stop()
        engine.stop()
        beatActive = false
        return true
    }

    // MARK: carrying out the gate

    public func stop() {
        mix.cancelPing()
        perform(gate.cancel())
        if speaking { release() }       // the short pause after the last word
        stopBeat()
    }

    private func perform(_ step: SpeechGate.Step) {
        if step.stop { silence() }
        if let item = step.start { begin(item) } else if step.stop { release() }
    }

    private func silence() {
        generation += 1
        rest = []
        sentenceEnds()
        player?.stop()
        player = nil
        currentSpeech = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func begin(_ item: SpeechGate.Item) {
        generation += 1
        endBeat()
        mix.cancelPing()
        rest = item.cues
        speaking = true
        let sound = item.cues.allSatisfy { catalog.clips[$0.id]?.isSound == true }
        activate(attempt: 0, generation: generation, speech: !sound)
    }

    private func activate(attempt: Int, generation g: Int, speech: Bool) {
        do {
            // no .allowBluetooth: it would switch AirPods to the poor call quality
            try mix.duck(speech: speech)
            gate.release(.interruption)     // the session is ours again, also if iOS never told the end of a call
            mix.blocked = gate.stopsMusic
            playNextCue()
        } catch {
            guard attempt < 3 else {        // a phone call has the audio: drop everything instead of talking later
                perform(gate.cancel())
                return
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.generation == g else { return }
                guard self.gate.stillFresh(self.now) else { self.perform(self.gate.cancel()); return }
                self.activate(attempt: attempt + 1, generation: g, speech: speech)
            }
        }
    }

    private func release() {
        generation += 1
        speaking = false
        mix.restore()
    }

    private func playNextCue() {
        generation += 1
        let g = generation
        sentenceEnds()
        if phoneSession && !hasPrivateOutput { rest = [] }
        if !gate.mayStart(now) { rest = [] }        // getting the audio took too long
        guard !rest.isEmpty else {
            if let ticket = gate.active?.ticket {
                let step = gate.finished(ticket, now: now)
                if step.start != nil { perform(step); return }
            }
            // the music comes back a little later, so that it does not pump between two announcements
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, self.generation == g else { return }
                self.release()
            }
            return
        }
        let cue = rest.removeFirst()
        fallback = text(for:cue)
        advice = cue.spoken == nil && (cue.id.hasPrefix("mx_") || triggerOf[cue.id].flatMap(VoiceEvent.init)?.isAdvice == true)
        if speaksGerman, cue.spoken != nil || words(cue) != nil, var line = german.say(fallback) {
            // the screen and everything that waits for this sentence know the English text
            if names(cue) { line = SpokenText.greet(line, name: riderName, language: .german) }
            guard gate.phase != .ride || RideSpeech.line(line, clip: nil, voice: voiceKey, pace: pace) != nil else { playNextCue(); return }
            if let trigger = triggerOf[cue.id] { remember(trigger, cue.id) }
            speakFallback(fallback, as: line)
            return
        }
        if selectedVoice != nil, var line = words(cue) {
            if names(cue) { line = SpokenText.greet(line, name: riderName) }
            if gate.phase == .ride {
                guard let fits = RideSpeech.line(line, clip: cue.id, voice: voiceKey, pace: pace) else { playNextCue(); return }
                line = fits
            }
            if let trigger = triggerOf[cue.id] { remember(trigger, cue.id) }
            speakFallback(line)
            return
        }
        if cue.spoken == nil, let url = files[cue.id], let clip = try? AVAudioPlayer(contentsOf:url) {
            player = clip
            clip.delegate = self
            clip.volume = catalog.clips[cue.id]?.volume ?? 1
            if clip.play() {
                if let trigger = triggerOf[cue.id] { remember(trigger, cue.id) }
                if catalog.clips[cue.id]?.isSound != true { history.played(fallback); sentenceBegins(fallback) }
                watch(g, seconds: clip.duration + 2)
                return
            }
            player = nil
        }
        if gate.phase == .ride {
            // no recording: a number or a target. Rather nothing than a sentence that takes too long
            guard let fits = RideSpeech.line(fallback, clip: cue.spoken == nil ? cue.id : nil, voice: voiceKey, pace: pace) else { playNextCue(); return }
            fallback = fits
        } else if cue.spoken != nil, cue.spoken == addressed {
            addressed = nil
            speakFallback(fallback, as: SpokenText.greet(fallback, name: riderName))
            return
        }
        speakFallback(fallback)
    }

    /// If iOS loses the end of a clip, the coach must neither block for ever nor keep the music quiet.
    private func watch(_ g: Int, seconds: Double) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.generation == g else { return }
            self.player?.stop()
            self.player = nil
            self.measure()
            self.currentSpeech = nil
            self.synthesizer.stopSpeaking(at: .immediate)
            self.playNextCue()
        }
    }

    /// The text of a recording, nil for a sound or if nobody wrote it down. Then the recording itself is played, whatever the voice.
    private func words(_ cue: Cue) -> String? {
        guard cue.spoken == nil, let clip = catalog.clips[cue.id], !clip.isSound else { return nil }
        return english[cue.id] ?? clip.text
    }
    /// The announcements with the first name of the rider: the greeting and the end of the day.
    private func names(_ cue: Cue) -> Bool { triggerOf[cue.id].map { $0.hasPrefix("greeting.") || $0 == VoiceEvent.sessionSaved.rawValue } == true }
    /// The iOS voices there are texts for, English and German.
    public static var iOSVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { SpokenLanguage(voice: $0.language) != nil }.sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }
    /// What the saved choice means on this phone, for the settings and for playing.
    public static func choice(_ saved: String?) -> VoiceChoice {
        VoiceChoice(saved, language: saved.flatMap { AVSpeechSynthesisVoice(identifier: $0)?.language })
    }
    /// The voice that speaks everything instead of the recordings. nil: the recordings.
    private var selectedVoice: AVSpeechSynthesisVoice? {
        guard case .system(let id, _) = Self.savedChoice else { return nil }
        return AVSpeechSynthesisVoice(identifier: id)
    }
    private static var savedChoice: VoiceChoice { choice(UserDefaults.standard.string(forKey: VoiceChoice.key)) }
    /// What the rider hears now, also for the recogniser.
    public static var language: SpokenLanguage { savedChoice.language }
    private var speaksGerman: Bool { Self.language == .german }

    /// `other`: what the voice says for it, German or with the name. Without it the text is English, and no German voice reads that.
    private func speakFallback(_ text: String, as other: String? = nil) {
        guard !text.isEmpty else {
            playNextCue()
            return
        }
        generation += 1
        let u = AVSpeechUtterance(string: SpokenText.prepare(other ?? text))
        u.voice = (other == nil && speaksGerman ? nil : selectedVoice) ?? AVSpeechSynthesisVoice(language: "en-US")
        currentSpeech = u
        speechBegan = now
        synthesizer.speak(u)
        history.played(text); sentenceBegins(text)
        // the measured pace may be wrong, so the limit of the descent also holds for the clock
        watch(generation, seconds: gate.phase == .ride ? RideSpeech.longest : 6 + Double((other ?? text).count) / 6)
    }

    private static let paceKey = "voicePace.v1"
    private var speechBegan = 0.0
    private lazy var pace = Self.savedPace
    private static var savedPace: SpeechPace {
        UserDefaults.standard.data(forKey: paceKey).flatMap { try? JSONDecoder().decode(SpeechPace.self, from: $0) } ?? SpeechPace()
    }
    private var voiceKey: String { selectedVoice?.identifier ?? "en-US" }
    /// Learns how fast the voice reads, from the sentence that has just ended.
    private func measure() {
        guard let u = currentSpeech, pace.learn(u.speechString, voice: u.voice?.identifier == selectedVoice?.identifier ? voiceKey : "en-US", seconds: now - speechBegan) else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(pace), forKey: Self.paceKey)
    }
    /// For the settings: how long the hints of the descent take with the chosen voice. nil: the recordings speak.
    public var ridePaceNote: String? {
        guard selectedVoice != nil else { return nil }
        let clips = catalog.triggers.values.filter { $0.phases.contains(.ride) }.flatMap(\.clips).filter { catalog.clips[$0]?.isSound != true }
        // the shorter wordings are English, so a German text counts under a name without one
        return RideSpeech.note(Dictionary(clips.map { id -> (String, String) in
            let text = text(for: Cue(id))
            return speaksGerman ? ("de." + id, german.say(text) ?? text) : (id, text)
        }) { a, _ in a }, voice: voiceKey, pace: pace)
    }

    // MARK: calls, headphones, restart of the media services

    private func observeSession() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let began = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in self?.interrupted(began) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let lost = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            let before = (n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription).map(Self.isPrivate) ?? false
            Task { @MainActor in self?.routeChanged(lostHeadphones: lost && before) }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rebuild() }
        }
    }

    nonisolated private static func isPrivate(_ route: AVAudioSessionRouteDescription) -> Bool {
        !route.outputs.isEmpty && route.outputs.allSatisfy { [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
    }

    /// Nothing is repeated after a call: it was about a turn or a lift ride that is long over.
    private func interrupted(_ began: Bool) {
        if began {
            if phoneSession { onPhoneInterrupted?() }
            endBeat()
            mix.blocked = true
            perform(gate.hold(.interruption, now: now))
            if speaking { release() }
        } else {
            gate.release(.interruption)
            mix.blocked = gate.stopsMusic
            if !speaking { mix.restore() }
        }
    }

    private func routeChanged(lostHeadphones: Bool) {
        let here = Self.isPrivate(AVAudioSession.sharedInstance().currentRoute)
        if phoneSession && (lostHeadphones || !here) { onPhoneInterrupted?() }
        if lostHeadphones && !here {
            waitsForHeadphones = true
            endBeat()
            mix.blocked = true
            perform(gate.hold(.headphones, now: now))
            onHeadphonesLost?()
            if speaking { release() }
        } else if waitsForHeadphones && here {
            headphonesBack()
        }
    }

    private func headphonesBack() {
        guard waitsForHeadphones else { return }
        waitsForHeadphones = false
        gate.release(.headphones)
        mix.blocked = gate.stopsMusic       // a call may still go on
        if !speaking { mix.restore() }
    }

    private func rebuild() {
        if phoneSession { onPhoneInterrupted?() }
        silence()
        _ = gate.cancel()
        speaking = false
        beatActive = false
        engine = AVAudioEngine()
        node = AVAudioPlayerNode()
        mix.rebuild()
        onAudioReset?()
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
            if flag { self.heard = true; self.playNextCue() } else { self.speakFallback(self.fallback) }
        }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(_ broken: AVAudioPlayer, error: Error?) {
        audioPlayerDidFinishPlaying(broken, successfully: false)
    }

    /// A voice that has to be loaded first can begin long after `speak`.
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speaking, let current = self.currentSpeech, ObjectIdentifier(current) == id, !self.gate.mayStart(self.now) else { return }
            self.currentSpeech = nil
            self.synthesizer.stopSpeaking(at: .immediate)
            self.playNextCue()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.speaking, let current = self.currentSpeech, ObjectIdentifier(current) == id else { return }
            self.measure()
            self.currentSpeech = nil
            self.heard = true
            self.playNextCue()
        }
    }
}
#endif
