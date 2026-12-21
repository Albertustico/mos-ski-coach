import Foundation

// Local debrief layer, upstream of the R5 audio safety gate. No audio or sensor hardware access.
enum OfflineCoach {
    static let policyVersion = "mos.coach.debrief.v1"
    enum Metric: String, Codable, CaseIterable {
        case edgeGap, switchLag, rhythmSpread
        var unit: String { switch self { case .edgeGap: "deg"; case .switchLag: "ms"; case .rhythmSpread: "ratio" } }
    }
    enum Status: String, Codable { case notMeasured, inconclusive, withinTarget, improveFocus, improved, worsened }
    struct Context: Codable, Equatable {
        let equipment, mountProtocol, drill, conditions, featureVersion: String
        var known: Bool { [equipment,mountProtocol,drill,conditions,featureVersion].allSatisfy{ !$0.isEmpty && $0 != "unknown" } }
    }
    struct Quality: Codable {
        let timeCoverage, gapMS, clockU99MS: Double
        let genuine, twoSensors, calibrationValid, rebootInside, clipping: Bool
        var ok: Bool {
            genuine && twoSensors && calibrationValid && !rebootInside && !clipping &&
            (0.95...1).contains(timeCoverage) && (0...40).contains(gapMS) && (0...15).contains(clockU99MS)
        }
    }
    struct Observation: Codable {
        // Already sliced in calibrated coordinates. Each row is a completed turn.
        let id: String, side: Side
        let quality: Quality
        let edgeGap, switchLag, period: Double?
    }
    enum Side: String, Codable { case left,right }
    struct Run: Codable {
        let id, day, segmentGroup: String
        let context: Context
        let turns: [Observation]
    }
    struct Profile: Codable {
        let version: String, metric: Metric
        let targetUpper, repeatabilityMargin: Double
        let independentlyCalibrated: Bool
        var usable: Bool { !version.isEmpty && independentlyCalibrated && targetUpper.isFinite &&
                           targetUpper >= 0 && repeatabilityMargin.isFinite && repeatabilityMargin > 0 }
    }
    struct Value: Codable {
        let metric: Metric
        let value, leftValue, rightValue: Double
        let left, right, included, total: Int
    }
    struct Finding: Codable {
        let status: Status
        let metric: Metric
        let current: Value?
        let reference: Double?
        let margin: Double?
        let baselineRuns: [String]
        let reason: String
    }

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty, xs.allSatisfy({ $0.isFinite }) else { return nil }
        let a=xs.sorted()
        return a[(a.count-1)/2]/2 + a[a.count/2]/2
    }
    static func summarize(_ run: Run, _ metric: Metric) -> Value? {
        guard !run.id.isEmpty, !run.day.isEmpty, !run.segmentGroup.isEmpty, run.context.known,
              (10...500).contains(run.turns.count),
              Set(run.turns.map(\.id)).count == run.turns.count,
              run.turns.allSatisfy({ !$0.id.isEmpty }) else { return nil }
        let rows: [(Side, Double)] = run.turns.compactMap { row in
            guard row.quality.ok else { return nil }
            let x: Double?
            switch metric { case .edgeGap: x=row.edgeGap; case .switchLag: x=row.switchLag; case .rhythmSpread: x=row.period }
            let valid: ClosedRange<Double>
            switch metric { case .edgeGap: valid=0...180; case .switchLag: valid=0...2000; case .rhythmSpread: valid=0.4...10 }
            guard let x, valid.contains(x) else { return nil }
            return (row.side,x)
        }
        let left=rows.filter{$0.0 == .left}.map{$0.1}
        let right=rows.filter{$0.0 == .right}.map{$0.1}
        guard left.count>=5, right.count>=5, Double(rows.count)/Double(run.turns.count)>=0.8 else { return nil }
        func feature(_ a:[Double]) -> Double? {
            guard let m=median(a) else { return nil }
            if metric != .rhythmSpread { return m }
            guard m>0, let mad=median(a.map{abs($0-m)}) else { return nil }
            return 1.4826*mad/m
        }
        guard let a=feature(left), let b=feature(right) else { return nil }
        // Equal side weight even if data are imbalanced; never infer ski load.
        return .init(metric:metric,value:(a+b)/2,leftValue:a,rightValue:b,left:left.count,right:right.count,included:rows.count,total:run.turns.count)
    }

    static func assess(_ run: Run, historical: [Run], profile: Profile) -> Finding {
        let metric = profile.metric
        func result(_ status: Status, _ val: Value? = nil, _ ref: Double? = nil,
                    _ margin: Double? = nil, _ ids: [String] = [], _ why: String) -> Finding {
            .init(status:status,metric:metric,current:val,reference:ref,margin:margin,baselineRuns:ids,reason:why)
        }
        guard let current = summarize(run,metric) else { return result(.notMeasured,nil,nil,nil,[],"insufficientEvidence") }
        guard profile.usable else { return result(.inconclusive,current,nil,nil,[],"profileNotCalibrated") }
        // Caller passes verified-chronological historical runs (oldest -> newest).
        // One per day, excluding target day and segment group. No self-labeling.
        var days=Set<String>(), ids=Set<String>(), groups=Set<String>()
        var base:[(String,Value)]=[]
        for h in historical.reversed() where h.id != run.id && h.day != run.day && h.segmentGroup != run.segmentGroup &&
            h.context == run.context && !days.contains(h.day) && !ids.contains(h.id) && !groups.contains(h.segmentGroup) {
            guard let v=summarize(h,metric) else { continue }
            base.append((h.id,v)); days.insert(h.day); ids.insert(h.id); groups.insert(h.segmentGroup)
            if base.count==5 { break }
        }
        let r = base.map{$0.1.value}, rid=base.map{$0.0}
        guard r.count >= 3, let m=median(r), let mad=median(r.map{abs($0-m)}) else {
            return result(.inconclusive,current,nil,nil,rid,"noComparableBaseline")
        }
        let margin=max(profile.repeatabilityMargin,2*1.4826*mad)
        let delta=current.value-m
        if let mL=median(base.map({$0.1.leftValue})), let mR=median(base.map({$0.1.rightValue})) {
            let dL=current.leftValue-mL, dR=current.rightValue-mR
            // A clear regression on one side must not disappear behind the opposite side.
            if (dL > margin && dR < -margin) || (dR > margin && dL < -margin) {
                return result(.inconclusive,current,m,margin,rid,"sidesDisagree")
            }
        }
        if delta < -margin { return result(.improved,current,m,margin,rid,"repeatableImprovementCandidate") }
        if delta > margin { return result(.worsened,current,m,margin,rid,"repeatableWorseningCandidate") }
        if current.value > profile.targetUpper && r.filter({$0>profile.targetUpper}).count >= 2 {
            return result(.improveFocus,current,m,margin,rid,"recurringAboveTarget")
        }
        return result(current.value <= profile.targetUpper ? .withinTarget:.inconclusive,current,m,margin,rid,"noRobustChange")
    }

    enum Phase { case moving, uncertain, seatedLift, safelyStationary }
    enum Selection: Equatable { case silent, offerPause, dataCheck, feedback(Metric,Status) }
    static func select(_ findings:[Finding], taskMetric:Metric?, phase:Phase,
                       modeFreeSki:Bool, optedIn:Bool, selfReportsTired:Bool,
                       hardwareProblem:Bool) -> Selection {
        guard phase == .safelyStationary || phase == .seatedLift, optedIn else { return .silent }
        if selfReportsTired { return .offerPause }
        if hardwareProblem { return phase == .safelyStationary ? .dataCheck : .silent }
        guard !modeFreeSki, let f=taskMetric, findings.filter({$0.metric==f}).count==1,
              let selected=findings.first(where:{$0.metric==f}) else { return .silent }
        switch selected.status {
        case .improved,.worsened,.improveFocus: return .feedback(f,selected.status)
        default: return .silent
        }
    }
}
