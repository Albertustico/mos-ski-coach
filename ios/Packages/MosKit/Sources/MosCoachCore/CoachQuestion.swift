import Foundation

/// Questions about what the sensors can know, and what the skier says about snow or body. German and English.
/// nil: not one of these, the other answers of the app come next.
public enum CoachQuestion {
    public static func parse(_ phrase: String) -> VoiceEvent? {
        let q = " " + phrase.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        func has(_ parts: String...) -> Bool { parts.contains { q.contains($0) } }

        if let report = report(q) { return report }
        if has("warum", "wieso", "weshalb", "why") {
            if has("sagst du nichts", "sagst du nix", "so still", "so ruhig", "schweig", "quiet", "silent", "not talking") { return .askSilent }
            if has("kein") && has(" iq ", " i q ", "index", "score", "wertung", "punkte") || has("no score") { return .askNoScore }
            if has("lücke", "daten fehl", "fehlen daten", "missing data", "gap in") { return .askDataGap }
        }
        if has("ohne internet", "ohne netz", "offline", "flugmodus", "without internet") { return .askOffline }
        if has("stumm", "leise stellen", "mute you", "wie stoppe ich dich") { return .askMute }
        if has("wie genau", "genauigkeit", "how accurate", "accuracy") { return .askAccuracy }
        if has("was ist", "was bedeutet", "what is", "what does", "wie berechne") {
            if has(" iq ", " i q ", "index", "score", "wertung", "punktzahl") { return .askScore }
            if has("rhythmus", "rhythm") { return .askRhythm }
            if has("rotary", "drehung", "rotation") { return .askRotary }
            if has("gyro") { return .askGyro }
            if has("schuhwinkel", "rollwinkel", "boot roll") { return .askBootRoll }
        }
        if has("wie vergleichst", "how do you compare") { return .askCompared }
        if has("größerer winkel", "grösserer winkel", "mehr winkel", "bigger angle", "more angle") && has("besser", "better", "sollte", "should") { return .askBiggerAngle }
        if has("rutschen", "driften", "skidding") && has("schlecht", "falsch", "schlimm", "bad", "wrong") { return .askStyle }

        // the rest only as a question about the ability to measure, so that "wie war meine Balance" is not caught
        guard has(" miss", " mess", "gemessen", "erkenn", "siehst", " sehen", "weißt", "weisst", "wissen", "feststellen", "measure", "can you tell",
                  "can you see", "do you know", "detect") else { return nil }
        if has("oberkörper", "schulter", "torso", "shoulder", "upper body") { return .askUpperBody }
        if has("schwerpunkt", "center of mass", "centre of mass") { return .askBodyCentre }
        if has("rücklage", "ruecklage", "backseat", "sitting back") { return .askBackseat }
        if has("druck", "belast", "gewicht", "pressure", "weight") { return .askWeight }
        if has("knöchel", "sprunggelenk", "ankle") { return .askAnkle }
        if has("knie", "hüfte", "knee", " hip") { return has("x bein", "a frame", "x beine") ? .askAFrame : .askBodySymmetry }
        if has("x bein", "a frame", "aframe") { return .askAFrame }
        if has("pflug", "wedge", "snowplow") { return .askWedge }
        if has("g kraft", "g kräfte", "g force") { return .askGForce }
        if has("grip", "halt der kante", "kantengriff", "greift") { return .askGrip }
        if has("flach", "plan auf", "flat ski") { return .askFlatSki }
        if has("carv", "geschnitten") { return has("rutsch", "drift", "skid") ? .askMixedTurn : .askCarve }
        if has("rutsch", "drift", "skid") { return .askSkid }
        if has("balance", "neigung nach vorn", "pitch") { return .askPitch }
        if has("kantenwinkel", "kantwinkel", "edge angle") { return .askBootRoll }
        if has("tempo", "speed") && has("rhythm") { return .askSpeedVsRhythm }
        return nil
    }

    /// Only plain statements about oneself or the slope, never a question. "Nicht müde" is no report.
    private static func report(_ q: String) -> VoiceEvent? {
        func has(_ parts: String...) -> Bool { parts.contains { q.contains($0) } }
        guard !has(" nicht ", " kein", " not ", " no ", " bin ich ", " ist es ", " war es ", " am i ", " is it ", " was ", " wie ", " warum ", " why ", " how ") else { return nil }
        let me = has(" ich ", " mir ", " mich ", " mein", " i ", " i m ", " my ")
        let slope = has(" es ist ", " hier ", " piste ", " schnee ", " hang ", " ist ", " it s ", " it is ", " snow ", " slope ")
        if me && has("schmerz", " tut weh ", " tun weh ", " weh ", "verletzt", " hurt", " pain ") { return .reportPain }
        if has("schmerzen", " tut weh ", " tun weh ", " hurts ") { return .reportPain }
        if me && has(" müde ", "erschöpft", " kaputt ", " tired ", " exhausted ") { return .reportTired }
        if me && has(" kalt ", " friere ", " cold ", " freezing ") { return .reportCold }
        if me && has(" fit ", " frisch ", " feel fresh ") { return .reportFresh }
        guard slope else { return nil }
        if has("eisig", " eis ", " icy ", " ice ") { return .reportIce }
        if has(" sulz", "matsch", " slush") { return .reportSlush }
        if has("tiefschnee", "neuschnee", "pulver", " powder ") { return .reportPowder }
        if has(" hart ", "harte piste", " firm ", " hard ") { return .reportFirm }
        if has(" weich ", " soft ") { return .reportSoft }
        if has("wechselnd", "unterschiedlich", " mixed ") { return .reportMixed }
        if has(" steil", " steep ") { return .reportSteep }
        if has(" voll ", "viel los", " crowded ", " busy ") { return .reportCrowded }
        if has(" leicht ", " einfach ", " easy ") { return .reportEasy }
        return nil
    }
}
