import Foundation

/// What a `loudnorm=print_format=json` run measured, as Doubles. WaxOff reads
/// only the measurements: the filter's own normalization is never used, since
/// it treats `linear=true` as a request, and changes the level from moment to
/// moment when the loudness range or a peak does not suit it.
struct LoudnormMeasurements: Sendable {
    var inputI: Double
    var inputTP: Double
    var inputLRA: Double
    var inputThresh: Double

    nonisolated init?(json: [String: Any]) {
        guard let inputI = Self.parseNumber(json["input_i"]),
              let inputTP = Self.parseNumber(json["input_tp"]),
              let inputLRA = Self.parseNumber(json["input_lra"]),
              let inputThresh = Self.parseNumber(json["input_thresh"])
        else { return nil }
        self.inputI = inputI
        self.inputTP = inputTP
        self.inputLRA = inputLRA
        self.inputThresh = inputThresh
    }

    /// The filter measures `-inf` in a silent or near-silent input, which gives
    /// no gain to apply.
    nonisolated var isFinite: Bool {
        inputI.isFinite && inputTP.isFinite && inputLRA.isFinite && inputThresh.isFinite
    }

    /// The one gain, in dB, that takes the whole file to `targetLUFS`.
    nonisolated func gain(toReach targetLUFS: Double) -> Double {
        targetLUFS - inputI
    }

    /// How far that gain would put the highest peak over the ceiling, in dB:
    /// the most the limiter has to take off. Zero when the peak stays under it.
    nonisolated func peakExcess(targetLUFS: Double, ceiling: Double) -> Double {
        max(0, inputTP + gain(toReach: targetLUFS) - ceiling)
    }

    /// Past this loudness range, in LU, the Console says the mix stays uneven.
    nonisolated static let wideLoudnessRange = 9.0

    /// Past this much limiting, in dB, the Console says what it costs.
    nonisolated static let heavyLimiting = 3.0

    /// What one constant gain will not do for this mix, for the Console.
    nonisolated func advice(targetLUFS: Double, ceiling: Double) -> [String] {
        var lines: [String] = []
        if inputLRA > Self.wideLoudnessRange {
            lines.append(String(
                format: "⚠ Loudness range %.1f LU is wide. The whole file gets one gain, so its quiet and loud parts stay as far apart as they are. To bring them closer, level the mix first.",
                inputLRA))
        }
        let excess = peakExcess(targetLUFS: targetLUFS, ceiling: ceiling)
        if excess > Self.heavyLimiting {
            lines.append(String(
                format: "⚠ The highest peak would be %.1f dB over the %.1f dBTP ceiling, so the limiter has a lot to take off. The result can be quieter than the target. A lower target needs less limiting.",
                excess, ceiling))
        }
        return lines
    }

    /// "measured: -22.4 LUFS  |  TP -1.5 dBTP  |  LRA 5.0 LU" — one-line
    /// summary suitable for the user-facing processing log.
    nonisolated var formattedSummary: String {
        String(
            format: "measured: %.1f LUFS  |  TP %.1f dBTP  |  LRA %.1f LU",
            inputI, inputTP, inputLRA
        )
    }

    private nonisolated static func parseNumber(_ value: Any?) -> Double? {
        if let num = value as? Double { return num }
        if let str = value as? String { return Double(str) }
        return nil
    }
}
