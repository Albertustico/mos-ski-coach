/// The ends of the turns while a video is being recorded, taken from the turn counter of the run.
/// The counter also goes down: the engine takes turns back that turn out to be none, and then their ends go too.
public struct FilmedTurns: Equatable, Sendable {
    public private(set) var ends: [Double] = []
    private var total: Int

    /// `total` is the counter as the recording starts.
    public init(total: Int) { self.total = total }

    public mutating func update(total new: Int, at t: Double) {
        if new > total {
            ends.append(contentsOf: repeatElement(t, count: new - total))
        } else {
            // turns from before the recording can be taken back as well, they were never in the list
            ends.removeLast(min(total - new, ends.count))
        }
        total = new
    }
}
