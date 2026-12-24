import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

public enum SwingKind: String, Codable, CaseIterable, Sendable {
    case short = "Kurzschwung", medium = "Mittelradius", gs = "GS-Carve", drift = "Gedriftet"
    /// Shown in the app. The raw value stays as it is, because saved runs contain it. No radius in it: two boot sensors and GPS do not measure one.
    public var title: String {
        switch self {
        case .short: return "Short turn"
        case .medium: return "Medium turn"
        case .gs: return "Long turn"
        case .drift: return "Skidded"
        }
    }
}
/// How a turn was skied, as coarse as two boot sensors can tell. The size of a turn and whether it was skidded are
/// different things; "carved" cannot be measured and is not claimed for anything that is not `skidded`.
public enum TurnStyle: String, Codable, CaseIterable, Sendable {
    /// `medium` is the wide range in between: not skidded, but neither clearly short nor clearly long.
    case short, medium, long, skidded
    public var title: String {
        switch self {
        case .short: return "Short turns"
        case .medium: return "Medium turns"
        case .long: return "Long turns"
        case .skidded: return "Skidded turns"
        }
    }
}
extension SwingKind {
    /// Never `medium`: that is the lack of a clear one, see `SwingPrediction.style`.
    var clearStyle: TurnStyle {
        switch self {
        case .short: return .short
        case .medium, .gs: return .long
        case .drift: return .skidded
        }
    }
}
public enum Surface: String, Codable, CaseIterable, Sendable {
    case ice = "Eis", hard = "Hartschnee", grip = "Griffig", soft = "Sulz / Tiefschnee"
    /// Shown in the app. The raw value stays as it is, because saved runs contain it.
    public var title: String {
        switch self {
        case .ice: return "Ice"
        case .hard: return "Hard snow"
        case .grip: return "Grippy"
        case .soft: return "Slush / powder"
        }
    }
}
public struct SwingPrediction: Codable, Equatable, Sendable {
    /// The nearest class, also if nothing is near. For everything that is decided or shown use `style`, `snow`, `uneven`.
    public var kind: SwingKind
    /// Relative model value 0...100. It says how much nearer the class is than the others, not how often it is right.
    public var confidence: Int
    /// The same for short, long or skidded: a turn between medium radius and long radius is a long one for certain.
    /// nil in older runs.
    public var styleConfidence: Int?
    /// The same for "not skidded", whatever the length. nil in older runs.
    public var cleanConfidence: Int?
    public var surface: Surface?
    public var surfaceConfidence: Int?
    public var grade: Double?
    public var highBand: Double
    public var chopped: Bool?

    /// Smallest model value that decides anything. A cautious start value, not calibrated with labelled turns from snow.
    public static let decisive = 70
    /// nil if the turn may as well be skidded, or is unlike everything the model knows.
    public var style: TurnStyle? {
        if (styleConfidence ?? confidence) >= Self.decisive { return kind.clearStyle }
        return (cleanConfidence ?? 0) >= Self.decisive ? .medium : nil
    }
    /// nil without vibration data or if the turn lies between the snow types. Soft is soft: slush, powder and
    /// spring snow cannot be told apart.
    public var snow: Surface? { (surfaceConfidence ?? 0) >= Self.decisive ? surface : nil }
    /// Uneven load and vibration, nil if not measured. Moguls, chopped snow and ruts look the same, so this is no mogul run.
    public var uneven: Bool? { chopped }
    public var terrainLabel: String? {
        guard let snow else { return nil }
        if uneven == true { return "Uneven snow" }
        switch snow {
        case .ice: return "Ice"
        case .hard,.grip: return "Firm snow"
        case .soft: return "Soft snow"
        }
    }
}

/// Online nearest-centroid model with bounded, confidence-gated updates.
/// Seeds encode engineering priors. Softmax scores are relative, not calibrated probabilities.
struct PrototypeBank: Sendable {
    let seeds: [[Double]]
    var centers: [[Double]]
    init(_ seeds: [[Double]]) { self.seeds = seeds; centers = seeds }
    /// `sum`: model value of several classes together. Changes nothing.
    func predict(_ x: [Double]) -> (best: Int, confidence: Int, sum: ((Int) -> Bool) -> Int) {
        let distances = centers.map { row in zip(row,x).reduce(0.0) { $0 + pow($1.0-$1.1,2) } }
        let best = distances.indices.min { distances[$0] < distances[$1] }!
        let shares = distances.map { exp((distances[best]-$0)*0.7) }
        let scale = 100 / shares.reduce(0,+) / (1 + 0.045*distances[best])
        return (best,Int(scale.rounded()),{ part in
            Int((scale * shares.indices.filter(part).reduce(0.0) { $0 + shares[$1] }).rounded())
        })
    }
    mutating func learn(_ x: [Double]) {
        let (best,confidence,_) = predict(x)
        guard confidence >= SwingPrediction.decisive else { return }
        for j in x.indices {
            let v = centers[best][j]
            centers[best][j] = clamp(v + 0.04*(x[j]-v),seeds[best][j]-0.45,seeds[best][j]+0.45)
        }
    }
}

public struct AISwingClassifier: Sendable {
    /// What the model sees of one turn.
    struct Features: Sendable {
        var swing: [Double]
        var snow: [Double]?
        var band: Double
        var grade: Double?
        var chopped: Bool?
    }
    private(set) var swing = PrototypeBank([[1,1,1.3,0.2],[2.5,2,2,0.15],[4.3,3.4,2.1,0.15],[2.4,1.6,0.9,3.4]])
    private(set) var snow = PrototypeBank([[4.2,4,1.5],[2.8,2.8,1.1],[1.6,1.8,0.55],[0.65,0.65,0.25]])
    public init() {}

    // 104 Hz lateral acceleration before gravity-load smoothing. The BLE
    // envelope supplies the separate 400 Hz RMS and zero-crossing features.
    static func spectrum(_ samples: [Double]) -> Double {
        guard samples.count >= 16 else { return 0 }
        let n = 256
        let a = Array(samples.suffix(n)), dc = mean(a)
        var real = [Float](repeating: 0,count: n)
        for i in a.indices {
            let taper = 0.5 - 0.5*cos(2 * Double.pi * Double(i)/Double(a.count-1))
            real[i] = Float((a[i]-dc)*taper)
        }
        var power = [Double](repeating: 0,count: n/2)
        #if canImport(Accelerate)
        guard let setup = vDSP_create_fftsetup(8, FFTRadix(kFFTRadix2)) else { return 0 }
        defer { vDSP_destroy_fftsetup(setup) }
        var imag = [Float](repeating: 0,count: n)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zip(setup,&z,1,8,FFTDirection(FFT_FORWARD))
            }
        }
        for k in power.indices { power[k] = Double(real[k]*real[k]+imag[k]*imag[k]) }
        #else
        // Portable reference for testing on hosts without Accelerate.
        for k in power.indices {
            var re = 0.0, im = 0.0
            let omega = 2 * Double.pi * Double(k)/Double(n)
            for i in a.indices {
                re += Double(real[i])*cos(omega*Double(i))
                im += Double(real[i])*sin(omega*Double(i))
            }
            power[k] = re*re + im*im
        }
        #endif
        return power[37...].reduce(0,+)/max(1e-8,power.dropFirst().reduce(0,+))
    }

    static func features(_ m: TurnMetrics, rows: [PairedSample], rms: Double?, zcr: Double?) -> Features {
        let band = Self.spectrum(rows.map { ($0.left.shakeY+$0.right.shakeY)/2 })
        // The vibration is no part of it: on snow it is always there, and it would make every turn a skidded one.
        let slide = clamp((m.lateralJerk ?? 0)/18 + (100-m.parallelism)/50,0,4)
        let x = [clamp(m.duration/0.8,0,5),clamp(m.speed/5,0,5),m.maxEdge/23,slide]
        var result = Features(swing: x, band: band)
        let grades = rows.map { $0.grade ?? hypot($0.slopePitch,$0.beta) }.filter { $0 > 0 }
        if !grades.isEmpty { result.grade = median(grades) }
        if let rms, let zcr, rms >= 8 {
            result.snow = [min(5,rms/45),zcr/48,band*1.6]
            // Uneven loading plus a broad acceleration spectrum. Labels remain estimates.
            let loads = rows.map(\.g).sorted()
            if loads.count >= 32, let grade = result.grade {
                let spread = loads[loads.count*9/10] - loads[loads.count/10]
                result.chopped = spread > 0.75 + min(0.25,grade/100) && band > 0.18 && zcr < 130
            }
        }
        return result
    }

    /// Only looks at the model. The turn may still be rejected, so it must not change anything yet.
    func classify(_ f: Features) -> SwingPrediction {
        let kinds = SwingKind.allCases
        let (kind,confidence,sum) = swing.predict(f.swing)
        var result = SwingPrediction(kind: kinds[kind],confidence: confidence,
                                     styleConfidence: sum { kinds[$0].clearStyle == kinds[kind].clearStyle },
                                     cleanConfidence: sum { kinds[$0] != .drift },
                                     grade: f.grade,highBand: f.band,chopped: f.chopped)
        if let x = f.snow {
            let (index,score,_) = snow.predict(x)
            result.surface = Surface.allCases[index]
            result.surfaceConfidence = score
        }
        return result
    }
    /// Only for turns that were rated and measured without a hole.
    mutating func learn(_ f: Features) {
        swing.learn(f.swing)
        if let x = f.snow { snow.learn(x) }
    }
}

public enum MainTab: String, CaseIterable, Sendable {
    case piste = "Ski", runs = "Analyse", analysis = "Coach"
}
public enum SkiMode: String, CaseIterable, Sendable {
    case track = "Track", flow = "Chairlift Chats", pro = "Skills Training", active = "Active Coach", monitor = "Turn Monitor"
    case beat = "Skiing to the Beat", challenge = "Challenges", restart = "Season Restart"
    public static let primary: [Self] = [.track,.flow,.pro,.active,.monitor]
}
public enum RunGeometry {
    public static func grade(descent: Double,distance: Double) -> Double? {
        guard distance >= 20, descent > 0 else { return nil }
        return ContextScore.grade(drop:descent,distanceH:distance,errH:0,errZ:0)?.center ?? atan2(descent,distance)*180 / .pi
    }
    public static let playbackRates: [Float] = [0.25,0.5,1]
}
