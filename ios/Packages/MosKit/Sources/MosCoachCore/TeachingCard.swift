import Foundation

/// Teaching examples for different movements. They are drawings by Alto, never a recording, and their steps speak only about
/// the boots, the skis and the timing. What only the rider can feel is in `selfCheck`.
public enum TeachingCard: String, CaseIterable, Sendable {
    case progressiveEdging = "Build the edge gradually"
    case edgeChange = "Change both edges together"
    case shortRhythm = "Keep short turns in time"
    case bumps = "Follow the shape of the bumps"
    /// Uneven snow on a groomed run. No moguls.
    case cutUpSnow = "Stay steady in cut-up snow"
    /// Wet, heavy snow. No powder.
    case slush = "Be patient in slush"
    case smallerWedge = "Make the wedge smaller"
    case roundFinish = "Finish the turn round"
    case softSnow = "Keep both skis up in soft snow"

    public var steps: [String] {
        switch self {
        case .progressiveEdging:
            return ["Start the turn with your skis almost flat.", "Tip both boots a little more all the way to the middle of the turn.",
                    "Let them come back just as evenly."]
        case .edgeChange:
            return ["Finish the turn and start to flatten both skis.", "Let both boots pass through flat at the same moment.",
                    "Tip both onto the new edges together."]
        case .shortRhythm:
            return ["Pick a slow count and turn on every beat.", "Make left and right turns the same length.",
                    "Keep a beat that lets you finish every turn and stop at any time. A faster beat is not a better one."]
        case .bumps:
            return ["Choose one bump for each turn.", "Let your feet come up over the bump and reach down behind it.",
                    "Keep the same beat from bump to bump."]
        case .cutUpSnow:
            return ["Stay on a marked run and choose a pace that leaves you time to react.",
                    "Keep both skis pointing the same way when a pile of snow pushes one of them.",
                    "Let your feet give a little over the piles and keep your own calm beat.",
                    "Round off the turn before you start the next one."]
        case .slush:
            return ["Start each turn gently. Wet snow slows the skis unevenly.",
                    "Turn and tip both skis together, so that neither one is caught alone.",
                    "Make rounder turns and do not force them.",
                    "Take a break or an easier run when the snow gets too heavy."]
        case .smallerWedge:
            return ["Stay on an easy, wide slope where you can stop at any time.",
                    "Start with a comfortable wedge and turn slowly.",
                    "Let the tails come a little closer together as each turn finishes.",
                    "Make the wedge bigger again whenever you want more control."]
        case .roundFinish:
            return ["Keep the turn going until your skis point across the slope as far as you need to stay calm.",
                    "Do not hurry into the next turn.",
                    "Then let both skis go flat and start the new turn gently."]
        case .softSnow:
            return ["Stay in soft snow on a marked, gentle run.",
                    "Stand evenly on both feet and keep your skis close to each other.",
                    "Turn with a calm, round rhythm and let the skis come back up between turns."]
        }
    }

    /// What the two boot sensors can compare with this example.
    public var measured: String {
        switch self {
        case .progressiveEdging: return "Alto estimates how early and how evenly your boots tip."
        case .edgeChange: return "Alto estimates the time between the edge changes of the two boots."
        case .shortRhythm: return "Alto measures how long your turns take."
        case .bumps: return "Alto measures the beat of your turns. How you take each bump, and how light your skis get, is for you to check."
        case .cutUpSnow: return "Alto measures the beat of your turns and how closely the two boots turn together. The snow itself it can only estimate."
        case .slush: return "Alto measures how closely the two boots turn together. How heavy the snow is, only you can tell."
        case .smallerWedge: return "Alto can only suspect a wedge when both boots stand on their inside edges. It cannot measure how wide your wedge is."
        case .roundFinish: return "Alto estimates how steadily your boots tip through the turn. How far across the slope you finish is not measured."
        case .softSnow: return "Alto measures the beat of your turns. How well your skis float is not measured."
        }
    }

    /// Something to notice about the own body. Boot sensors do not see it, so it is never a value.
    public var selfCheck: String? {
        switch self {
        case .cutUpSnow: return "Do your knees stay soft, and does your upper body stay calm while your legs move?"
        case .slush: return "Do you stand on both feet, without leaning back when the snow slows you down?"
        case .shortRhythm: return "Does your upper body stay calm while your legs turn? Does the pole touch come without a rush?"
        case .bumps: return "Do your feet feel light for a moment as you come over each bump?"
        case .softSnow: return "Do both feet feel alike, without sitting back?"
        case .progressiveEdging, .edgeChange, .smallerWedge, .roundFinish: return nil
        }
    }

    /// Cards for a skill in a style. The one for the skill comes first.
    public static func cards(for card: PathSkill) -> [TeachingCard] {
        if let skill = card.skill { return cards(for: skill, in: card.discipline) }
        // cards that have their own lesson; their keys are the titles of the path
        var list: [TeachingCard]
        switch card.title {
        case "Making your snowplow smaller": list = [.smallerWedge]
        case "Making smoother turns", "Tightening your turns": list = [.roundFinish]
        case "Floating in deep snow": list = [.softSnow]
        default: list = [TeachingCard.card(for: card.exercise)].compactMap { $0 }
        }
        list += style(card.discipline).filter { !list.contains($0) }
        return list
    }

    private static func style(_ discipline: Discipline) -> [TeachingCard] {
        switch discipline {
        case .parallel: return [.edgeChange, .cutUpSnow, .slush]
        case .carving: return [.progressiveEdging, .edgeChange]
        case .short: return [.shortRhythm, .edgeChange, .cutUpSnow]
        case .moguls: return [.bumps, .shortRhythm]
        case .powder: return [.shortRhythm]
        }
    }

    public static func cards(for skill: SkiSkill, in discipline: Discipline) -> [TeachingCard] {
        var list: [TeachingCard]
        switch skill {
        case .grip, .angle: list = [.progressiveEdging]
        case .parallel, .dynamic, .control, .balance, .force: list = [.edgeChange]
        case .linking: list = [.shortRhythm]
        case .absorption: list = [.bumps]
        }
        // a round finish belongs to skiing without skidding and to dynamic turns
        if skill == .control || skill == .dynamic { list.append(.roundFinish) }
        list += style(discipline).filter { !list.contains($0) }
        return list
    }

    public static func card(for exercise: Exercise) -> TeachingCard? {
        switch exercise {
        case .tracks: return .progressiveEdging
        case .leapers, .outside: return .edgeChange
        case .steps: return .shortRhythm
        case .javelin, .pivot: return nil
        }
    }

    /// Tilt of a boot in the example, -1...1, over two turns (`u` 0...1). `lag` shows a boot that changes late.
    public static func tilt(_ u: Double, lag: Double = 0) -> Double { sin((u - lag) * 2 * .pi) }
}
