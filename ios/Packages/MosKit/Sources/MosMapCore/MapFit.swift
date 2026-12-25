/// Room a fitted track needs under the Dynamic Island or notch, for maps that reach under the status bar.
public enum MapFit {
    /// `windowInset`: the covered height at the top of the screen. `mapTop`: where the map begins on that screen.
    /// `viewInset`: what the map view itself reports as covered. `applied`: what the map library already adds to every fit.
    public static func extraTop(windowInset: Double, mapTop: Double, viewInset: Double, applied: Double) -> Double {
        max(0, max(windowInset - max(0, mapTop), viewInset) - applied)
    }
}
