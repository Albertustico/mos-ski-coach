import AVFoundation
import CoreLocation
import EventKit
import LocalAuthentication
import MosCore
import Observation
import Speech
import UIKit
import UserNotifications

// MARK: notifications

enum Notifier {
    static func allow() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false }

    static func now(title: String, text: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = text; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Same id replaces the older reminder.
    static func plan(_ id: String, title: String, text: String, at date: Date) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        guard date > Date() else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = text; c.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }
    static func daily(_ id: String, title: String, text: String, minutes: Int) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = text; c.sound = .default
        let t = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: t))
    }
    static func cancel(_ id: String) { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id]) }

    /// Reminder on the evening before for whole days, one hour before for a time of day.
    static func remind(_ i: Item) {
        guard !i.done, let due = i.due else { cancel(i.id.uuidString); return }
        let c = Calendar.current
        let date = i.minutes != nil ? (i.moment ?? due).addingTimeInterval(-3600)
            : c.date(bySettingHour: 17, minute: 0, second: 0, of: c.date(byAdding: .day, value: -1, to: due) ?? due) ?? due
        plan(i.id.uuidString, title: i.type?.title ?? "Erinnerung", text: i.title, at: date)
    }
}

/// Shows notifications also while the app is open.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound, .list] }
}

// MARK: calendar

enum CalendarError: LocalizedError {
    case denied, noCalendar
    var errorDescription: String? {
        self == .denied ? "Der Kalender ist für MO'S nicht erlaubt. Der Termin bleibt in der App gespeichert." : "Auf diesem Gerät gibt es keinen beschreibbaren Kalender."
    }
}

@MainActor
enum CalendarBridge {
    private static let store = EKEventStore()

    static func add(title: String, notes: String, date: Date, minutes: Int?, length: Int = 45) async throws -> String {
        guard try await store.requestFullAccessToEvents() else { throw CalendarError.denied }
        guard let c = store.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }
        let start = Calendar.current.date(byAdding: .minute, value: minutes ?? 0, to: Calendar.current.startOfDay(for: date)) ?? date
        // the same entry is not added twice
        let same = store.events(matching: store.predicateForEvents(withStart: start.addingTimeInterval(-60), end: start.addingTimeInterval(86400), calendars: [c]))
            .first { $0.title == title && abs($0.startDate.timeIntervalSince(start)) < 60 }
        if let same { return same.eventIdentifier ?? "" }
        let e = EKEvent(eventStore: store)
        e.title = title; e.notes = notes; e.calendar = c
        e.startDate = start
        e.isAllDay = minutes == nil
        e.endDate = minutes == nil ? start : start.addingTimeInterval(Double(length) * 60)
        try store.save(e, span: .thisEvent)
        return e.eventIdentifier ?? ""
    }
    static func remove(_ id: String) { if let e = store.event(withIdentifier: id) { try? store.remove(e, span: .thisEvent) } }

    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static func ask() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }
    /// Empty without permission. Nobody is asked here.
    static func events(on day: Date) -> [(title: String, start: Date, end: Date, allDay: Bool)] {
        guard allowed else { return [] }
        let a = Calendar.current.startOfDay(for: day)
        return store.events(matching: store.predicateForEvents(withStart: a, end: a.addingTimeInterval(86400), calendars: nil))
            .sorted { $0.startDate < $1.startDate }.map { ($0.title ?? "Termin", $0.startDate, $0.endDate, $0.isAllDay) }
    }
}

// MARK: network

enum NetError: LocalizedError {
    case offline, status(Int), rateLimited, tooLarge
    var errorDescription: String? {
        switch self {
        case .offline: "Keine Verbindung zum Internet."
        case .status(let n): "Der Server antwortet mit \(n)."
        case .rateLimited: "Die kostenlose Quelle erlaubt gerade keine weiteren Abrufe. Versuche es später."
        case .tooLarge: "Die Antwort ist zu groß."
        }
    }
}

struct Loaded: Sendable { var data: Data; var fetched: Date; var stale: Bool; var problem: String? }

/// GET with timeout, limited retries and a cache on disk. Sends nothing personal.
actor Net {
    static let shared = Net()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 60
        c.httpAdditionalHeaders = ["User-Agent": "MosApp/1.0 (private use)"]
        return URLSession(configuration: c)
    }()
    private let folder: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("net", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// Fresh cache, else the network, else an old cache marked as stale.
    func get(_ url: URL, cache key: String, maxAge: Double) async throws -> Loaded {
        let file = folder.appendingPathComponent(key.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined())
        let old = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Cached<Data>.self, from: $0) }
        if let old, !old.isStale(now: Date(), after: maxAge) { return Loaded(data: old.value, fetched: old.fetched, stale: false) }
        do {
            let d = try await fetch(url)
            let c = Cached(value: d, fetched: Date(), source: url.host ?? "")
            try? JSONEncoder().encode(c).write(to: file, options: .atomic)
            return Loaded(data: d, fetched: c.fetched, stale: false)
        } catch is CancellationError { throw CancellationError() } catch {
            guard let old else { throw error }
            return Loaded(data: old.value, fetched: old.fetched, stale: true, problem: error.localizedDescription)
        }
    }

    func fetch(_ url: URL, limit: Int = 20_000_000) async throws -> Data {
        var attempt = 1
        while true {
            var wait: Double?
            do {
                let (d, r) = try await session.data(from: url)
                let h = r as? HTTPURLResponse
                let code = h?.statusCode ?? 0
                if (200...299).contains(code) {
                    guard d.count <= limit else { throw NetError.tooLarge }
                    return d
                }
                guard Backoff.retryable(status: code) else { throw NetError.status(code) }
                let after = (h?.value(forHTTPHeaderField: "Retry-After") ?? h?.value(forHTTPHeaderField: "X-Rate-Limit-Retry-After-Seconds")).flatMap(Double.init)
                wait = Backoff.delay(attempt: attempt, maxAttempts: 3, cap: 10, retryAfter: after)
                if wait == nil { throw code == 429 ? NetError.rateLimited : NetError.status(code) }
            } catch let e as URLError {
                if e.code == .cancelled { throw CancellationError() }
                guard e.code != .notConnectedToInternet, let w = Backoff.delay(attempt: attempt, maxAttempts: 3, cap: 10) else { throw NetError.offline }
                wait = w
            }
            attempt += 1
            try await Task.sleep(for: .seconds(wait ?? 2))
        }
    }
    func clear() { try? FileManager.default.removeItem(at: folder); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
}

// MARK: location

/// One CLLocationManager for all functions except the ski session. It runs only while somebody uses it.
@MainActor
@Observable
final class Locator: NSObject {
    private(set) var point: GeoPoint?
    private(set) var heading: CLHeading?
    private(set) var status: CLAuthorizationStatus
    private(set) var users: Set<String> = []
    @ObservationIgnored private var handlers: [String: (GeoPoint) -> Void] = [:]
    @ObservationIgnored private var background: Set<String> = []
    @ObservationIgnored var onRegion: ((String) -> Void)?
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    var denied: Bool { status == .denied || status == .restricted }
    var precise: Bool { manager.accuracyAuthorization == .fullAccuracy }

    func start(_ user: String, background bg: Bool = false, _ f: @escaping (GeoPoint) -> Void = { _ in }) {
        users.insert(user)
        handlers[user] = f
        if bg { background.insert(user) }
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        apply()
    }
    func stop(_ user: String) {
        users.remove(user)
        handlers[user] = nil
        background.remove(user)
        apply()
    }
    private func apply() {
        manager.allowsBackgroundLocationUpdates = !background.isEmpty
        manager.showsBackgroundLocationIndicator = !background.isEmpty
        if users.isEmpty {
            manager.stopUpdatingLocation()
            manager.stopUpdatingHeading()
        } else {
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        }
    }

    /// Works as a second safety net. iOS needs "always" for regions while the app is closed.
    func watch(id: String, lat: Double, lon: Double, radius: Double) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: lat, longitude: lon), radius: min(max(radius, 200), manager.maximumRegionMonitoringDistance), identifier: id)
        r.notifyOnExit = false
        manager.startMonitoring(for: r)
    }
    func unwatch() { for r in manager.monitoredRegions { manager.stopMonitoring(for: r) } }
    func askAlways() { manager.requestAlwaysAuthorization() }

    fileprivate func got(_ l: [CLLocation]) {
        for x in l {
            let p = GeoPoint(x)
            point = p
            for f in handlers.values { f(p) }
        }
    }
}

extension GeoPoint {
    init(_ l: CLLocation) {
        self.init(lat: l.coordinate.latitude, lon: l.coordinate.longitude, alt: l.verticalAccuracy > 0 ? l.altitude : nil,
                  time: l.timestamp.timeIntervalSince1970, speed: l.speed, accuracy: l.horizontalAccuracy, course: l.course)
    }
}

extension Locator: CLLocationManagerDelegate {
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { MainActor.assumeIsolated { got(l) } }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) { MainActor.assumeIsolated { heading = h } }
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        MainActor.assumeIsolated {
            status = s
            if !users.isEmpty { apply() }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
    nonisolated func locationManager(_ m: CLLocationManager, didEnterRegion r: CLRegion) {
        let id = r.identifier
        MainActor.assumeIsolated { onRegion?(id) }
    }
}

// MARK: speech recognition

enum Tap {
    /// Not isolated on purpose: the closure runs on the audio thread.
    static func install(_ node: AVAudioNode, size: AVAudioFrameCount, _ f: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: size, format: node.outputFormat(forBus: 0)) { b, _ in f(b) }
    }
    static func level(_ b: AVAudioPCMBuffer) -> Double {
        guard let x = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var s: Float = 0
        for i in 0..<Int(b.frameLength) { s += x[i] * x[i] }
        return Double((s / Float(b.frameLength)).squareRoot())
    }
}

/// The recognition request may be fed from the audio thread.
private final class RequestBox: @unchecked Sendable {
    let request = SFSpeechAudioBufferRecognitionRequest()
}

/// Listens only between start() and stop(). Never in the background without a visible session.
@MainActor
@Observable
final class Listener {
    struct Word: Sendable, Codable { var word: String; var start: Double; var duration: Double; var confidence: Double }
    private(set) var listening = false
    private(set) var text = ""
    private(set) var words: [Word] = []
    private(set) var level = 0.0
    private(set) var problem: String?
    private(set) var offline = false
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var box: RequestBox?
    @ObservationIgnored private var held = false
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var done: ((String) -> Void)?

    static func allow() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { s in c.resume(returning: s == .authorized) }
        }
        return speech ? await AudioHub.microphone() : false
    }

    /// `autoStop`: ends after this many seconds without a new word. `record`: also keeps the sound as a file.
    func start(language: String = "de-DE", autoStop: Double? = 1.6, record: URL? = nil, onDone: @escaping (String) -> Void = { _ in }) async {
        guard !listening else { return }
        problem = nil; text = ""; words = []
        guard await Self.allow() else {
            problem = "Mikrofon oder Spracherkennung ist nicht erlaubt. Du kannst Befehle auch tippen."
            return
        }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: language)), r.isAvailable else {
            problem = "Die Spracherkennung ist für diese Sprache gerade nicht verfügbar."
            return
        }
        do {
            try AudioHub.shared.acquire(.record)
            held = true
            let b = RequestBox()
            b.request.shouldReportPartialResults = true
            b.request.addsPunctuation = true
            offline = r.supportsOnDeviceRecognition
            b.request.requiresOnDeviceRecognition = offline     // the voice stays on the phone whenever iOS can do it
            let node = engine.inputNode
            let f = node.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { throw NSError(domain: "Mos", code: 1, userInfo: [NSLocalizedDescriptionKey: "Kein Mikrofon verfügbar."]) }
            if let record { file = try AVAudioFile(forWriting: record, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: f.channelCount]) }
            let writer = Writer(file)
            Tap.install(node, size: 2048) { [weak self] buffer in
                b.request.append(buffer)
                writer.write(buffer)
                let l = Tap.level(buffer)
                DispatchQueue.main.async { self?.level = l }
            }
            engine.prepare()
            try engine.start()
            box = b
            done = onDone
            listening = true
            task = Self.recognise(r, b.request) { [weak self] t, w, final, failed in
                DispatchQueue.main.async { self?.update(t, w, final, failed, autoStop) }
            }
            if let autoStop { wait(autoStop + 4) }
        } catch {
            problem = error.localizedDescription
            cleanup()
        }
    }

    nonisolated private static func recognise(_ r: SFSpeechRecognizer, _ q: SFSpeechRecognitionRequest,
                                              _ f: @escaping @Sendable (String?, [Word], Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        r.recognitionTask(with: q) { result, error in
            let t = result?.bestTranscription
            let w = t?.segments.map { Word(word: $0.substring, start: $0.timestamp, duration: $0.duration, confidence: Double($0.confidence)) } ?? []
            f(t?.formattedString, w, result?.isFinal ?? false, error != nil)
        }
    }

    private func update(_ t: String?, _ w: [Word], _ final: Bool, _ failed: Bool, _ autoStop: Double?) {
        guard listening || done != nil else { return }
        if let t, !t.isEmpty {
            text = t
            if !w.isEmpty { words = w }
            if let autoStop, listening { wait(autoStop) }
        }
        if final || failed { finish() }
    }

    private func wait(_ s: Double) {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(s))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        guard listening else { return }
        cleanup()
        box?.request.endAudio()
        // the last words need a moment
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.finish()
        }
    }
    func cancel() { done = nil; cleanup(); task?.cancel(); task = nil }

    private func cleanup() {
        silence?.cancel()
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        file = nil
        if held { held = false; AudioHub.shared.release(.record) }
        listening = false
        level = 0
    }
    private func finish() {
        guard let f = done else { return }
        done = nil
        if listening { cleanup() }
        task?.cancel(); task = nil; box = nil
        f(text)
    }

    /// Text of an existing recording.
    static func transcribe(_ url: URL, language: String = "de-DE") async throws -> (text: String, words: [Word]) {
        guard await allow(), let r = SFSpeechRecognizer(locale: Locale(identifier: language)), r.isAvailable else {
            throw NSError(domain: "Mos", code: 2, userInfo: [NSLocalizedDescriptionKey: "Die Spracherkennung ist nicht erlaubt oder nicht verfügbar."])
        }
        let q = SFSpeechURLRecognitionRequest(url: url)
        q.requiresOnDeviceRecognition = r.supportsOnDeviceRecognition
        q.addsPunctuation = true
        q.shouldReportPartialResults = false
        let once = Once()
        return try await withCheckedThrowingContinuation { c in
            _ = r.recognitionTask(with: q) { result, error in
                if let error { if once.first() { c.resume(throwing: error) }; return }
                guard let result, result.isFinal, once.first() else { return }
                let t = result.bestTranscription
                c.resume(returning: (t.formattedString, t.segments.map { Word(word: $0.substring, start: $0.timestamp, duration: $0.duration, confidence: Double($0.confidence)) }))
            }
        }
    }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func first() -> Bool { lock.withLock { defer { used = true }; return !used } }
}

/// Writes audio buffers from the audio thread.
final class Writer: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    init(_ f: AVAudioFile?) { file = f }
    func write(_ b: AVAudioPCMBuffer) { lock.withLock { try? file?.write(from: b) } }
    func close() { lock.withLock { file = nil } }
}

// MARK: Face ID

enum Guardian {
    /// Face ID, with the code of the phone as fallback.
    static func unlock(_ reason: String) async throws {
        let c = LAContext()
        c.localizedFallbackTitle = "Code verwenden"
        var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else {
            throw NSError(domain: "Mos", code: 3, userInfo: [NSLocalizedDescriptionKey: "Auf diesem Gerät ist kein Code eingerichtet. Ohne Code bleibt der Tresor zu."])
        }
        _ = try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }
}
