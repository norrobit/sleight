/// The smooth-scrolling sliders' positions and the presets (decision 3D-d, 2026-12-15).
///
/// Each slider snaps to 10 tick marks, and each mark stands for one saved value. A table rather
/// than a straight line, so the marks can be spaced the way the feel changes (small steps where
/// small changes are felt) instead of evenly. Presets sit exactly on marks, so the selected
/// preset can be worked out from the two saved values alone: nothing extra is saved.
///
/// **Every number here is a placeholder** until Grimm tunes them with the built sliders (3c).
enum SmoothScale {
    /// Step slider, Short → Long: pixels one notch scrolls.
    static let steps: [Double] = [40, 60, 80, 100, 120, 150, 180, 220, 270, 330]
    /// Speed slider, Slow → Fast: milliseconds a glide takes (so the numbers fall as speed rises).
    static let durationsMs: [Double] = [500, 420, 350, 300, 250, 200, 170, 140, 115, 90]

    enum Preset: String, CaseIterable, Sendable {
        case soft, standard, far

        /// Slider positions (step, speed), 0…9.
        var positions: (step: Int, speed: Int) {
            switch self {
            case .soft: (2, 5)       // 80 px, 200 ms: floatier, a little further
            case .standard: (1, 6)   // 60 px, 170 ms: Grimm's tuned settings (2026-12-18)
            case .far: (4, 9)         // 120 px, 90 ms: a quick snap, twice Standard's distance
            }
        }

        var step: Double { SmoothScale.steps[positions.step] }
        var durationMs: Double { SmoothScale.durationsMs[positions.speed] }
    }

    /// The preset these saved values are, or nil (Custom).
    static func preset(step: Double, durationMs: Double) -> Preset? {
        Preset.allCases.first { $0.step == step && $0.durationMs == durationMs }
    }

    /// The slider position closest to a saved value (a hand edit may sit between marks).
    static func position(of value: Double, in table: [Double]) -> Int {
        table.indices.min { abs(table[$0] - value) < abs(table[$1] - value) } ?? 0
    }
}
