/// Which run of the recording the coach is in. After a short stop `SessionEngine` goes on with the same run, so its number,
/// its targets and its series stay too.
public struct RunCounter: Equatable, Sendable {
    /// Of the open run or the one that ended last, as it is saved. 0: none yet.
    public private(set) var number = 0
    private var saved = 0
    private var open = false
    public init() {}

    /// The rider is on the way. `turns`: those the engine has in its open run, 0 as soon as it has closed one.
    /// true: this is a new run.
    public mutating func moving(turns: Int) -> Bool {
        guard !open || turns == 0 else { return false }
        open = true
        number = saved + 1
        return true
    }
    /// The run was closed. `number`: the one it is saved with. A run that does not count leaves its number to the next one.
    public mutating func closed(as number: Int) {
        open = false
        saved = number
    }
}
