import Foundation

// perf [name part] ... : runs all measurements whose name contains one of the words.
// Output: name, median time in ms, repetitions, checksum of the result.
let wanted = CommandLine.arguments.dropFirst()

func measure(_ name: String, times: Int = 5, _ work: (inout Sum) throws -> Void) rethrows {
    guard wanted.isEmpty || wanted.contains(where: name.contains) else { return }
    var ms: [Double] = [], sum = Sum()
    for _ in 0..<times {
        sum = Sum()
        let begin = DispatchTime.now().uptimeNanoseconds
        try work(&sum)
        ms.append(Double(DispatchTime.now().uptimeNanoseconds - begin) / 1e6)
    }
    ms.sort()
    print(name.padding(toLength: 44, withPad: " ", startingAt: 0), String(format: "%10.2f ms  x%d  %016llx", ms[times / 2], times, sum.value))
}
