import Foundation

struct DebriefCueRouter {
    struct Line: Codable {
        let id,mode,stage,trigger,text,speech:String
    }
    private var spokenRunIDs=Set<String>()
    private let lines:[Line]
    init(lines:[Line]) { self.lines = lines }
    init(data: Data) throws { self.lines=try JSONDecoder().decode([Line].self,from:data) }

    // Only called on explicit debrief request, after OfflineCoach and before the R5 route gate.
    // Passing a route here would not make this a playback safety gate.
    mutating func reserve(runID:String, mode:String, selection:OfflineCoach.Selection) -> Line? {
        guard !runID.isEmpty, !spokenRunIDs.contains(runID) else { return nil }
        let trigger: String
        switch selection {
        case .silent: return nil
        case .offerPause: trigger="reported_tired"
        case .dataCheck: return nil // caller must know exact condition; use UI generic data check otherwise
        case .feedback(let metric,let outcome):
            switch (metric,outcome) {
            case (.edgeGap,.improved): trigger="edge_gap_better"
            case (.edgeGap,.worsened): trigger="edge_gap_worse"
            case (.edgeGap,.improveFocus): trigger="edge_gap_focus"
            case (.switchLag,.improved): trigger="lag_better"
            case (.switchLag,.worsened): trigger="lag_worse"
            case (.switchLag,.improveFocus): trigger="lag_focus"
            case (.rhythmSpread,.improved): trigger="rhythm_better"
            case (.rhythmSpread,.worsened): trigger="rhythm_worse"
            case (.rhythmSpread,.improveFocus): trigger="rhythm_focus"
            default:return nil
            }
        }
        let candidates=lines.filter { $0.stage=="debrief" && $0.trigger==trigger && $0.speech=="stationary_only" }
        let exact=candidates.filter{$0.mode==mode}
        guard exact.count==1, [1,2,3,4,5,6,7,8,9,10].contains(exact[0].text.split(whereSeparator:\.isWhitespace).count) else { return nil }
        spokenRunIDs.insert(runID)
        return exact[0]
    }
}
