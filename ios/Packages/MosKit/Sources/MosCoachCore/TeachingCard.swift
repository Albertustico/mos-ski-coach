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
        }
    }

    /// What the two boot sensors can compare with this example.
    public var measured: String {
        switch self {
        case .progressiveEdging: return "Alto estimates how early and how evenly your boots tip."
        case .edgeChange: return "Alto estimates the time between the edge changes of the two boots."
        case .shortRhythm: return "Alto measures how long your turns take."
        case .bumps: return "Alto measures the beat of your turns. How you take each bump is for you to check."
        case .cutUpSnow: return "Alto measures the beat of your turns and how closely the two boots turn together. The snow itself it can only estimate."
        case .slush: return "Alto measures how closely the two boots turn together. How heavy the snow is, only you can tell."
        }
    }

    /// Something to notice about the own body. Boot sensors do not see it, so it is never a value.
    public var selfCheck: String? {
        switch self {
        case .cutUpSnow: return "Do your knees stay soft, and does your upper body stay calm while your legs move?"
        case .slush: return "Do you stand on both feet, without leaning back when the snow slows you down?"
        case .shortRhythm: return "Does your upper body stay calm while your legs turn? Does the pole touch come without a rush?"
        case .progressiveEdging, .edgeChange, .bumps: return nil
        }
    }

    /// Cards for a skill in a style. The one for the skill comes first.
    public static func cards(for card: PathSkill) -> [TeachingCard] {
        if let skill = card.skill { return cards(for: skill, in: card.discipline) }
        var list = [TeachingCard.card(for: card.exercise)].compactMap { $0 }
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
