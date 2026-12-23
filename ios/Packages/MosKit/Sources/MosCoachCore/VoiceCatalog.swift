import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Where the skier is. Only a confirmed phase allows speech.
public enum VoicePhase: String, Codable, Sendable { case ride, lift, stopped, uncertain }

public enum VoicePriority: String, Codable, Comparable, Sendable {
    case tip, praise, correction, system, answer
    private var rank: Int {
        switch self {
        case .tip: return 0
        case .praise: return 1
        case .correction: return 2
        case .system: return 3
        case .answer: return 4
        }
    }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

public struct VoiceTrigger: Decodable, Sendable {
    /// What happens if none of the clips is installed.
    public enum Fallback: String, Decodable, Sendable { case silence, speech }
    public let id: String
    public let clips: [String]
    public let phases: Set<VoicePhase>
    public let priority: VoicePriority
    public let cooldown: Double
    public let fallback: Fallback
}

public struct VoiceClip: Decodable, Sendable {
    public let id, pack: String
    public let gain: Double         // dB, never above 0: the recordings are only made quieter
    public let seconds: Double
    public let text: String?
    public let size: Int?
    public let sha256: String?
    /// Why no trigger uses this clip.
    public let unused: String?
    /// File name if it is not the id with ".mp3".
    public let file: String?
    public var fileName: String { file ?? id + ".mp3" }
    public var volume: Float { Float(pow(10, min(0, gain) / 20)) }
    public var isSound: Bool { pack == "sfx" || pack == "reward" }
}

/// triggers.json and clips.json: every recording with its trigger, or the reason why it stays silent.
public struct VoiceCatalog: Sendable {
    public let triggers: [String: VoiceTrigger]
    public let clips: [String: VoiceClip]
    public static let empty = VoiceCatalog(triggers: [], clips: [])

    init(triggers: [VoiceTrigger], clips: [VoiceClip]) {
        self.triggers = Dictionary(triggers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.clips = Dictionary(clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    public init(triggers: Data, clips: Data) throws {
        struct A: Decodable { let triggers: [VoiceTrigger] }
        struct B: Decodable { let clips: [VoiceClip] }
        self.init(triggers: try JSONDecoder().decode(A.self, from: triggers).triggers,
                  clips: try JSONDecoder().decode(B.self, from: clips).clips)
    }
    public init(folder: URL) throws {
        try self.init(triggers: Data(contentsOf: folder.appendingPathComponent("triggers.json")),
                      clips: Data(contentsOf: folder.appendingPathComponent("clips.json")))
    }
    public subscript(event: VoiceEvent) -> VoiceTrigger? { triggers[event.rawValue] }
}

/// Finds the recordings that are really on the phone. The packs P0, P1, P2 and SFX are not part of the public
/// repository, so the app has to work without them.
public struct VoiceLibrary: Sendable {
    public struct Pack: Equatable, Sendable {
        public var installed = 0, missing = 0, damaged = 0
        public var complete: Bool { missing == 0 && damaged == 0 }
    }
    public let files: [String: URL]
    public let packs: [String: Pack]

    /// The first folder with an intact file wins. Studio clips have no checksum, they come with the app.
    public init(catalog: VoiceCatalog, folders: [URL], digest: (Data) -> String? = VoiceLibrary.sha256) {
        var files = [String: URL](), packs = [String: Pack]()
        for clip in catalog.clips.values {
            var pack = packs[clip.pack] ?? Pack(), found = false
            for folder in folders where files[clip.id] == nil {
                let url = folder.appendingPathComponent(clip.fileName)
                guard let data = try? Data(contentsOf: url) else { continue }
                found = true
                if Self.intact(data, clip, digest) { files[clip.id] = url }
            }
            if files[clip.id] != nil { pack.installed += 1 } else if found { pack.damaged += 1 } else { pack.missing += 1 }
            packs[clip.pack] = pack
        }
        self.files = files
        self.packs = packs
    }

    private static func intact(_ data: Data, _ clip: VoiceClip, _ digest: (Data) -> String?) -> Bool {
        guard !data.isEmpty, clip.size == nil || clip.size == data.count else { return false }
        guard let expected = clip.sha256, let sum = digest(data) else { return true }
        return sum == expected
    }

    /// Copies the packs from an unzipped folder, e.g. chosen in the Files app. Returns the number of intact clips found.
    public static func install(from source: URL, to target: URL, catalog: VoiceCatalog,
                               digest: (Data) -> String? = VoiceLibrary.sha256) throws -> Int {
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var count = 0
        let wanted = Dictionary(catalog.clips.values.map { ($0.fileName, $0) }, uniquingKeysWith: { a, _ in a })
        let all = FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil)
        while let url = all?.nextObject() as? URL {
            guard let clip = wanted[url.lastPathComponent], clip.sha256 != nil, let data = try? Data(contentsOf: url), intact(data, clip, digest) else { continue }
            try data.write(to: target.appendingPathComponent(clip.fileName), options: .atomic)
            count += 1
        }
        return count
    }

    /// nil where the platform has no CryptoKit. Then only the size is compared.
    public static func sha256(_ data: Data) -> String? {
        #if canImport(CryptoKit)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #else
        return nil
        #endif
    }
}

/// Remembers when each clip and trigger was used, also over app restarts. Dates, because the session clock starts anew.
public struct CueLedger: Codable, Equatable, Sendable {
    private var clips: [String: Double] = [:]
    private var triggers: [String: Double] = [:]
    public init() {}

    /// The clip that was not heard for the longest time. nil: wrong phase, cooldown or no recording installed.
    public func choose(_ trigger: VoiceTrigger, catalog: VoiceCatalog, installed: Set<String>, phase: VoicePhase, now: Date) -> String? {
        guard phase != .uncertain, trigger.phases.contains(phase), rested(trigger, now: now) else { return nil }
        let usable = trigger.clips.filter { installed.contains($0) && catalog.clips[$0]?.unused == nil }
        return usable.enumerated().min { a, b in
            (clips[a.element] ?? 0, a.offset) < (clips[b.element] ?? 0, b.offset)
        }?.element
    }
    public func rested(_ trigger: VoiceTrigger, now: Date) -> Bool {
        guard let last = triggers[trigger.id] else { return true }
        let gap = now.timeIntervalSince1970 - last
        return gap < 0 || gap >= trigger.cooldown       // negative: the clock of the phone was changed
    }
    public mutating func used(_ trigger: String, clip: String?, now: Date) {
        triggers[trigger] = now.timeIntervalSince1970
        if let clip { clips[clip] = now.timeIntervalSince1970 }
    }
}
