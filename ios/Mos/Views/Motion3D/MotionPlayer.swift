import Observation
import QuartzCore

/// Clock of the 3D replay. The scene gets every frame directly, the numbers around it change ten times per second.
@MainActor @Observable final class MotionPlayer {
    /// Moment to show in text and charts.
    private(set) var time = 0.0
    private(set) var playing = false
    /// The part that is played: one turn or the whole run.
    private(set) var range = 0.0...0.0
    var rate = 0.5

    @ObservationIgnored private(set) var exact = 0.0
    @ObservationIgnored private var frames: [ObjectIdentifier: (Double) -> Void] = [:]
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: Double?

    func onFrame(_ owner: AnyObject, _ action: ((Double) -> Void)?) { frames[ObjectIdentifier(owner)] = action }

    func select(_ range: ClosedRange<Double>, at start: Double? = nil) {
        pause()
        self.range = range
        seek(start ?? range.lowerBound)
    }

    func seek(_ t: Double) {
        guard t.isFinite else { return }
        exact = min(max(t, range.lowerBound), range.upperBound)
        time = exact
        send()
    }

    func toggle() { playing ? pause() : play() }

    func play() {
        guard !playing, range.upperBound > range.lowerBound else { return }
        if exact >= range.upperBound - 0.05 { seek(range.lowerBound) }
        last = nil
        let link = CADisplayLink(target: Beat { [weak self] in self?.step($0) }, selector: #selector(Beat.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        playing = true
    }

    func pause() {
        link?.invalidate()
        link = nil
        guard playing else { return }
        playing = false
        time = exact
    }

    private func step(_ now: Double) {
        defer { last = now }
        guard let last else { return }
        // after a hiccup the replay continues instead of jumping ahead
        exact = min(exact + min(now - last, 0.1) * rate, range.upperBound)
        if abs(exact - time) >= 0.1 * rate { time = exact }
        send()
        if exact >= range.upperBound { pause() }
    }

    private func send() { for show in frames.values { show(exact) } }

    /// The display link keeps its target alive, so it must not be the player itself.
    @MainActor private final class Beat: NSObject {
        let action: (Double) -> Void
        init(_ action: @escaping (Double) -> Void) { self.action = action }
        @objc func fire(_ link: CADisplayLink) { action(link.timestamp) }
    }
}
