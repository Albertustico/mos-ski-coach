import Foundation
import MosFusion

public struct RecentCueHistory {
    public private(set) var recent:[String] = []
    public init() {}
    public mutating func played(_ line:String) {
        recent.append(line)
        if recent.count > 40 { recent.removeFirst() }
    }
    public func fresh(_ options:[String]) -> String? {
        options.filter { !recent.contains($0) }.randomElement()
    }
}

/// What is meant by the words around the name of a mode or of the music, English and German. Only whole words count: "Heartbeat" is no
/// beat, and "aus" is not in "aushalten".
struct CommandWords {
    let words:[String]
    init(_ s:String) {
        words = s.lowercased().replacingOccurrences(of:"off[- ]piste",with:"offpiste",options:.regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    func has(_ list:Set<String>) -> Bool { words.contains(where:list.contains) }
    func has(phrase:String) -> Bool { (" "+words.joined(separator:" ")+" ").contains(" "+phrase+" ") }

    /// Asks about something instead of wanting it. "Can you …" and "Kannst du …" are requests.
    var isQuestion:Bool {
        guard let first = words.first else { return false }
        return ["what","why","how","when","who","which","where","is","are","does","do","did","was","were","wie","warum","wieso","weshalb","wann","wer",
                "welche","welcher","welches","wo","ist","sind","läuft"].contains(first) && !has(phrase:"do not") || has(["explain","tell","erkläre","erklär","bedeutet"])
    }
    var isNegated:Bool { has(["not","don","never","nicht","nie"]) }
    /// `names`: what is to end. "No" and "kein" only count right before it: "No, change the music".
    func ends(_ names:Set<String>) -> Bool {
        if has(["off","stop","stopp","stoppe","stoppen","stops","end","quit","exit","cancel","aus","ausschalten","ausmachen","abschalten","abstellen",
                "abdrehen","beende","beenden","aufhören","abbrechen"]) { return true }
        return zip(words,words.dropFirst()).contains { ["no","without","kein","keine","keinen","ohne"].contains($0) && names.contains($1) }
    }
}
public enum Ask:String,CaseIterable {
    case symmetry, improvement,remaining,edging,beat,vertical,turns,runs,streak,best,speed,duration,angle,tempo,musicOff,trainingOff
    /// English and German phrases, whatever language the coach speaks.
    public static func parse(_ s:String) -> Self? {
        let q = s.lowercased()
        func has(_ parts:String...) -> Bool { parts.contains { q.contains($0) } }
        let request = CommandWords(s)
        let beat:Set<String> = ["beat","beats"], music = beat.union(["music","musik"])
        let training:Set<String> = ["coach","coaching","training","edging","exercise","drill","challenge","übung"]
        let active = request.has(phrase:"active coach") || request.has(phrase:"aktiver coach") || request.has(phrase:"aktiven coach")
        // off always comes before on, and a question or "don't" changes nothing
        if !request.isQuestion, !request.isNegated {
            if request.has(music) {
                if request.ends(music) { return .musicOff }
                if request.has(beat) || request.has(["change","next","another","other","switch","wechseln","wechsle","wechsel","nächste","andere"]) { return .beat }
            }
            if active || request.has(training.subtracting(["coach"])), request.ends(training.union(["active"])) { return .trainingOff }
            if active || has("aktiv") && has("edging") { return .edging }
        }
        // these answers explain what is measured, and "fehlen", "record" and "tempo" below would take the question away from them
        switch CoachQuestion.parse(s) {
        case .askDataGap, .askOffline, .askSpeedVsRhythm, .askNoScore: return nil
        default: break
        }
        let many = has("wie viele","how many")
        if has("symmetr") { return .symmetry }
        if has("gestern","yesterday") { return .improvement }
        if has("ziel","fehlen","vertical goal","my goal","to my goal","left to go") { return .remaining }
        if has("höhenmeter","vertical") { return .vertical }
        if has("serie","streak","in a row") { return .streak }
        if has("tempo","pro minute","per minute") { return .tempo }
        if many && has("schwünge","kurven","turns") { return .turns }
        if many && has("abfahrten","runs") { return .runs }
        if has("bestwert","rekord","personal best","my best") || request.has(["record","records"]) { return .best }
        if has("wie schnell","geschwindigkeit","how fast","top speed","max speed","maximum speed") { return .speed }
        if has("wie lange","dauer","how long") { return .duration }
        if has("maximal") && has("winkel") || has("max edge","maximum edge","peak edge","highest edge") { return .angle }
        return nil
    }
}
/// The answer to an offer such as "Tap to accept."
public enum Agreement {
    public static func given(_ phrase:String) -> Bool {
        let words = phrase.lowercased().split { !$0.isLetter }.joined(separator:" ")
        return ["yes","yes please","yeah","yep","sure","okay","ok","ja","ja bitte","ja gerne","gerne","klar"].contains(words)
    }
}
public enum Wake {
    public static func tail(_ text:String) -> String? {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard let i = words.indices.last(where:{ $0+1 < words.count && ["hey","hei","hi"].contains(words[$0]) && words[$0+1]=="coach" }) else { return nil }
        return words.dropFirst(i+2).joined(separator:" ")
    }
    /// An unknown speed is not standing still, so then only the lift allows questions.
    public static func allowed(speed:Double?,lift:Bool,wind:Bool)->Bool {
        !wind && (lift || RideSafety.known(speed).map { $0 < 2 } == true)
    }
}

public struct Trophy:Identifiable,Equatable {
    /// Stored in "awards29", so it never changes. Show `title`.
    public let name:String
    public var title:String { name.replacingOccurrences(of:"Ski:IQ",with:ScoreName.title) }
    public let goal:Int
    public let value:Int
    public var id:String { name }
    public var unlocked:Bool { value >= goal }
    public var progress:Double { min(1,max(0,Double(value)/Double(goal))) }
    /// No trophy asks for edge angle, force or speed. "awards29" may still hold older names, they are kept but not shown.
    public static func wall(iq:Int,even:Int,chain:Int,vertical:Int,early:Bool,conditions:Int)->[Trophy] {
        var list = stride(from:100,through:150,by:10).map { Trophy(name:"Ski:IQ \($0) Club",goal:$0,value:iq) }
        list += [10,20,30,50].map { Trophy(name:"\($0) Even Edge Turns",goal:$0,value:even) }
        list += [10,20,30,50].map { Trophy(name:"\($0) Clean Turn Streak",goal:$0,value:chain) }
        list += [5,10,15].map { Trophy(name:"Vertical \($0)k Day",goal:$0*1000,value:vertical) }
        list.append(Trophy(name:"Early Bird First Chair",goal:1,value:early ? 1:0))
        list.append(Trophy(name:"All-Weather Carver",goal:4,value:conditions))
        return list
    }
    /// The same with the runs behind the score, the oldest first. A club opens with one valid Alto:IQ of the present version that
    /// reaches it, in whatever style: every run stands for itself. Until then the progress is the best of the style skied last.
    /// `earned`: names that were unlocked before. They stay, also after a new score version.
    public static func wall(runs:[RunSummary],earned:Set<String>,even:Int,chain:Int,vertical:Int,early:Bool,conditions:Int)->[Trophy] {
        let valid = runs.filter { $0.countsInTotals && $0.interrupted != true && $0.altoIQ != nil && $0.score?.version == AltoScore.currentVersion }
        let top = valid.compactMap(\.altoIQ).max() ?? 0
        let list = wall(iq:valid.comparableScores.max() ?? 0,even:even,chain:chain,vertical:vertical,early:early,conditions:conditions)
        let clubs = list.filter { $0.name.hasPrefix("Ski:IQ") }
        let kept = clubs.filter { earned.contains($0.name) }.map(\.goal).max() ?? 0
        return list.map { t in
            clubs.contains(t) && t.goal <= max(top,kept) ? Trophy(name:t.name,goal:t.goal,value:max(t.goal,t.value)) : t
        }
    }
}
