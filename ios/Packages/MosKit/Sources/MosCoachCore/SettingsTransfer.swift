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
    static let staying: Set<String> = ["storeRebuilt", "exportSkiHealth", "healthResult", "voicePace.v1", "transferCredit", "restoreDone", "riderRelearn",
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
        /// Written together with the settings. The file may outlive them, and used once more it would undo what the rider has changed since.
        private static let doneKey = "restoreDone"

        public func put(_ settings: Data, replacing: Bool, defaults: UserDefaults = .standard) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (Data([replacing ? 1 : 0]) + settings).write(to: file, options: .atomic)
            defaults.removeObject(forKey: Self.doneKey)
            try? FileManager.default.removeItem(at: aside)
        }

        public enum Outcome: Equatable, Sendable {
            case done
            /// Still waiting for the next start.
            case again
            /// Nobody can read the file. It was put aside.
            case damaged
            /// For the rider.
            public var message: String? {
                switch self {
                case .done: nil
                case .again: "The settings from the other iPhone are not saved yet. Check the free storage, then close Alto and open it again."
                case .damaged: "The settings from the other iPhone could not be read. Your runs are not affected. Choose the backup again to add the settings."
                }
            }
        }

        /// Where settings that nobody can read are kept.
        private var aside: URL { file.deletingLastPathComponent().appendingPathComponent("restore.damaged") }

        /// Call before any setting is read. The file only goes when the settings are saved, otherwise it is done again at the next start.
        /// `synchronize`: only for tests.
        @discardableResult public func apply(to defaults: UserDefaults = .standard, synchronize: (UserDefaults) -> Bool = { $0.synchronize() }) -> Outcome {
            guard isWaiting else {
                defaults.removeObject(forKey: Self.doneKey)
                return .done
            }
            if defaults.bool(forKey: Self.doneKey) {
                if (try? FileManager.default.removeItem(at: file)) != nil { defaults.removeObject(forKey: Self.doneKey) }
                return .done
            }
            guard let data = try? Data(contentsOf: file) else { return .again }
            guard let first = data.first, first <= 1, let settings = SettingsTransfer.read(Data(data.dropFirst())) else {
                try? FileManager.default.removeItem(at: aside)
                try? FileManager.default.moveItem(at: file, to: aside)
                return .damaged
            }
            let here = Dictionary(uniqueKeysWithValues: settings.keys.compactMap { k in defaults.object(forKey: k).map { (k, $0) } })
            for (key, value) in SettingsTransfer.changes(from: settings, to: here, replacing: first == 1) { defaults.set(value, forKey: key) }
            defaults.set(true, forKey: Self.doneKey)
            guard synchronize(defaults) else {
                defaults.removeObject(forKey: Self.doneKey)
                return .again
            }
            if (try? FileManager.default.removeItem(at: file)) != nil { defaults.removeObject(forKey: Self.doneKey) }
            return .done
        }
    }
}
