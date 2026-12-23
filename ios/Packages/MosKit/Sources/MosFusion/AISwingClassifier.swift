import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

public enum SwingKind: String, Codable, CaseIterable, Sendable {
    case short = "Kurzschwung", medium = "Mittelradius", gs = "GS-Carve", drift = "Gedriftet"
    /// Shown in the app. The raw value stays as it is, because saved runs contain it.
    public var title: String {
        switch self {
        case .short: return "Short turn"
        case .medium: return "Medium radius"
        case .gs: return "Long radius"
        case .drift: return "Skidded"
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
    public var kind: SwingKind
    public var confidence: Int
    public var surface: Surface?
    public var surfaceConfidence: Int?
    public var grade: Double?
    public var highBand: Double
    public var chopped: Bool?
    public var terrainLabel: String? {
        guard let surface else { return nil }
        if chopped == true { return "Chopped / bumps" }
        switch surface {
        case .ice: return "Ice"
        case .hard,.grip: return "Groomed"
        case .soft: return "Powder / soft"
        }
    }
}

/// Online nearest-centroid model with bounded, confidence-gated updates.
/// Seeds encode engineering priors. Softmax scores are relative, not calibrated probabilities.
struct PrototypeBank: Sendable {
    let seeds: [[Double]]
    var centers: [[Double]]
    init(_ seeds: [[Double]]) { self.seeds = seeds; centers = seeds }
    mutating func predict(_ x: [Double]) -> (Int,Int) {
        let distances = centers.map { row in zip(row,x).reduce(0.0) { $0 + pow($1.0-$1.1,2) } }
        let best = distances.indices.min { distances[$0] < distances[$1] }!
        let mass = distances.reduce(0.0) { $0 + exp((distances[best]-$1)*0.7) }
        let confidence = Int((100 / mass / (1 + 0.045*distances[best])).rounded())
        if confidence >= 70 {
            for j in x.indices {
                let v = centers[best][j]
                centers[best][j] = clamp(v + 0.04*(x[j]-v),seeds[best][j]-0.45,seeds[best][j]+0.45)
            }
        }
        return (best,confidence)
    }
}

public struct AISwingClassifier: Sendable {
    private var swing = PrototypeBank([[1,1,1.3,0.2],[2.5,2,2,0.15],[4.3,3.4,2.1,0.15],[2.4,1.6,0.9,3.4]])
    private var snow = PrototypeBank([[4.2,4,1.5],[2.8,2.8,1.1],[1.6,1.8,0.55],[0.65,0.65,0.25]])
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

    mutating func classify(_ m: TurnMetrics, rows: [PairedSample], rms: Double?, zcr: Double?) -> SwingPrediction {
        let band = Self.spectrum(rows.map { ($0.left.linY+$0.right.linY)/2 })
        let slide = clamp((m.lateralJerk ?? 0)/18 + (100-m.parallelism)/50 + band*0.65,0,4)
        let x = [clamp(m.duration/0.8,0,5),clamp(m.speed/5,0,5),m.maxEdge/23,slide]
        let (kind,confidence) = swing.predict(x)
        var result = SwingPrediction(kind: SwingKind.allCases[kind],confidence: confidence,highBand: band)
        let grades = rows.map { hypot($0.slopePitch,$0.beta) }.filter { $0 > 0 }
        if !grades.isEmpty { result.grade = median(grades) }
        if let rms, let zcr, rms >= 8 {
            let (index,score) = snow.predict([min(5,rms/45),zcr/48,band*1.6])
            result.surface = Surface.allCases[index]
            result.surfaceConfidence = score
            // Uneven loading plus a broad acceleration spectrum. Labels remain estimates.
            let loads = rows.map(\.g).sorted()
            if loads.count >= 32, let grade = result.grade {
                let spread = loads[loads.count*9/10] - loads[loads.count/10]
                result.chopped = spread > 0.75 + min(0.25,grade/100) && band > 0.18 && zcr < 130
            }
        }
        return result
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
