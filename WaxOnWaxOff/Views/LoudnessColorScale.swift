import SwiftUI

/// The waveform's heat-map colours: short-term loudness relative to the file's
/// integrated loudness, on a cool-to-hot scale — blue for quiet stretches,
/// through violet and magenta, to red (light mode) or orange and yellow (dark
/// mode) for the loudest. Lightness moves steadily with loudness as well as
/// hue, so the order still reads in colour-blind vision and in greyscale:
/// light mode darkens toward loud and dark mode brightens, so the loudest
/// stretches always carry the most contrast against the waveform background.
/// Each mode has its own steps, checked against that background for monotone
/// lightness, visible step gaps, a quietest step that still clears 2:1 (so a
/// soft passage keeps its shape) and adjacent steps that stay apart under
/// protanopia and deuteranopia.
nonisolated enum LoudnessColorScale {
    /// LU relative to integrated loudness. Anything outside clamps to the ends:
    /// pauses fall far below −12, and +6 is already a stretch worth checking.
    static let range: ClosedRange<Float> = -12...6

    // OKLCH steps. Light: L 0.70 → 0.44, hue 245° → 38° (blue, violet,
    // magenta, crimson, rust). Dark: L 0.47 → 0.91, hue 268° → 98° (indigo,
    // purple, pink, coral, orange, yellow).
    private static let lightSteps: [UInt32] = [0x58A5E4, 0x8A74E2, 0xB139AB, 0xB60254, 0x902A00]
    private static let darkSteps: [UInt32] = [0x3953A8, 0x9347C2, 0xDB479A, 0xFB794A, 0xFFB258, 0xFCE260]

    /// Where a relative loudness sits on the ramp, 0 (quietest) to 1 (loudest).
    static func position(relativeLU: Float) -> Double {
        let clamped = min(max(relativeLU, range.lowerBound), range.upperBound)
        return Double((clamped - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    static func color(relativeLU: Float, scheme: ColorScheme) -> Color {
        let steps = scheme == .dark ? darkSteps : lightSteps
        let scaled = position(relativeLU: relativeLU) * Double(steps.count - 1)
        let lower = min(Int(scaled), steps.count - 2)
        let t = scaled - Double(lower)
        let a = components(steps[lower]), b = components(steps[lower + 1])
        return Color(
            .sRGB,
            red: a.r + (b.r - a.r) * t,
            green: a.g + (b.g - a.g) * t,
            blue: a.b + (b.b - a.b) * t
        )
    }

    /// The full ramp, for the legend.
    static func gradient(for scheme: ColorScheme) -> Gradient {
        let steps = scheme == .dark ? darkSteps : lightSteps
        return Gradient(colors: steps.map {
            let c = components($0)
            return Color(.sRGB, red: c.r, green: c.g, blue: c.b)
        })
    }

    private static func components(_ hex: UInt32) -> (r: Double, g: Double, b: Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}

/// m:ss, or h:mm:ss from an hour on — the clock a DAW's timeline shows.
nonisolated enum ClockTime {
    static func string(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}
