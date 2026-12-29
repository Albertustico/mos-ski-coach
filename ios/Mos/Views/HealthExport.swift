import HealthKit
import MosCoachCore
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

    /// What Health should hold for one ski day, copied before the asynchronous work starts. nil while the day is open.
    private static func copy(_ session: Session) -> HealthDay? {
        guard let end = session.end, end > session.start else { return nil }
        // a manual phone recording is no descent unless the rider says so
        let counted = session.runs.filter {
            let s = $0.summary
            return $0.effectiveEnd > $0.start && s.countsInTotals && (s.phone?.manual != true || s.confirmed == true)
        }
        return HealthDay(start: session.start, end: end, height: counted.reduce(0) { $0 + $1.descent },
                         runs: counted.map { .init(start: $0.start, end: $0.effectiveEnd, distance: $0.distance, active: $0.summary.paused == nil ? nil : $0.summary.activeSeconds) })
    }

    // The rules are in HealthLedger. It is stored before anything is asked of Health.
    private static let ledgerKey = "healthLedger", resultKey = "healthResult"
    /// nil if the stored ledger cannot be read. Then nothing is written or deleted: without the IDs a copy could appear.
    private static var ledger: HealthLedger? {
        guard let data = UserDefaults.standard.data(forKey: ledgerKey) else { return HealthLedger() }
        return try? JSONDecoder().decode(HealthLedger.self, from: data)
    }
    @discardableResult private static func change<T>(_ edit: (inout HealthLedger) -> T) -> T? {
        guard var l = ledger else { report("The list of ski days in Health cannot be read. Nothing was changed there."); return nil }
        let answer = edit(&l)
        guard let data = try? JSONEncoder().encode(l) else { return nil }
        UserDefaults.standard.set(data, forKey: ledgerKey)
        return answer
    }
    private static func report(_ text: String) { UserDefaults.standard.set(text, forKey: resultKey) }
    private static var enabled: Bool { UserDefaults.standard.bool(forKey: "exportSkiHealth") }
    private static var last: Task<Void, Never>?

    /// The rider switched the export off. Queued writes save nothing from now on.
    static func optOut() { change { $0.optOut() } }

    /// Writes the finished ski day. Unconfirmed runs stay out until the rider counts them.
    static func finish(_ session: Session) {
        guard available, let day = copy(session) else { return }
        if change({ $0.finish(day, enabled: enabled) }) == true { write(day) }
    }

    /// The rider counted, rejected or deleted a run. Only days that went through the export are touched.
    static func decided(_ session: Session, counts: Bool) {
        guard available, let day = copy(session) else { return }
        if ledger?.entry(day.key) == nil {
            // days saved by an earlier version carry no ID, so nothing of them can be deleted safely
            let old = String(Int((session.start.timeIntervalSinceReferenceDate * 1000).rounded()))
            if UserDefaults.standard.stringArray(forKey: "healthDays")?.contains(old) == true {
                report("This ski day was saved by an earlier version of Alto. Please correct it in the Health app.")
            }
            return
        }
        if change({ $0.changed(day, enabled: enabled) }) == true { write(day) }
    }

    /// Repeats writes that failed or were cut off by closing the app.
    static func resume(_ sessions: [Session]) {
        guard available, let open = ledger?.pending, !open.isEmpty else { return }
        for session in sessions {
            if let day = copy(session), open.contains(day.key) { write(day) }
        }
    }

    private static func write(_ day: HealthDay) {
        let before = last
        last = Task {
            await before?.value
            guard let step = ledger?.step(day, enabled: enabled) else { return }
            do {
                switch step {
                case .hold:
                    // a day that Health never held is simply not created after the switch was off
                    guard ledger?.entry(day.key)?.saved == true else { return }
                    report("Apple Health still holds an earlier state of a ski day. Switch the export on to correct it.")
                case .remove(let ticket): try await remove(ticket)
                case .save(let ticket): try await store(day, ticket)
                }
            } catch is CancellationError {
                // a newer answer or the switch stopped it, the day stays open in the ledger
            } catch {
                report("Apple Health is not up to date. Alto tries again at the next start. \(error.localizedDescription)")
            }
        }
    }

    private static func remove(_ t: HealthLedger.Ticket) async throws {
        // Without read access Health still returns the app's own entries, but it has to be asked for once.
        try await store.requestAuthorization(toShare: types, read: types)
        let found = try await objects(t.session)
        guard ledger?.isCurrent(t) == true else { throw CancellationError() }
        let plan = HealthCleanup(found.map(describe), session: t.session, revision: t.revision)
        try await delete(plan.outdated + plan.leftovers, of: found)
        change { $0.done(t, holdsDay: false) }
        report("Ski day removed from Health")
    }

    private static func store(_ day: HealthDay, _ t: HealthLedger.Ticket) async throws {
        try check(t)
        try await store.requestAuthorization(toShare: types, read: types)
        try check(t)
        // looked up first: if this fails, nothing is written and no copy can appear
        var found = try await objects(t.session)
        try check(t)
        var plan = HealthCleanup(found.map(describe), session: t.session, revision: t.revision)
        if !plan.stored {
            try await delete(plan.leftovers, of: found)
            try check(t)
            try await save(day, t)
            change { $0.stored(t) }
            found = try await objects(t.session)
            plan = HealthCleanup(found.map(describe), session: t.session, revision: t.revision)
            // not visible yet, for example on a locked phone: the earlier entry stays until the new one is seen
            guard plan.stored else { report("The ski day is not confirmed by Health yet. Alto checks at the next start."); return }
        }
        change { $0.stored(t) }
        try await delete(plan.outdated, of: found)
        change { $0.done(t, holdsDay: true) }
        report("Ski day saved in Health")
    }

    private static func check(_ t: HealthLedger.Ticket) throws {
        guard ledger?.maySave(t, enabled: enabled) == true else { throw CancellationError() }
    }

    private static let sessionKey = "AltoSession", revisionKey = "AltoRevision"

    /// What the app wrote for this ski day. Only the ID decides, never a time.
    private static func objects(_ session: UUID) async throws -> [HKSample] {
        let marked = HKQuery.predicateForObjects(withMetadataKey: sessionKey, allowedValues: [session.uuidString])
        let own = HKSource.default().bundleIdentifier
        var found = [HKSample]()
        for type in [HKObjectType.workoutType(), distance, energy] as [HKSampleType] {
            let query = HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: marked)], sortDescriptors: [])
            found += try await query.result(for: store)
        }
        return found.filter { $0.sourceRevision.source.bundleIdentifier == own }
    }

    private static func describe(_ s: HKSample) -> HealthObject {
        HealthObject(id: s.uuid, session: (s.metadata?[sessionKey] as? String).flatMap(UUID.init(uuidString:)),
                     revision: (s.metadata?[revisionKey] as? NSNumber)?.intValue, isWorkout: s is HKWorkout)
    }

    /// One type at a time, so that a missing permission for distance does not keep the workout. Health lets an app delete only its own.
    private static func delete(_ ids: [UUID], of found: [HKSample]) async throws {
        var failure: Error?
        let gone = found.filter { ids.contains($0.uuid) }
        for same in Dictionary(grouping: gone, by: \.sampleType).values {
            do { try await store.delete(same) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private static func save(_ day: HealthDay, _ t: HealthLedger.Ticket) async throws {
        guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            throw HKError(.errorAuthorizationDenied)
        }
        let kg = UserDefaults.standard.double(forKey: "skiWeight")
        let config = HKWorkoutConfiguration()
        config.activityType = .downhillSkiing
        config.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        // With a sync identifier Health replaces an object by a later version instead of keeping both.
        func mark(_ part: String) -> [String: Any] {
            [sessionKey: t.session.uuidString, revisionKey: t.revision,
             HKMetadataKeySyncIdentifier: "alto.\(t.session.uuidString).\(part)", HKMetadataKeySyncVersion: t.revision]
        }
        var samples = [HKSample]()
        for run in day.runs {
            if run.distance > 0, store.authorizationStatus(for: distance) == .sharingAuthorized {
                samples.append(HKQuantitySample(type: distance, quantity: HKQuantity(unit: .meter(), doubleValue: run.distance), start: run.start, end: run.end, metadata: mark("distance.\(run.key)")))
            }
            if kg > 0, store.authorizationStatus(for: energy) == .sharingAuthorized {
                // Compendium 19150, active minutes only, less resting metabolic rate.
                let kcal = 3.3 * kg * run.active / 3600
                samples.append(HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: run.start, end: run.end, metadata: mark("energy.\(run.key)")))
            }
        }
        do {
            try await builder.beginCollection(at: day.start)
            try check(t)
            try await builder.addMetadata(mark("workout"))
            // 0 means the height is unknown
            if day.height > 0 { try await builder.addMetadata([HKMetadataKeyElevationDescended: HKQuantity(unit: .meter(), doubleValue: day.height)]) }
            try check(t)
            if !samples.isEmpty {
                try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
                    builder.add(samples) { success, error in
                        if let error { result.resume(throwing: error) }
                        else if success { result.resume() }
                        else { result.resume(throwing: CocoaError(.fileWriteUnknown)) }
                    }
                }
                try check(t)
            }
            try await builder.endCollection(at: day.end)
            try check(t)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            // Samples handed to the builder may already be stored. What of this revision is left goes again.
            if let found = try? await objects(t.session) {
                try? await delete(HealthCleanup(found.map(describe), session: t.session, revision: t.revision).leftovers, of: found)
            }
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
                    guard on else { enabled=false; HealthExport.optOut(); return }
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
