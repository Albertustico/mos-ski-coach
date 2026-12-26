import Foundation

/// Which settings go to another iPhone, and how they meet the ones that are already there.
public enum SettingsTransfer {
    /// What the rider has chosen, trained and earned.
    static let own: Set<String> = [
        "skiBootSensors", "remoteHUD", "wakeEnabled", "carvePing", "bootFocus", "iceSensitivity", "edgeOffset", "muted", "name", "userID",
        "chestMotion", "voiceID", "lightMap", "speedPath", "techniqueCIL", "whatsNewSeen", "coachSettings.v1",
        "riderSetup", "riderLevel", "skiStyle", "bootFlex", "skiWeight", "riderPhoto",
        "runMarkers", "runBookmarks", "crew", "crewGroups", "awards29", "seasonBadges.v1", "milestones.v1", "runBests.v1", "liftReview",
        "evenChain", "symBest", "longest", "consistent30", "skillTraining.v1", "skillLevels.v1", "skillLevelRecords.v1", "trainingDays.v1",
        "spokenTips", "mos.rider.binary.v1", "mos.rider.binary.v2", "voiceLedger.v1", "zoneOfOldRuns", "healthLedger", "healthDays",
    ]
    static let ownPrefixes = ["base.", "edit.v1.", "levels.v1."]
    /// Belongs to the one iPhone: iOS gives every phone other names for the same sensor, a mounting is only valid for hours, Health asks
    /// for permission on each phone, and the pace was measured with the voice of that phone. The rest is for tests.
    static let staying: Set<String> = ["storeRebuilt", "exportSkiHealth", "healthResult", "voicePace.v1", "transferCredit", "riderRelearn",
                                       "review", "reviewSeeded", "skiDemo", "skiDemoSeconds", "skiStill", "checkMotion", "end"]
    static let stayingPrefixes = ["sensor.", "alto.mount.", "plus2.mount."]

    static func travels(_ key: String) -> Bool { own.contains(key) || ownPrefixes.contains { key.hasPrefix($0) } }

    /// `all`: everything stored for the app, with the keys of iOS.
    public static func data(_ all: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: all.filter { travels($0.key) }, format: .binary, options: 0)
    }

    static func read(_ data: Data) -> [String: Any]? {
        ((try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any])?.filter { travels($0.key) }
    }

    /// What has to be written. `replacing`: this iPhone has no runs of its own, so the settings of the file count. Otherwise only what is
    /// missing here is added, a better best value counts, and lists are put together. Doing it twice changes nothing more.
    static func changes(from file: [String: Any], to here: [String: Any], replacing: Bool) -> [String: Any] {
        if replacing { return file }
        var new = [String: Any]()
        for (key, value) in file {
            guard let mine = here[key] else { new[key] = value; continue }
            switch key {
            case "evenChain", "symBest", "longest", "consistent30":
                if let a = mine as? Int, let b = value as? Int, b > a { new[key] = b }
            case "awards29", "healthDays":
                if let a = mine as? [String], let b = value as? [String] { new[key] = a + b.filter { !a.contains($0) } }
            case "runMarkers":
                if let a = mine as? [Date], let b = value as? [Date] { new[key] = Set(a + b).sorted() }
            case "runBookmarks":
                if let a = mine as? Data, let b = value as? Data, let both = RunBookmarks.joined(a, b) { new[key] = both }
            case "crew":
                // the entry of the old iPhone is the rider too, not a friend
                guard let a = (mine as? Data).flatMap({ try? CrewEntry.decode($0) }), let b = (value as? Data).flatMap({ try? CrewEntry.decode($0) }) else { continue }
                let rider = file["userID"] as? String
                if let both = try? CrewEntry.encode(CrewEntry.merge(b.filter { $0.id.uuidString != rider }, a)) { new[key] = both }
            default: break
            }
        }
        return new
    }

    // MARK: at the next start

    /// The running app has its settings in memory and would write them back. So they wait in a file for the next start.
    public struct Waiting: Sendable {
        private let file: URL
        public init(_ folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
            file = folder.appendingPathComponent("restore.pending")
        }
        public var isWaiting: Bool { FileManager.default.fileExists(atPath: file.path) }

        public func put(_ settings: Data, replacing: Bool) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (Data([replacing ? 1 : 0]) + settings).write(to: file, options: .atomic)
        }

        /// Call before any setting is read. Interrupted, it is done again at the next start.
        public func apply(to defaults: UserDefaults = .standard) {
            guard let data = try? Data(contentsOf: file) else { return }
            if let first = data.first, let settings = SettingsTransfer.read(Data(data.dropFirst())) {
                let here = Dictionary(uniqueKeysWithValues: settings.keys.compactMap { k in defaults.object(forKey: k).map { (k, $0) } })
                for (key, value) in SettingsTransfer.changes(from: settings, to: here, replacing: first == 1) { defaults.set(value, forKey: key) }
                defaults.synchronize()
            }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
