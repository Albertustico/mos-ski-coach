public extension Metric {
    /// What a value is not, where its name suggests more than two boot sensors can see. nil where the name says it all.
    var bootNote: String? {
        switch self {
        case .centered: return "Boot estimate: it is the lean of your boots, not where your body or weight is."
        case .stability: return "Boot estimate: it follows the boot cuffs, not your body."
        case .angle: return "Boot estimate from boot roll, not the measured angle of the ski on the snow."
        case .early: return "Boot estimate: the timing of the boot roll, not of pressure on the ski."
        case .similarity, .sync: return "Boot estimate: it compares your two boots, not the skis or your knees."
        case .parallel: return "Boot estimate: the angle between your skis is not measured, so skis that always point the same bit inward can go unnoticed."
        case .shape: return "Boot estimate from boot roll, not the line in the snow."
        case .rotation: return "Boot estimate: how fast the boots turn, not your hips or upper body."
        case .separation: return "Estimate from the phone against the boots, not a joint angle."
        case .transition: return "Boot estimate from the movement of both boots."
        case .pressure, .duration, .rhythm: return nil
        }
    }
}
