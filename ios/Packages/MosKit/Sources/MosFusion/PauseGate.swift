import Foundation

public struct PauseGate:Sendable {
    private var shock = -Double.infinity
    private var still:Double?
    private var handled = false
    public private(set) var until = -Double.infinity
    public init() {}
    public mutating func sample(t:Double,g:Double,speed:Double?) -> Double? {
        if g > 3.5 && still == nil { shock = t }
        guard let speed, speed >= 0, speed < 1 else {
            still = nil; handled = false
            return nil
        }
        let start = still ?? t
        still = start
        let hit = start-shock <= 3
        guard t-start >= (hit ? 0.6 : 1.5) else { return nil }
        until = max(until,t+(hit ? 2 : 0.4))
        guard !handled else { return nil }
        handled = true
        return hit ? shock-0.25 : start
    }
}
