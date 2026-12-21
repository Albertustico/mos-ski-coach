import Foundation

enum AnglePlot {
    struct Sample: Sendable, Equatable {
        let t, degrees: Double
        var genuine = true
    }
    enum Status: Equatable, Sendable { case ready, empty, fragmented, invalidWindow }
    struct Snapshot: Sendable {
        let status: Status
        let paths: [[Sample]]
    }
    private struct Bucket {
        var first, low, high, last: Sample
        init(_ s: Sample) { first=s; low=s; high=s; last=s }
        mutating func add(_ s: Sample) {
            last=s
            if s.degrees < low.degrees { low=s }
            if s.degrees > high.degrees { high=s }
        }
        var values: [Sample] {
            var out: [Sample] = []
            for p in [first,low,high,last].sorted(by:{ $0.t < $1.t }) where out.last?.t != p.t {
                out.append(p)
            }
            return out
        }
    }

    // One trace per call, ordered by genuine device time. This is display-only, not a feature filter.
    static func make(_ values: [Sample], from lo: Double, through hi: Double,
                     widthPoints: Double, maxGap: Double) -> Snapshot {
        let dt=hi-lo
        guard lo.isFinite, hi.isFinite, dt.isFinite, dt > 0, widthPoints.isFinite, widthPoints >= 1,
              maxGap.isFinite, maxGap > 0 else { return .init(status:.invalidWindow,paths:[]) }
        let columns = Int(min(1024, widthPoints.rounded(.up)))
        let cap = 4 * columns + 4 * 64
        var all: [[Sample]]=[], path: [Sample]=[]
        var bucket: Bucket?
        var index: Int?
        var previous: Double?
        var watermark = -Double.infinity
        var count=0
        func flushBucket() {
            if let bucket {
                let append=bucket.values
                count += append.count
                path.append(contentsOf:append)
            }
            bucket=nil; index=nil
        }
        func flushPath() {
            flushBucket()
            if !path.isEmpty { all.append(path); path=[] }
            previous=nil
        }
        for s in values {
            if !s.t.isFinite { flushPath(); continue }
            if s.t <= watermark { flushPath(); continue } // never double back in graph time
            watermark=s.t
            if s.t < lo || s.t > hi { flushPath(); continue }
            if !s.genuine || !s.degrees.isFinite || abs(s.degrees) > 180 { flushPath(); continue }
            if let previous, s.t-previous > maxGap { flushPath() }
            let i=min(columns-1,Int(((s.t-lo)/dt)*Double(columns)))
            if i != index { flushBucket(); bucket=Bucket(s); index=i } else { bucket?.add(s) }
            previous=s.t
            if all.count > 64 || count > cap { return .init(status:.fragmented,paths:[]) }
        }
        flushPath()
        guard all.count <= 64, count <= cap else { return .init(status:.fragmented,paths:[]) }
        return .init(status:all.isEmpty ? .empty : .ready,paths:all)
    }
}

enum RunOverlay {
    struct Fix: Sendable, Equatable {
        let t, lat, lon, accuracy: Double
    }
    struct Turn: Sendable {
        let start,end: Double
    }
    // Time-slices accepted GPS segments; no fake switch or interpolated GPS geometry.
    static func lines(_ fixes: [Fix], turn: Turn) -> [[Fix]] {
        guard turn.start.isFinite, turn.end.isFinite, turn.start < turn.end else { return [] }
        var all:[[Fix]]=[], line:[Fix]=[]
        var watermark = -Double.infinity
        func flush() { if line.count >= 2 { all.append(line) }; line=[] }
        for f in fixes {
            guard f.t.isFinite, f.t > watermark else { flush(); continue }
            watermark=f.t
            guard (turn.start...turn.end).contains(f.t), (-90...90).contains(f.lat),
                  (-180...180).contains(f.lon), (0...20).contains(f.accuracy) else { flush(); continue }
            if let last=line.last {
                let dt=f.t-last.t
                let rawLon=abs(f.lon-last.lon)
                let dx=(f.lon-last.lon)*cos((f.lat+last.lat)*Double.pi/360)*111_195
                let dy=(f.lat-last.lat)*111_195
                // Reject bad edges, never label as a safety or actual speed threshold.
                if dt>2.5 || rawLon > 180 || hypot(dx,dy) > 55*dt+last.accuracy+f.accuracy { flush() }
            }
            line.append(f)
        }
        flush()
        return all
    }
}
