import SwiftUI

/// WaxOn's processing stages, left to right in the order `AudioProcessor` runs
/// them: high-pass, phase rotation, leveling (Loud Spots or Dynamic Leveling),
/// loudness normalization.
struct WaxOnControlBar: View {
    @Bindable var viewModel: ContentViewModel

    var body: some View {
        SignalChainBar {
            SignalChainStage(isActive: viewModel.settings.highPassEnabled) {
                SignalChainSwitchCell(
                    label: "HIGH\nPASS",
                    caption: "80 Hz — removes rumble & proximity",
                    help: "80 Hz high-pass — removes rumble and proximity effect. DC offset is always removed regardless of this setting.",
                    isOn: $viewModel.settings.highPassEnabled
                )
            }

            SignalFlowArrow()

            SignalChainStage(isActive: viewModel.settings.phaseRotationEnabled) {
                SignalChainSwitchCell(
                    label: "PHASE\nROTATION",
                    caption: "200 Hz allpass — recovers headroom",
                    help: "Allpass at 200 Hz — recovers headroom on asymmetric voice waveforms.",
                    isOn: $viewModel.settings.phaseRotationEnabled
                )
            }

            SignalFlowArrow()

            SignalChainStage(isActive: viewModel.settings.leveling != .off) {
                SignalChainChoiceCell(
                    label: "LEVELING",
                    options: [
                        .init(choice: .off, title: "OFF",
                              caption: "Levels left as recorded",
                              help: "No leveling: the recording's level changes pass through."),
                        .init(choice: .loudSpots, title: "LOUD SPOTS",
                              caption: "Turns down only stretches well above typical",
                              help: "Turns down only the stretches well above the file's typical speech level, such as a laugh or a shout. Nothing is ever turned up, and everything below the line is left exactly as it was."),
                        .init(choice: .dynamic, title: "DYNAMIC",
                              caption: "Lifts quiet voices, lowers loud ones — panels & Q&As",
                              help: "Lifts quiet voices and lowers loud ones, for panel shows and live Q&As with uneven levels. On a solo voice with pauses it can pump: the room tone rises in each pause. Use Loud Spots instead."),
                    ],
                    selection: $viewModel.settings.leveling
                )
                if viewModel.settings.leveling == .dynamic {
                    SignalChainKnobCell(
                        label: "STRENGTH",
                        valueLabel: strengthLabel(viewModel.settings.dynamicLevelingAmount),
                        value: $viewModel.settings.dynamicLevelingAmount,
                        step: 0.125,
                        help: "Max gain: Gentle +6 dB · Aggressive +15.6 dB. Audition output before editing."
                    )
                } else {
                    SignalChainKnobCell(
                        label: "THRESHOLD",
                        valueLabel: String(format: "+%.0f LU", viewModel.settings.loudSpotsThreshold),
                        caption: "over typical speech",
                        value: Binding(
                            get: { Self.knobPosition(threshold: viewModel.settings.loudSpotsThreshold) },
                            set: { viewModel.settings.loudSpotsThreshold = Self.threshold(knobPosition: $0) }
                        ),
                        step: 1.0 / Self.thresholdSteps,
                        enabled: viewModel.settings.leveling == .loudSpots,
                        help: "How far above the file's typical speech level a stretch may get before Loud Spots turns it down to that line. A lower value catches more."
                    )
                }
            }

            SignalFlowArrow()

            SignalChainStage(isActive: viewModel.settings.loudnormEnabled) {
                SignalChainSwitchCell(
                    label: "LOUDNESS\nNORM",
                    caption: "EBU R128 — consistent levels across files",
                    help: "EBU R128 normalization to a target loudness — one measurement, one constant gain.",
                    isOn: $viewModel.settings.loudnormEnabled
                )
                SignalChainKnobCell(
                    label: "TARGET LUFS",
                    valueLabel: String(format: "%.0f LUFS", viewModel.settings.loudnormTarget),
                    caption: "Target loudness",
                    value: Binding(
                        get: { (viewModel.settings.loudnormTarget - (-35)) / (-16 - (-35)) },
                        set: { viewModel.settings.loudnormTarget = ($0 * (-16 - (-35)) + (-35)).rounded() }
                    ),
                    step: 1.0 / 19.0,
                    enabled: viewModel.settings.loudnormEnabled,
                    help: "Loudness target in LUFS for EBU R128 normalization."
                )
            }
        }
    }

    private static let thresholdSteps = LoudSpotLeveler.thresholdRange.upperBound - LoudSpotLeveler.thresholdRange.lowerBound

    static func knobPosition(threshold: Double) -> Double {
        let range = LoudSpotLeveler.thresholdRange
        return (min(max(threshold, range.lowerBound), range.upperBound) - range.lowerBound) / thresholdSteps
    }

    static func threshold(knobPosition: Double) -> Double {
        (LoudSpotLeveler.thresholdRange.lowerBound + knobPosition * thresholdSteps).rounded()
    }

    private func strengthLabel(_ amount: Double) -> String {
        switch amount {
        case ..<0.25: return "Gentle"
        case ..<0.5:  return "Low"
        case ..<0.75: return "Medium"
        case ..<0.9:  return "High"
        default:      return "Aggressive"
        }
    }
}
