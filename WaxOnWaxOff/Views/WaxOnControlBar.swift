import SwiftUI

/// WaxOn's processing stages, left to right in the order `AudioProcessor` runs
/// them: high-pass, phase rotation, dynamic leveling, loudness normalization.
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

            SignalChainStage(isActive: viewModel.settings.dynamicLevelingEnabled) {
                SignalChainSwitchCell(
                    label: "DYNAMIC\nLEVELING",
                    caption: "Panels & live Q&As — may pump on solo voice with pauses",
                    help: "Lifts quiet voices, tames loud ones — panel shows, live Q&As. Can cause pumping on solo voice with natural pauses.",
                    isOn: $viewModel.settings.dynamicLevelingEnabled
                )
                SignalChainKnobCell(
                    label: "STRENGTH",
                    valueLabel: strengthLabel(viewModel.settings.dynamicLevelingAmount),
                    value: $viewModel.settings.dynamicLevelingAmount,
                    step: 0.125,
                    enabled: viewModel.settings.dynamicLevelingEnabled,
                    help: "Max gain: Gentle +6 dB · Aggressive +15.6 dB. Audition output before editing."
                )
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
