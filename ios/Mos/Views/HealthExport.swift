import HealthKit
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
        try await store.requestAuthorization(toShare:types,read:[])
        return store.authorizationStatus(for:HKObjectType.workoutType()) == .sharingAuthorized
    }

    static func finish(_ session: Session) {
        let defaults = UserDefaults.standard
        guard available,defaults.bool(forKey:"exportSkiHealth") else { return }
        let start = session.start, end = session.end ?? Date()
        let runs = session.runs.filter { $0.end > $0.start && $0.summary.phone?.manual != true }
        guard !runs.isEmpty, end > start else { return }
        let kg = defaults.double(forKey:"skiWeight")
        let config = HKWorkoutConfiguration()
        config.activityType = .downhillSkiing
        config.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore:store,configuration:config,device:.local())
        let descent = runs.reduce(0.0) { $0 + $1.descent }
        var samples = [HKSample]()
        for run in runs {
            if run.distance > 0, store.authorizationStatus(for:distance) == .sharingAuthorized {
                samples.append(HKQuantitySample(type:distance,quantity:HKQuantity(unit:.meter(),doubleValue:run.distance),start:run.start,end:run.end))
            }
            if kg > 0, store.authorizationStatus(for:energy) == .sharingAuthorized {
                // Compendium 19150, active minutes only, less resting metabolic rate.
                let kcal = 3.3 * kg * run.end.timeIntervalSince(run.start) / 3600
                samples.append(HKQuantitySample(type:energy,quantity:HKQuantity(unit:.kilocalorie(),doubleValue:kcal),start:run.start,end:run.end))
            }
        }
        Task {
            do {
                try await builder.beginCollection(at:start)
                try await builder.addMetadata([HKMetadataKeyElevationDescended:HKQuantity(unit:.meter(),doubleValue:descent)])
                if !samples.isEmpty {
                    try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
                        builder.add(samples) { success,error in
                            if let error { result.resume(throwing:error) }
                            else if success { result.resume() }
                            else { result.resume(throwing:CocoaError(.fileWriteUnknown)) }
                        }
                    }
                }
                try await builder.endCollection(at:end)
                _ = try await builder.finishWorkout()
                defaults.set("Letzter Skitag gesichert",forKey:"healthResult")
            } catch {
                builder.discardWorkout()
                defaults.set(error.localizedDescription,forKey:"healthResult")
            }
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
                Toggle("Skitage in Apple Health",isOn:Binding(get:{enabled},set:{ on in
                    guard on else { enabled=false; return }
                    Task {
                        do {
                            enabled = try await HealthExport.authorize()
                            result = enabled ? "Automatischer Export aktiv" : "Keine Schreibberechtigung"
                        } catch { result=error.localizedDescription }
                    }
                }))
                Stepper(kg == 0 ? "Ohne Kalorienschätzung" : "\(kg) kg",value:$kg,in:0...250)
                Text("Optionales Körpergewicht für eine grobe Schätzung bei leichter Belastung (4,3 MET), nur während der Abfahrten.")
                Text(result).font(.footnote)
            }
        }
    }
}
