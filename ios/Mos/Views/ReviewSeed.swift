#if DEBUG
import AVFoundation
import Foundation
import MosCoachCore
import MosFusion
import MosMapCore
import MosStore
import SwiftData
import SwiftUI

/// Made-up ski days for the simulator pictures. Not part of release builds, so no measured value can come from here.
@MainActor enum ReviewSeed {
    private struct Style {
        var kind: SwingKind; var turns: Int; var duration: Double; var edge: Double; var speed: Double
        var surface = Surface.grip; var grade = 17.0; var chopped = false; var score = 72.0
    }
    private static let carve = Style(kind: .gs, turns: 14, duration: 2.5, edge: 52, speed: 17, score: 80)
    private static let medium = Style(kind: .medium, turns: 12, duration: 1.9, edge: 41, speed: 13, score: 74)
    private static let short = Style(kind: .short, turns: 16, duration: 1.1, edge: 36, speed: 9, surface: .hard, grade: 22, score: 70)
    private static let bumps = Style(kind: .short, turns: 12, duration: 1.2, edge: 27, speed: 6, surface: .soft, grade: 23, chopped: true, score: 61)

    static func fill(_ store: MosStore) {
        guard seeded.isEmpty else { return }
        let today = Calendar.current.startOfDay(for: Date())
        let days: [(ago: Int, runs: [[Style]])] = [
            (24, [[medium], [short]]),
            (17, [[medium, carve], [bumps]]),
            (9, [[carve], [short, medium], [medium]]),
            (2, [[medium, carve], [short, bumps], [carve, short, medium]]),
        ]
        var random = SplitMix(state: 7)
        for (n, day) in days.enumerated() {
            let morning = today.addingTimeInterval(Double(-day.ago) * 86_400 + 9.4 * 3600)
            guard let session = store.beginSession(at: morning) else { return }
            var clock = 0.0
            for (i, styles) in day.runs.enumerated() {
                let run = make(styles, start: clock, line: i, form: Double(n) * 2.5, poses: n == 3, random: &random)
                add(run, i + 1, morning, session, store)
                clock = run.summary.end + 780
            }
            if n == 1 {
                add(gap(make([medium], start: clock, line: 2, form: 0, random: &random)), 3, morning, session, store)
                clock += 900
            }
            if n == 2 {
                add(pocket(make([medium], start: clock, line: 1, form: 0, random: &random)), 4, morning, session, store)
                clock += 1000
            }
            store.finish(session, at: morning.addingTimeInterval(clock))
            seeded.append(morning)
        }
        incomplete(store, today, &random)
        // one day of the season before
        let old = today.addingTimeInterval(-300 * 86_400 + 10 * 3600)
        guard let session = store.beginSession(at: old) else { return }
        let run = make([medium, short], start: 0, line: 1, form: -4, random: &random)
        add(run, 1, old, session, store)
        store.finish(session, at: old.addingTimeInterval(run.summary.end))
        seeded.append(old)
    }

    /// Runs of the day `incompleteDay` by number.
    enum Case: Int { case long = 1, gap, unconfirmed, noPosition, noAltitude, oneSide, refused, phoneOnly, interrupted }
    static let incompleteDay = 5

    /// One day with a run for every kind of missing data.
    private static func incomplete(_ store: MosStore, _ today: Date, _ random: inout SplitMix) {
        let morning = today.addingTimeInterval(Double(-incompleteDay) * 86_400 + 9.4 * 3600)
        guard let session = store.beginSession(at: morning) else { return }
        var clock = 0.0
        func save(_ run: FinishedRun, _ kind: Case) {
            add(run, kind.rawValue, morning, session, store)
            clock = run.summary.end + 600
        }
        func plain(_ line: Int) -> FinishedRun { make([medium], start: clock, line: line, form: 0, random: &random) }
        save(make([short, medium, carve, short, medium], start: clock, line: 0, form: 0, random: &random), .long)
        save(gap(plain(1)), .gap)
        save(straight(plain(2)), .unconfirmed)
        var run = plain(0)
        // without a position the engine keeps no track, the height comes from the barometer
        run.track = []; run.summary.distance = 0; run.summary.topSpeed = 0
        run.turns = run.turns.map { var t = $0; t.speed = 0; return t }
        save(run, .noPosition)
        run = plain(1)
        run.track = run.track.map { var p = $0; p.alt = 0; return p }
        run.summary.descent = 0
        save(run, .noAltitude)
        run = plain(2)
        let sides = run.turns.map { var t = $0; if t.isRight { t.reliable = false }; return t }
        var half = RunSummary(turns: sides)
        half.start = run.summary.start; half.end = run.summary.end
        half.topSpeed = run.summary.topSpeed; half.distance = run.summary.distance; half.descent = run.summary.descent
        run.turns = sides; run.summary = half
        save(run, .oneSide)
        run = straight(plain(0))
        run.summary.confirmed = false
        save(run, .refused)
        save(pocket(plain(1)), .phoneOnly)
        run = plain(2)
        run.summary.interrupted = true
        save(run, .interrupted)
        store.finish(session, at: morning.addingTimeInterval(clock))
        seeded.append(morning)
    }

    /// Start of every made-up day, so that nothing else can be removed again.
    private static var seeded: [Date] {
        get { UserDefaults.standard.array(forKey: "reviewSeeded") as? [Date] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "reviewSeeded") }
    }

    /// Takes the made-up days and friends away again for the pictures of empty screens. Recorded days stay.
    static func clear(_ model: AppModel) {
        let days = Set(seeded.map { Int($0.timeIntervalSince1970) })
        RunDigests.removing {
            for session in (try? model.store.context.fetch(FetchDescriptor<Session>())) ?? [] where days.contains(Int(session.start.timeIntervalSince1970)) {
                model.store.context.delete(session)
            }
            try? model.store.context.save()
        }
        seeded = []
        for friend in model.crew where friends.contains(where: { $0.id == friend.id }) { model.removeFromCrew(friend) }
        model.updateCrew()
    }

    private static let friends: [CrewEntry] = [("Test A", 128, 61, 96), ("Test B", 97, 48, 0), ("Test C", 0, 0, 0)].enumerated().compactMap { i, f in
        UUID(uuidString: "00000000-0000-4000-8000-00000000000\(i + 1)").map {
            CrewEntry(id: $0, name: f.0, msi: f.1, edge: f.2, moguls: f.3, updated: Date(timeIntervalSince1970: 1_750_000_000),
                       msiGroup: "\(AltoScore.currentVersion)|short", mogulsGroup: "\(AltoScore.currentVersion)|short")
        }
    }
    /// Same way as a file from another iPhone.
    static func addFriends(_ model: AppModel) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("review_crew.json")
        // with the kind of turns of the rider, other kinds are not ranked together
        model.updateCrew()
        let group = model.crew.first(where: model.isMe)?.msiGroup
        let friends = friends.map { f in var f = f; f.msiGroup = group ?? f.msiGroup; return f }
        guard let data = try? CrewEntry.encode(friends), (try? data.write(to: url, options: .atomic)) != nil else { return }
        if let checked = try? model.readCrew(url) { model.addFriends(checked) }
    }

    /// A group with two of the friends, for the screen with groups.
    static func addGroup(_ model: AppModel) {
        var groups = CrewGroups()
        guard let id = groups.add("Weekend") else { return }
        for friend in model.crew.filter({ !model.isMe($0) }).prefix(2) { groups.toggle(friend.id, in: id) }
        UserDefaults.standard.set(try? JSONEncoder().encode(groups), forKey: "crewGroups")
    }

    static func bookmark(_ run: Run) {
        var marks = RunBookmarks()
        marks.toggle(run.mark)
        UserDefaults.standard.set(try? JSONEncoder().encode(marks), forKey: "runBookmarks")
    }

    /// Report after STOP, with a saved descent or with a recording that contains none.
    static func report(saved: Bool) -> AppModel.Report {
        var check = PhoneCheck()
        check.barometer = true; check.accuracy = 6
        check.seconds = saved ? 412 : 95; check.samples = saved ? 20_600 : 4_750; check.swings = saved ? 31 : 4
        var random = SplitMix(state: 3)
        let whole = pocket(make([medium], start: 0, line: 0, form: 0, random: &random))
        let s = whole.summary
        return AppModel.Report(start: Date().addingTimeInterval(-check.seconds), runs: saved ? 1 : 0, turns: saved ? s.turnCount : 0, descent: saved ? s.descent : 0,
                               topSpeed: saved ? s.topSpeed : 0, check: check, whole: saved ? nil : whole)
    }

    /// Short test film with a moving mark for the video studio. nil outside of its picture.
    static func clip() async -> URL? {
        let review = UserDefaults.standard.string(forKey: "review") ?? ""
        guard ["24", "64", "88"].contains(review) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("review_clip.mp4")
        try? FileManager.default.removeItem(at: url)
        let width = 360, height = 640
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        // 88 needs a film that is long enough for the 8 scored turns
        for i in 0..<(review == "88" ? 900 : 240) {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { return nil }
                try? await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let made = buffer else { return nil }
            CVPixelBufferLockBaseAddress(made, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(made), width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                context.setFillColor(red: 0.86, green: 0.91, blue: 0.95, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.setFillColor(red: 0.1, green: 0.16, blue: 0.29, alpha: 1)
                context.fillEllipse(in: CGRect(x: 160 + 90 * sin(Double(i) / 9), y: 300, width: 40, height: 40))
            }
            CVPixelBufferUnlockBaseAddress(made, [])
            guard adaptor.append(made, withPresentationTime: CMTime(value: Int64(i), timescale: 15)) else { return nil }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed ? url : nil
    }

    /// Data gap in the middle of the run. The turns around it are kept.
    private static func gap(_ f: FinishedRun) -> FinishedRun {
        var out = f
        let a = f.summary.start + (f.summary.end - f.summary.start) * 0.45, b = a + 4
        out.turns = f.turns.filter { $0.end < a || $0.start > b }
        var s = RunSummary(turns: out.turns)
        s.start = f.summary.start; s.end = f.summary.end
        s.topSpeed = f.summary.topSpeed; s.distance = f.summary.distance; s.descent = f.summary.descent
        s.hasGap = true
        out.summary = s
        return out
    }

    /// A way down without a detected turn, for example a gondola.
    private static func straight(_ f: FinishedRun) -> FinishedRun {
        var out = f
        var s = RunSummary()
        s.start = f.summary.start; s.end = f.summary.end
        s.topSpeed = f.summary.topSpeed; s.distance = f.summary.distance; s.descent = f.summary.descent
        out.summary = s
        out.turns = []
        out.track = f.track.map { var p = $0; p.edgeLeft = 0; p.edgeRight = 0; return p }
        return out
    }

    private static func add(_ f: FinishedRun, _ number: Int, _ day: Date, _ session: Session, _ store: MosStore) {
        store.add(f, number: number, start: day.addingTimeInterval(f.summary.start), end: day.addingTimeInterval(f.summary.end), to: session)
    }

    private static func pocket(_ f: FinishedRun) -> FinishedRun {
        var out = f
        var phone = PhoneSummary()
        phone.inclination = 28; phone.maxInclination = 41; phone.leftSeconds = 1.9; phone.rightSeconds = 2.0; phone.rhythm = 81
        out.summary.phone = phone
        out.summary.quality = nil; out.summary.msi = nil; out.summary.moIQ = nil
        out.summary.medianEdge = 0; out.summary.maxEdge = 0
        out.turns = f.turns.map { t in
            var m = TurnMetrics()
            m.start = t.start; m.duration = t.duration; m.isRight = t.isRight; m.speed = t.speed; m.inclination = 28
            return m
        }
        out.track = f.track.map { p in var q = p; q.edgeLeft = 0; q.edgeRight = 0; return q }
        return out
    }

    private static func make(_ styles: [Style], start: Double, line: Int, form: Double, poses: Bool = false, random: inout SplitMix) -> FinishedRun {
        var turns: [TurnMetrics] = []
        var track: [TrackPoint] = []
        var t = start, right = true
        // slopes near Hochbrixen, drawn by hand
        var north = 0.0, east = 0.0, altitude = 1580.0 - Double(line) * 40, distance = 0.0, top = 0.0
        let bearing = 0.5 + Double(line) * 0.55
        for style in styles {
            for i in 0..<style.turns {
                let wave = sin(Double(i) * 0.9)
                let duration = style.duration * (1 + 0.07 * wave + random.next(0.04))
                let edge = style.edge + form + 4 * wave + random.next(3)
                let speed = style.speed * (0.92 + 0.1 * Double(i) / Double(style.turns) + random.next(0.03))
                var m = TurnMetrics()
                m.start = t; m.duration = duration; m.isRight = right
                m.maxEdge = edge; m.maxEdgeInside = edge - 5 + random.next(3); m.edgeDifference = m.maxEdge - m.maxEdgeInside
                m.edgeReversal = 5 + random.next(3)
                m.timeTo80 = duration * 0.38; m.earlyEdging = 100 * min(1, max(0, 1 - (0.38 - 0.15) / 0.5)) + random.next(8)
                m.edgeSimilarity = 84 + random.next(8); m.parallelism = 86 + random.next(8)
                m.rollRate = 2 * edge / duration
                m.gPeak = 1.15 + pow(speed / 17, 2) * 0.75 + random.next(0.08); m.gIntegral = m.gPeak * duration * 0.8
                m.lean = 1 + random.next(1.5); m.forwardMove = i % 3 != 0; m.speed = speed
                m.pitchScatter = 2.4 + random.next(0.8); m.outsideLoadShare = 63 + random.next(7)
                m.transitionMS = Int(260 + random.next(60)); m.engagementMS = Int(-120 + random.next(60))
                m.lateralJerk = 14 + random.next(4); m.rotationDPS = 62 + random.next(12)
                m.syncRMS = 3 + random.next(1); m.syncMS = 18
                m.wedge = false; m.drift = false
                m.reliable = i != style.turns - 1
                if edge >= 15 { m.edgingSmoothness = EdgingSmoothness(value: 82 + 6 * wave + random.next(6), confidence: edge >= 30 ? .medium : .low) }
                m.heldEdge = 78 + 5 * wave + random.next(6); m.bootTurn = m.rotationDPS.map { $0 * duration }
                m.prediction = prediction(style, grade: style.grade + random.next(2))
                let base = style.score + form + 5 * wave
                m.quality = quality(balance: base + random.next(5), edging: base - 6 + random.next(6), rotary: base + 4 + random.next(5), rhythm: base + 2 + random.next(6))
                turns.append(m)
                let steps = max(1, Int(duration * 10))
                for k in 0..<steps {
                    let phase = Double(k) / Double(steps)
                    let bend = sin(phase * .pi) * (right ? 1.0 : -1.0)
                    let heading = bearing + cos(phase * .pi) * (right ? 0.75 : -0.75)     // 0 is south, so a right turn lowers it
                    north -= cos(heading) * speed * 0.1; east += sin(heading) * speed * 0.1
                    altitude -= speed * 0.1 * sin(style.grade * .pi / 180) * 0.8
                    distance += speed * 0.1; top = max(top, speed)
                    let compass = remainder(180 - heading * 180 / .pi, 360)
                    func boot(_ angle: Double) -> BootPose { BootPose(roll: bend * angle, pitch: 5 + 3 * cos(phase * .pi), heading: compass) }
                    let boots = poses ? BootPoses(left: boot(right ? edge : m.maxEdgeInside), right: boot(right ? m.maxEdgeInside : edge)) : nil
                    track.append(TrackPoint(t: t + phase * duration, lat: 47.4735 + north / 111_320, lon: 12.2255 + east / 75_250, speed: speed, alt: altitude,
                                            edgeLeft: bend * (right ? edge : m.maxEdgeInside), edgeRight: bend * (right ? m.maxEdgeInside : edge),
                                            g: 1 + abs(bend) * (m.gPeak - 1), boots: boots))
                }
                t += duration
                right.toggle()
            }
            t += 6 // short stop between two styles
        }
        var s = RunSummary(turns: turns)
        s.start = start; s.end = t
        s.topSpeed = top; s.distance = distance; s.descent = (track.first?.alt ?? 0) - altitude
        return FinishedRun(summary: s, turns: turns, jumps: [], track: track)
    }

    // Both types have no public initialiser, their stored form is JSON.
    private static func prediction(_ style: Style, grade: Double) -> SwingPrediction? {
        let row: [String: Any] = ["kind": style.kind.rawValue, "confidence": 82, "surface": style.surface.rawValue, "surfaceConfidence": 74,
                                  "grade": grade, "highBand": 0.2, "chopped": style.chopped]
        return (try? JSONSerialization.data(withJSONObject: row)).flatMap { try? JSONDecoder().decode(SwingPrediction.self, from: $0) }
    }
    private static func quality(balance: Double, edging: Double, rotary: Double, rhythm: Double) -> TurnQuality? {
        let values = ["balance": balance, "edging": edging, "rotary": rotary, "rhythm": rhythm].mapValues { min(100, max(0, $0)) }
        return (try? JSONEncoder().encode(values)).flatMap { try? JSONDecoder().decode(TurnQuality.self, from: $0) }
    }

    /// Same values on every launch, so that pictures can be compared.
    private struct SplitMix {
        var state: UInt64
        mutating func next(_ range: Double) -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return (Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * 2 - 1) * range
        }
    }
}

/// The progress page of the piste that the review runs tell most about. The page itself is the real one: if no made-up run
/// followed a piste with its scored turns, it shows what a rider would then see.
struct ReviewPiste: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \Run.start) private var runs: [Run]
    @State private var page: (directory: PisteDirectory, entry: PisteDirectory.Entry)?

    var body: some View {
        RouteStack {
            if let page { PisteProgressView(directory: page.directory, entry: page.entry) } else { ProgressView() }
        }
        .task {
            guard let directory = await ResortData.directory(),
                  let matches = await PisteRuns.matches(runs, directory: directory, model: model) else { return }
            let told = PisteProgress.histories(matches).values.max {
                $0.groups.reduce(0) { $0 + $1.samples.count } < $1.groups.reduce(0) { $0 + $1.samples.count }
            }?.piste
            let skied = runs.lazy.compactMap { StoredRun.track($0.trackData).flatMap { directory.visit($0).pistes.min() } }.first
            let id = told ?? skied ?? directory.entries.indices.first { !directory.entries[$0].isLift && directory.entries[$0].isNamed }
            if let id { page = (directory, directory.entries[id]) }
        }
    }
}
#endif
