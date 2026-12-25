/// How strong the pistes are drawn. They are the content of a map without an own track, where their colour tells the
/// difficulty, and background under one, so that the track stands out. Set on the loaded style, which is not reloaded.
public enum PisteFade {
    public static let layers = ["runs", "runs_at", "runs_halo", "runs_halo_at"]

    public static func opacity(layer: String, daylight: Bool, ownTrack: Bool) -> Double {
        guard daylight, ownTrack else { return 1 }
        return layer.hasPrefix("runs_halo") ? 0.6 : 0.4
    }
}
