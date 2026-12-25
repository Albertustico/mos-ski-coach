import Foundation

/// The calm beats the app plays itself. They are calculated, so there is no file and nothing to download. 0 stands for other apps.
public enum BeatTrack: Int, CaseIterable, Sendable {
    case glide = 1, pulse, summit
    public var title: String {
        switch self {
        case .glide: return "Glide"
        case .pulse: return "Pulse"
        case .summit: return "Summit"
        }
    }
    /// "Change the music": the next one, and the first one if none is playing.
    public static func after(_ index: Int) -> Self { Self(rawValue: index + 1) ?? .glide }

    public static let rate = 44_100
    private var frames: Int { [27_562, 23_625, 21_000][rawValue - 1] }
    public var beatsPerMinute: Double { 60 * Double(Self.rate) / Double(frames) }
    /// Eight beats that can be repeated without a click: every beat begins and ends at silence.
    public var loop: [Float] {
        let notes = [[110, 165, 220, 330], [131, 196, 262, 294], [147, 220, 294, 370]][rawValue - 1], frames = frames
        return (0..<frames * 8).map { i in
            let beat = i / frames, t = Double(i % frames) / Double(Self.rate)
            let f = Double(notes[(beat * rawValue + beat / 4) % 4]), phase = 2 * Double.pi * t
            let pad = (sin(phase * f) + 0.4 * sin(phase * f * 1.5)) * exp(-5 * t)
            let kick = sin(phase * (52 + 65 * exp(-20 * t))) * exp(-14 * t)
            let fade = min(1, min(t * 150, Double(frames - i % frames) / 400))
            return Float(fade * (0.09 * pad + 0.14 * kick))
        }
    }
}
