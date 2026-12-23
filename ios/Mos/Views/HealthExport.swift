import HealthKit
import MosFusion
import MosStore
import SwiftUI

@MainActor
enum HealthExport {
    #if MOS_HEALTH
    static let available = HKHealthStore.isHealthDataAvailable()
    #else
    static let available = false
    #endif
    private static let store = HKHealthStore()
    private static let distance = HKQuantityType(.distanceDownhillSnowSports)
    private static let energy = HKQuantityType(.activeEnergyBurned)
    private static var types: Set<HKSampleType> { [HKObjectType.workoutType(), distance, energy] }

    static func authorize() async throws -> Bool {
        guard available else { return false }
        try await store.requestAuthorization(toShare:types,read:types)
        return store.authorizationStatus(for:HKObjectType.workoutType()) == .sharingAuthorized
    }

    /// What Health should hold for one ski day, copied before the asynchronous work starts.
    private struct SkiDay {
        struct Descent { let start: Date, end: Date, distance: Double }
        let start: Date, end: Date, height: Double, runs: [Descent]
        @MainActor init?(_ session: Session) {
            guard let end = session.end, end > session.start else { return nil }
            // a manual phone recording is no descent unless the rider says so
            let counted = session.runs.filter {
                let s = $0.summary
                return $0.end > $0.start && s.countsInTotals && (s.phone?.manual != true || s.confirmed == true)
            }
            start = session.start
            self.end = end
            height = counted.reduce(0) { $0 + $1.descent }
            runs = counted.map { Descent(start: $0.start, end: $0.end, distance: $0.distance) }
        }
    }

    // Ski days handed to Health, and those whose last write is not confirmed. The value says if it corrects an older entry.
    private static let daysKey = "healthDays", openKey = "healthOpenDays"
    private static func name(_ session: Session) -> String { String(Int((session.start.timeIntervalSinceReferenceDate * 1000).rounded())) }
    private static var days: [String] { UserDefaults.standard.stringArray(forKey: daysKey) ?? [] }
    private static var waiting: [String: Bool] {
        get { UserDefaults.standard.dictionary(forKey: openKey) as? [String: Bool] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: openKey) }
    }
    private static var enabled: Bool { UserDefaults.standard.bool(forKey: "exportSkiHealth") }
    private static var last: Task<Void, Never>?

    /// Writes the finished ski day. Unconfirmed runs stay out until the rider counts them.
    static func finish(_ session: Session) {
        guard available, enabled else { return }
        let key = name(session)
        if !days.contains(key) { UserDefaults.standard.set(days + [key], forKey: daysKey) }
        write(session, correction: false)
    }

    /// The rider counted or rejected a run. Only days that went through the export are touched.
    static func decided(_ session: Session, counts: Bool) {
        guard available, days.contains(name(session)), enabled || !counts else { return }
        write(session, correction: true)
    }

    /// Repeats writes that failed or were cut off by closing the app.
    static func resume(_ sessions: [Session]) {
        guard available, !waiting.isEmpty else { return }
        var seen = Set<String>()
        for session in sessions where seen.insert(name(session)).inserted {
            if let correction = waiting[name(session)], correction || enabled { write(session, correction: correction, resuming: true) }
        }
    }

    /// Every write marks its objects with a new revision. Old entries of the day go only after the new one is stored.
    /// `written` keeps the stored revision until they are gone, so a repeat then only cleans up and never adds a copy.
    private static let revisionKey = "AltoRevision", writtenKey = "healthWrittenDays"
    private static var written: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: writtenKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: writtenKey) }
    }
    /// Newest revision per day in this app run. An older write still in the queue is skipped.
    private static var newest: [String: String] = [:]

    private static func write(_ session: Session, correction: Bool, resuming: Bool = false) {
        guard let day = SkiDay(session) else { return }
        let key = name(session), before = last
        // a new answer changes the day, so an entry stored for the state before it is outdated
        if !resuming { written[key] = nil }
        let stored = written[key]
        let revision = stored ?? UUID().uuidString
        newest[key] = revision
        waiting[key] = correction || waiting[key] == true
        last = Task {
            await before?.value
            guard newest[key] == revision else { return }
            var saved = stored != nil
            do {
                // Without read access Health still returns the app's own entries, but it has to be asked for once.
                try await store.requestAuthorization(toShare: types, read: types)
                // looked up first: if this fails, nothing is written and no copy can appear
                let old = try await entries(of: day, except: revision)
                if !saved, !day.runs.isEmpty {
                    try await save(day, revision: revision)
                    saved = true
                    if newest[key] == revision { written[key] = revision }
                }
                try await remove(old)
                // a newer answer for this day is still to be written
                guard newest[key] == revision else { return }
                waiting[key] = nil
                written[key] = nil
                UserDefaults.standard.set(correction ? "Ski day corrected" : day.runs.isEmpty ? "No confirmed run to save yet" : "Last ski day saved", forKey: "healthResult")
            } catch {
                let text = saved ? "The ski day is saved, but its older entry is still in Health. Alto tries again at the next start. "
                    : correction ? "The ski day could not be corrected in Health. " : ""
                UserDefaults.standard.set(text + error.localizedDescription, forKey: "healthResult")
            }
        }
    }

    /// What the app wrote for this day, except the given revision. Entries of older versions carry no revision.
    /// The query uses only the documented period predicate. Source and revision are compared here.
    private static func entries(of day: SkiDay, except revision: String) async throws -> [HKSample] {
        let period = HKQuery.predicateForSamples(withStart: day.start.addingTimeInterval(-1), end: day.end.addingTimeInterval(1), options: [.strictStartDate, .strictEndDate])
        let own = HKSource.default().bundleIdentifier
        var found = [HKSample]()
        for type in [HKObjectType.workoutType(), distance, energy] as [HKSampleType] {
            // Without permission for distance or energy nothing can be deleted there. The workout alone is still handled.
            guard type == HKObjectType.workoutType() || store.authorizationStatus(for: type) == .sharingAuthorized else { continue }
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: period)], sortDescriptors: [])
            found += try await query.result(for: store)
        }
        return found.filter { $0.sourceRevision.source.bundleIdentifier == own && $0.metadata?[revisionKey] as? String != revision }
    }

    /// Deletes exactly these objects, all or none. Health lets an app delete only its own.
    private static func remove(_ old: [HKSample]) async throws {
        guard !old.isEmpty else { return }
        try await store.delete(old)
    }

    private static func save(_ day: SkiDay, revision: String) async throws {
        let kg = UserDefaults.standard.double(forKey: "skiWeight")
        let config = HKWorkoutConfiguration()
        config.activityType = .downhillSkiing
        config.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        let mark = [revisionKey: revision]
        var samples = [HKSample]()
        for run in day.runs {
            if run.distance > 0, store.authorizationStatus(for: distance) == .sharingAuthorized {
                samples.append(HKQuantitySample(type: distance, quantity: HKQuantity(unit: .meter(), doubleValue: run.distance), start: run.start, end: run.end, metadata: mark))
            }
            if kg > 0, store.authorizationStatus(for: energy) == .sharingAuthorized {
                // Compendium 19150, active minutes only, less resting metabolic rate.
                let kcal = 3.3 * kg * run.end.timeIntervalSince(run.start) / 3600
                samples.append(HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: run.start, end: run.end, metadata: mark))
            }
        }
        do {
            try await builder.beginCollection(at: day.start)
            try await builder.addMetadata(mark)
            // 0 means the height is unknown
            if day.height > 0 { try await builder.addMetadata([HKMetadataKeyElevationDescended: HKQuantity(unit: .meter(), doubleValue: day.height)]) }
            if !samples.isEmpty {
                try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
                    builder.add(samples) { success, error in
                        if let error { result.resume(throwing: error) }
                        else if success { result.resume() }
                        else { result.resume(throwing: CocoaError(.fileWriteUnknown)) }
                    }
                }
            }
            try await builder.endCollection(at: day.end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
    }
}

struct HealthSettings: View {
    @AppStorage("exportSkiHealth") private var enabled = false
    @AppStorage("skiWeight") private var kg = 0
    @AppStorage("healthResult") private var result = ""
    var body: some View {
        if HealthExport.available {
            Card {
                Toggle("Ski days in Apple Health",isOn:Binding(get:{enabled},set:{ on in
                    guard on else { enabled=false; return }
                    Task {
                        do {
                            enabled = try await HealthExport.authorize()
                            result = enabled ? "Automatic export is on" : "No permission to write"
                        } catch { result=error.localizedDescription }
                    }
                }))
                Stepper(kg == 0 ? "No calorie estimate" : "\(kg) kg",value:$kg,in:0...250)
                Text("Optional body weight for a rough estimate at light effort (4.3 MET), only while skiing down.")
                Text(result).font(.footnote)
            }
        }
    }
}
