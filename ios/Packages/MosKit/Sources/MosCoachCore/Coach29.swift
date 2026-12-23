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

public enum Ask:String,CaseIterable {
    case symmetry, improvement,remaining,edging,beat,vertical,turns,runs,streak,best,speed,duration,angle,tempo,musicOff
    public static func parse(_ s:String) -> Self? {
        let q = s.lowercased()
        if q.contains("symmetr") { return .symmetry }
        if q.contains("gestern") { return .improvement }
        if q.contains("ziel") || q.contains("fehlen") { return .remaining }
        if q.contains("active coach") || q.contains("aktiv") && q.contains("edging") { return .edging }
        if q.contains("musik aus") || q.contains("stoppe die musik") { return .musicOff }
        if q.contains("beat") || q.contains("musik wechseln") { return .beat }
        if q.contains("höhenmeter") { return .vertical }
        if q.contains("wie viele") && (q.contains("schwünge") || q.contains("kurven")) { return .turns }
        if q.contains("wie viele") && (q.contains("abfahrten") || q.contains("runs")) { return .runs }
        if q.contains("serie") || q.contains("streak") { return .streak }
        if q.contains("bestwert") || q.contains("rekord") { return .best }
        if q.contains("wie schnell") || q.contains("geschwindigkeit") { return .speed }
        if q.contains("wie lange") || q.contains("dauer") { return .duration }
        if q.contains("maximal") && q.contains("winkel") { return .angle }
        if q.contains("tempo") || q.contains("pro minute") { return .tempo }
        return nil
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
    public static func wall(iq:Int,angle:Int,chain:Int,vertical:Int,early:Bool,conditions:Int)->[Trophy] {
        var list = stride(from:100,through:150,by:10).map { Trophy(name:"Ski:IQ \($0) Club",goal:$0,value:iq) }
        list += [40,45,50,55].map { Trophy(name:"Edge Angle \($0)° Master",goal:$0,value:angle) }
        list += [10,20,30,50].map { Trophy(name:"\($0) Clean Turn Streak",goal:$0,value:chain) }
        list += [5,10,15].map { Trophy(name:"Vertical \($0)k Day",goal:$0*1000,value:vertical) }
        list.append(Trophy(name:"Early Bird First Chair",goal:1,value:early ? 1:0))
        list.append(Trophy(name:"All-Weather Carver",goal:4,value:conditions))
        return list
    }
}
